import Foundation

/// Minimal Uniview (ULUCU / UNV) NVR LAPI client: reads real channel names configured on the recorder.
final class UniviewClient {
    private let http: HttpSession
    private let base: String

    init(host: String, httpPort: Int, https: Bool, user: String, pass: String, timeout: TimeInterval = 10) {
        let scheme = https ? "https" : "http"
        let hostPart = RtspUrl.formatHost(host)
        self.base = "\(scheme)://\(hostPart):\(httpPort)"
        self.http = HttpSession(user: user, password: pass, timeout: timeout)
    }

    /// Channel number → channel name as configured on the NVR.
    func getChannelNames() async -> [Int: String] {
        guard let url = URL(string: base + "/LAPI/V1.0/Channels/System/ChannelDetailInfos") else { return [:] }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 6
        req.setValue("close", forHTTPHeaderField: "Connection")
        do {
            let (data, resp) = try await http.data(req)
            if !(200..<300).contains(resp.statusCode) { return [:] }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return UniviewClient.parseChannelNames(obj)
        } catch {
            return [:]
        }
    }

    static func parseChannelNames(_ root: [String: Any]) -> [Int: String] {
        var map: [Int: String] = [:]
        guard let response = root["Response"] as? [String: Any],
              let data = response["Data"] as? [String: Any],
              let infos = data["DetailInfos"] as? [[String: Any]] else { return map }
        for ch in infos {
            var id = 0
            if let n = ch["ID"] as? NSNumber { id = n.intValue }
            else if let s = ch["ID"] as? String { id = Int(s) ?? 0 }
            if id <= 0 { continue }
            let name = (ch["Name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { map[id] = name }
        }
        return map
    }

    /// Channel number from a Uniview ONVIF profile token: "token:17/0/5/1/5/s0" → 5.
    static func channelFromProfileToken(_ token: String) -> Int {
        var t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return 0 }
        if let colon = t.firstIndex(of: ":") {
            t = String(t[t.index(after: colon)...])
        }
        let parts = t.split(separator: "/")
        if parts.count >= 3, let ch = Int(parts[2]), ch > 0 { return ch }
        return 0
    }

    /// Channel number from a Uniview ONVIF display name: "00500" → 5, "01500" → 15.
    static func channelFromSourceName(_ sourceName: String) -> Int {
        let s = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return 0 }
        if !s.allSatisfy({ $0.isNumber }) { return 0 }
        guard let n = Int(s), n > 0 else { return 0 }
        if s.count >= 3 && s.hasSuffix("00") {
            let ch = n / 100
            if ch > 0 { return ch }
        }
        return 0
    }

    /// True for the recorder's virtual zero-channel stream (channel number 0), e.g. "token:16/0/0/3/1/s0".
    static func isZeroChannelProfileToken(_ token: String) -> Bool {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.lowercased().hasPrefix("token:") { return false }
        let rest = String(t.dropFirst(6))
        let parts = rest.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count >= 3 && parts[2].trimmingCharacters(in: .whitespaces) == "0"
    }
}
