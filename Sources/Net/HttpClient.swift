import Foundation

enum HttpError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// URLSession delegate that answers HTTP Basic / Digest challenges with the configured credentials
/// and accepts self-signed certificates on HTTPS devices.
final class HttpAuthDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let user: String
    let password: String

    init(user: String, password: String) {
        self.user = user
        self.password = password
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }

    private func handle(_ challenge: URLAuthenticationChallenge,
                        _ completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest {
            let cred = URLCredential(user: user, password: password, persistence: .forSession)
            completionHandler(.useCredential, cred)
            return
        }
        if method == NSURLAuthenticationMethodServerTrust, let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

/// Thin async HTTP helper: fresh connections, no caching, digest capable.
final class HttpSession {
    private let authDelegate: HttpAuthDelegate
    private let session: URLSession

    init(user: String, password: String, timeout: TimeInterval = 10) {
        authDelegate = HttpAuthDelegate(user: user, password: password)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = max(timeout, 20)
        cfg.httpShouldSetCookies = false
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session = URLSession(configuration: cfg, delegate: authDelegate, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func data(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw HttpError.message("设备返回了无效响应")
            }
            return (data, http)
        } catch let e as HttpError {
            throw e
        } catch let e as URLError {
            if e.code == .timedOut {
                throw HttpError.message("连接设备超时")
            }
            throw HttpError.message("无法连接设备: \(e.localizedDescription)")
        } catch {
            throw HttpError.message("无法连接设备: \(error.localizedDescription)")
        }
    }
}

func xmlEscape(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.count + 8)
    for ch in s {
        switch ch {
        case "&": out += "&amp;"
        case "<": out += "&lt;"
        case ">": out += "&gt;"
        case "\"": out += "&quot;"
        case "'": out += "&apos;"
        default: out.append(ch)
        }
    }
    return out
}
