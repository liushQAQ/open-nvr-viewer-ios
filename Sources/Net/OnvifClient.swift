import Foundation
import CryptoKit

struct OnvifDeviceInfo {
    let manufacturer: String
    let model: String
    let firmwareVersion: String
    let serialNumber: String
    let hardwareId: String
}

struct OnvifProfile {
    let token: String
    let name: String
    let encoding: String
    let width: Int
    let height: Int
    let sourceToken: String
    let sourceName: String
}

/// Minimal ONVIF client (Device + Media services) over SOAP 1.2 with WS-Security UsernameToken digest.
final class OnvifClient {
    private static let soap12 = "http://www.w3.org/2003/05/soap-envelope"
    private static let wsse = "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd"
    private static let wsu = "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd"
    private static let tds = "http://www.onvif.org/ver10/device/wsdl"
    private static let trt = "http://www.onvif.org/ver10/media/wsdl"
    private static let tt = "http://www.onvif.org/ver10/schema"

    private let host: String
    private let port: Int
    private let useHttps: Bool
    private let user: String
    private let pass: String
    private let http: HttpSession
    private let deviceService: URL

    private let createdFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return f
    }()

    init(host: String, port: Int, useHttps: Bool, user: String, pass: String, timeout: TimeInterval = 10) {
        self.host = host
        self.port = port
        self.useHttps = useHttps
        self.user = user
        self.pass = pass
        self.http = HttpSession(user: user, password: pass, timeout: timeout)
        let scheme = useHttps ? "https" : "http"
        let hostPart = RtspUrl.formatHost(host)
        let urlStr = "\(scheme)://\(hostPart):\(port)/onvif/device_service"
        self.deviceService = URL(string: urlStr) ?? URL(string: "http://127.0.0.1/onvif/device_service")!
    }

    var deviceServiceUrl: String { deviceService.absoluteString }

    func getDeviceInformation() async throws -> OnvifDeviceInfo {
        let body = "<tds:GetDeviceInformation xmlns:tds=\"\(OnvifClient.tds)\"/>"
        let doc = try await call(deviceService, bodyXml: body)
        guard let r = doc.firstDescendant("GetDeviceInformationResponse") else {
            return OnvifDeviceInfo(manufacturer: "", model: "", firmwareVersion: "", serialNumber: "", hardwareId: "")
        }
        return OnvifDeviceInfo(
            manufacturer: r.val("Manufacturer"),
            model: r.val("Model"),
            firmwareVersion: r.val("FirmwareVersion"),
            serialNumber: r.val("SerialNumber"),
            hardwareId: r.val("HardwareId")
        )
    }

    /// Resolve the media service XAddr from GetCapabilities; falls back to /onvif/Media.
    func getMediaServiceUri() async -> URL {
        do {
            let body = "<tds:GetCapabilities xmlns:tds=\"\(OnvifClient.tds)\"><tds:Category>Media</tds:Category></tds:GetCapabilities>"
            let doc = try await call(deviceService, bodyXml: body)
            if let media = doc.firstDescendant("Media"), let xaddr = media.first("XAddr")?.value,
               !xaddr.isEmpty, let u = URL(string: xaddr) {
                return u
            }
        } catch {
            // fall through to conventional path
        }
        let scheme = useHttps ? "https" : "http"
        let base = "\(scheme)://\(RtspUrl.formatHost(host)):\(port)"
        return URL(string: base + "/onvif/Media") ?? deviceService
    }

    func getProfiles(mediaUri: URL) async throws -> [OnvifProfile] {
        let body = "<trt:GetProfiles xmlns:trt=\"\(OnvifClient.trt)\"/>"
        let doc = try await call(mediaUri, bodyXml: body)
        var result: [OnvifProfile] = []
        for p in doc.descendants("Profiles") {
            let token = p.attr("token")
            if token.isEmpty { continue }
            let name = p.first("Name")?.value ?? ""
            let enc = p.firstDescendant("VideoEncoderConfiguration")
            let encoding = enc?.firstDescendant("Encoding")?.value ?? ""
            var w = 0
            var h = 0
            if let res = enc?.firstDescendant("Resolution") {
                w = Int(res.first("Width")?.value ?? "") ?? 0
                h = Int(res.first("Height")?.value ?? "") ?? 0
            }
            let src = p.firstDescendant("VideoSourceConfiguration")
            let srcToken = src?.firstDescendant("SourceToken")?.value ?? ""
            let srcName = src?.first("Name")?.value ?? ""
            result.append(OnvifProfile(token: token, name: name, encoding: encoding, width: w, height: h,
                                       sourceToken: srcToken, sourceName: srcName))
        }
        return result
    }

    func getStreamUri(mediaUri: URL, profileToken: String) async throws -> String {
        let body = "<trt:GetStreamUri xmlns:trt=\"\(OnvifClient.trt)\" xmlns:tt=\"\(OnvifClient.tt)\">" +
            "<trt:StreamSetup><tt:Stream>RTP-Unicast</tt:Stream><tt:Transport><tt:Protocol>RTSP</tt:Protocol></tt:Transport></trt:StreamSetup>" +
            "<trt:ProfileToken>\(xmlEscape(profileToken))</trt:ProfileToken></trt:GetStreamUri>"
        let doc = try await call(mediaUri, bodyXml: body)
        guard let m = doc.firstDescendant("MediaUri"), let uri = m.first("Uri")?.value, !uri.isEmpty else {
            throw HttpError.message("设备未返回码流地址（Profile: \(profileToken)）")
        }
        return uri
    }

    // MARK: - SOAP transport

    private func call(_ url: URL, bodyXml: String) async throws -> XNode {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = buildEnvelope(bodyXml).data(using: .utf8)
        req.setValue("application/soap+xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("close", forHTTPHeaderField: "Connection")
        let (data, resp) = try await http.data(req)
        let doc = parseXml(data)
        if let d = doc, let fault = OnvifClient.parseFault(d) {
            throw HttpError.message(fault)
        }
        if !(200..<300).contains(resp.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            let snippet = String(text.prefix(200))
            throw HttpError.message("ONVIF 请求失败 (\(resp.statusCode)): \(snippet)")
        }
        guard let d = doc else {
            throw HttpError.message("设备返回了非 XML 响应")
        }
        return d
    }

    private func buildEnvelope(_ bodyXml: String) -> String {
        var header = ""
        if !user.isEmpty {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(16)
            for _ in 0..<16 { bytes.append(UInt8.random(in: 0...255)) }
            let nonce = Data(bytes)
            let created = createdFormatter.string(from: Date())
            var input = Data()
            input.append(nonce)
            input.append(contentsOf: Array(created.utf8))
            input.append(contentsOf: Array(pass.utf8))
            let digestBytes = Array(Insecure.SHA1.hash(data: input))
            let digest = Data(digestBytes).base64EncodedString()
            header = "<s:Header><wsse:Security xmlns:wsse=\"\(OnvifClient.wsse)\" xmlns:wsu=\"\(OnvifClient.wsu)\">" +
                "<wsse:UsernameToken><wsse:Username>\(xmlEscape(user))</wsse:Username>" +
                "<wsse:Password Type=\"http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordDigest\">\(digest)</wsse:Password>" +
                "<wsse:Nonce EncodingType=\"http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-soap-message-security-1.0#Base64Binary\">\(nonce.base64EncodedString())</wsse:Nonce>" +
                "<wsu:Created>\(created)</wsu:Created></wsse:UsernameToken></wsse:Security></s:Header>"
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><s:Envelope xmlns:s=\"\(OnvifClient.soap12)\">\(header)<s:Body>\(bodyXml)</s:Body></s:Envelope>"
    }

    static func parseFault(_ doc: XNode) -> String? {
        guard let fault = doc.firstDescendant("Fault") else { return nil }
        if let t = fault.firstDescendant("Text"), !t.value.isEmpty { return t.value }
        if let s = fault.firstDescendant("faultstring"), !s.value.isEmpty { return s.value }
        return fault.value.isEmpty ? "ONVIF fault" : fault.value
    }
}
