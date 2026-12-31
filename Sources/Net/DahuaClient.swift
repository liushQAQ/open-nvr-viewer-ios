import Foundation

struct DahuaDeviceInfo {
    let deviceType: String
    let deviceName: String
    let serialNumber: String
    let softwareVersion: String
}

struct DahuaChannel {
    let channelNumber: Int
    let name: String
    let mainUri: String
    let subUri: String
}

/// Minimal Dahua (大华) recorder CGI client: enumerates channels (ChannelTitle) and builds realmonitor RTSP URLs.
final class DahuaClient {
    private let host: String
    private let rtspPort: Int
    private let http: HttpSession
    private let base: String

    init(host: String, httpPort: Int, rtspPort: Int, https: Bool, user: String, pass: String, timeout: TimeInterval = 10) {
        self.host = host
        self.rtspPort = rtspPort > 0 ? rtspPort : 554
        let scheme = https ? "https" : "http"
        let hostPart = RtspUrl.formatHost(host)
        self.base = "\(scheme)://\(hostPart):\(httpPort)"
        self.http = HttpSession(user: user, password: pass, timeout: timeout)
    }

    func getDeviceInfo() async throws -> DahuaDeviceInfo {
        let type = await getValue("/cgi-bin/magicBox.cgi?action=getDeviceType", key: "type")
        let name = await getValue("/cgi-bin/magicBox.cgi?action=getMachineName", key: "name")
        let sn = await getValue("/cgi-bin/magicBox.cgi?action=getSerialNo", key: "sn")
        let ver = await getValue("/cgi-bin/magicBox.cgi?action=getSoftwareVersion", key: "version")
        if type.isEmpty && name.isEmpty && sn.isEmpty {
            throw HttpError.message("设备不支持大华 CGI（magicBox.cgi 无响应）")
        }
        return DahuaDeviceInfo(deviceType: type, deviceName: name, serialNumber: sn, softwareVersion: ver)
    }

    /// Enumerate channels (NVR/DVR: one per camera, IPC: single channel) and build RTSP URLs.
    func getChannels() async throws -> [DahuaChannel] {
        let info = try await getDeviceInfo()
        let text: String? = try? await getText("/cgi-bin/configManager.cgi?action=getConfig&name=ChannelTitle")
        let titles = DahuaClient.parseChannelTitles(text ?? "")
        if !titles.isEmpty {
            return titles.sorted(by: { $0.index < $1.index }).map { t in
                buildChannel(t.index + 1, t.name.isEmpty ? "通道 \(t.index + 1)" : t.name)
            }
        }
        let upper = info.deviceType.uppercased()
        if upper.contains("IPC") || upper.contains("CAM") {
            let name = info.deviceName.isEmpty ? host : info.deviceName
            return [buildChannel(1, name)]
        }
        throw HttpError.message("无法获取通道列表（请确认设备为大华 NVR/DVR 且已开启 CGI）")
    }

    private func buildChannel(_ channelNumber: Int, _ name: String) -> DahuaChannel {
        return DahuaChannel(
            channelNumber: channelNumber,
            name: name,
            mainUri: DahuaClient.buildRtspUri(host: host, rtspPort: rtspPort, channel: channelNumber, sub: false),
            subUri: DahuaClient.buildRtspUri(host: host, rtspPort: rtspPort, channel: channelNumber, sub: true)
        )
    }

    static func buildRtspUri(host: String, rtspPort: Int, channel: Int, sub: Bool) -> String {
        let h = RtspUrl.formatHost(host)
        let port = rtspPort > 0 ? rtspPort : 554
        return "rtsp://\(h):\(port)/cam/realmonitor?channel=\(channel)&subtype=\(sub ? 1 : 0)"
    }

    static func parseKeyValues(_ text: String) -> [String: String] {
        var d: [String: String] = [:]
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            guard let idx = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<idx]).trimmingCharacters(in: .whitespaces)
            let val = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            if key.isEmpty { continue }
            d[key.lowercased()] = val
        }
        return d
    }

    /// Parse lines like "table.ChannelTitle[0].Name=入口" into (index, decoded name) pairs.
    static func parseChannelTitles(_ text: String) -> [(index: Int, name: String)] {
        var list: [(index: Int, name: String)] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            guard let open = line.range(of: "ChannelTitle["), let close = line.range(of: "].Name=", range: open.upperBound..<line.endIndex) else { continue }
            let idxStr = String(line[open.upperBound..<close.lowerBound])
            guard let idx = Int(idxStr) else { continue }
            var name = String(line[close.upperBound...]).trimmingCharacters(in: .whitespaces)
            if name.contains("%"), let decoded = name.removingPercentEncoding { name = decoded }
            list.append((idx, name))
        }
        return list
    }

    private func getValue(_ path: String, key: String) async -> String {
        guard let text = try? await getText(path) else { return "" }
        let kv = DahuaClient.parseKeyValues(text)
        if let v = kv[key.lowercased()] { return v }
        let first = text.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return first.contains("=") ? "" : first
    }

    private func getText(_ path: String) async throws -> String? {
        guard let url = URL(string: base + path) else { throw HttpError.message("无效的设备地址") }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("close", forHTTPHeaderField: "Connection")
        let (data, resp) = try await http.data(req)
        if resp.statusCode == 404 { return nil }
        if resp.statusCode == 401 { throw HttpError.message("用户名或密码错误（401 未授权）") }
        if !(200..<300).contains(resp.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw HttpError.message("大华 CGI 请求失败 (\(resp.statusCode)): \(String(text.prefix(160)))")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
