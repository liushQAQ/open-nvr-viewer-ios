import Foundation

struct IsapiDeviceInfo {
    let deviceName: String
    let model: String
    let serialNumber: String
}

struct IsapiChannel {
    let channelNumber: Int
    let name: String
    let mainUri: String
    let subUri: String
}

/// One page of results returned by POST /ISAPI/ContentMgmt/search.
struct HikSearchPage {
    let ok: Bool
    let status: String
    let more: Bool
    let count: Int
    let segments: [RecordSegment]
}

/// A recorded video fragment stored on the NVR / camera. Times are absolute (Date); display local.
struct RecordSegment: Equatable {
    let start: Date
    let end: Date
    let playbackUri: String
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// Minimal Hikvision ISAPI client (HTTP Digest handled by HttpSession).
final class IsapiClient {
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

    func getDeviceInfo() async throws -> IsapiDeviceInfo {
        guard let doc = try await getXml("/ISAPI/System/deviceInfo") else {
            throw HttpError.message("设备不支持 ISAPI（/ISAPI/System/deviceInfo 返回 404）")
        }
        return IsapiDeviceInfo(
            deviceName: doc.firstDescendant("deviceName")?.value ?? "",
            model: doc.firstDescendant("model")?.value ?? "",
            serialNumber: doc.firstDescendant("serialNumber")?.value ?? ""
        )
    }

    /// Enumerate channels (NVR: IP channels, IPC: one channel) and build RTSP URLs.
    func getChannels() async throws -> [IsapiChannel] {
        let info = try await getDeviceInfo()

        var proxy: [(Int, String)] = []
        if let doc = try? await getXml("/ISAPI/ContentMgmt/InputProxy/channels") {
            for ch in doc.descendants("InputProxyChannel") {
                let idStr = ch.first("id")?.value ?? ""
                let name = ch.first("name")?.value ?? ""
                if let id = Int(idStr), id > 0 {
                    proxy.append((id, name))
                }
            }
        }

        var channels: [IsapiChannel] = []
        if !proxy.isEmpty {
            for (id, name) in proxy.sorted(by: { $0.0 < $1.0 }) {
                channels.append(buildChannel(id, name.isEmpty ? "通道 \(id)" : name))
            }
        } else {
            let name = info.deviceName.isEmpty ? host : info.deviceName
            channels.append(buildChannel(1, name))
        }
        return channels
    }

    private func buildChannel(_ channelNumber: Int, _ name: String) -> IsapiChannel {
        let h = RtspUrl.formatHost(host)
        return IsapiChannel(
            channelNumber: channelNumber,
            name: name,
            mainUri: "rtsp://\(h):\(rtspPort)/Streaming/Channels/\(channelNumber)01",
            subUri: "rtsp://\(h):\(rtspPort)/Streaming/Channels/\(channelNumber)02"
        )
    }

    /// List recorded video segments of one channel/track between two times.
    /// trackId is channel*100 + 1 (main stream) or + 2 (sub stream).
    func searchRecordings(trackId: Int, start: Date, end: Date, maxResults: Int = 100, maxPages: Int = 8) async throws -> [RecordSegment] {
        var all: [RecordSegment] = []
        if trackId <= 0 || end <= start { return all }
        let searchId = UUID().uuidString
        var position = 0
        for _ in 0..<maxPages {
            let xml = HikRecordSearch.buildRequestXml(trackId: trackId, startUtc: start, endUtc: end, searchId: searchId, position: position, maxResults: maxResults)
            guard let text = try await postXml("/ISAPI/ContentMgmt/search", xml: xml) else {
                throw HttpError.message("设备不支持录像检索（/ISAPI/ContentMgmt/search 返回 404）")
            }
            let res = HikRecordSearch.parse(text)
            if !res.ok && res.segments.isEmpty { break }
            all.append(contentsOf: res.segments)
            if !res.more || res.count <= 0 { break }
            position += res.count
        }
        return HikRecordSearch.merge(all)
    }

    // MARK: - HTTP

    private func getXml(_ path: String) async throws -> XNode? {
        guard let url = URL(string: base + path) else { throw HttpError.message("无效的设备地址") }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/xml", forHTTPHeaderField: "Accept")
        req.setValue("close", forHTTPHeaderField: "Connection")
        let (data, resp) = try await http.data(req)
        if resp.statusCode == 404 { return nil }
        if resp.statusCode == 401 { throw HttpError.message("用户名或密码错误（401 未授权）") }
        if !(200..<300).contains(resp.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw HttpError.message("ISAPI 请求失败 (\(resp.statusCode)): \(String(text.prefix(160)))")
        }
        guard let doc = parseXml(data) else { throw HttpError.message("设备返回了非 XML 响应") }
        return doc
    }

    private func postXml(_ path: String, xml: String) async throws -> String? {
        guard let url = URL(string: base + path) else { throw HttpError.message("无效的设备地址") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = xml.data(using: .utf8)
        req.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/xml", forHTTPHeaderField: "Accept")
        req.setValue("close", forHTTPHeaderField: "Connection")
        let (data, resp) = try await http.data(req)
        if resp.statusCode == 404 { return nil }
        if resp.statusCode == 401 { throw HttpError.message("用户名或密码错误（401 未授权）") }
        if !(200..<300).contains(resp.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw HttpError.message("ISAPI 请求失败 (\(resp.statusCode)): \(String(text.prefix(160)))")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// Builds and parses Hikvision ISAPI recording-search requests.
enum HikRecordSearch {
    static let defaultMaxResults = 100

    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f
    }()

    static func buildRequestXml(trackId: Int, startUtc: Date, endUtc: Date, searchId: String, position: Int = 0, maxResults: Int = defaultMaxResults) -> String {
        let s = utcFormatter.string(from: startUtc)
        let e = utcFormatter.string(from: endUtc)
        let sid = xmlEscape(searchId)
        var sb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        sb += "<CMSearchDescription version=\"1.0\" xmlns=\"http://www.isapi.org/ver20/XMLSchema\">"
        sb += "<searchID>\(sid)</searchID>"
        sb += "<trackList><trackID>\(trackId)</trackID></trackList>"
        sb += "<timeSpanList><timeSpan><startTime>\(s)</startTime><endTime>\(e)</endTime></timeSpan></timeSpanList>"
        sb += "<maxResults>\(maxResults)</maxResults>"
        sb += "<searchResultPostion>\(max(0, position))</searchResultPostion>"
        sb += "<metadataList><metadataDescriptor>//recordType.meta.std-cgi.com</metadataDescriptor></metadataList>"
        sb += "</CMSearchDescription>"
        return sb
    }

    static func parse(_ xml: String) -> HikSearchPage {
        guard let root = parseXml(xml) else { return HikSearchPage(ok: false, status: "INVALID XML", more: false, count: 0, segments: []) }
        guard let result = root.firstDescendant("CMSearchResult") else {
            return HikSearchPage(ok: false, status: "NO RESULT", more: false, count: 0, segments: [])
        }
        let status = result.val("responseStatusStrg")
        let ok = result.val("responseStatus").lowercased() == "true"
        let count = Int(result.val("numOfMatches")) ?? 0
        let more = status.uppercased() == "MORE"

        var list: [RecordSegment] = []
        if let matchList = result.first("matchList") {
            for item in matchList.kids("searchMatchItem") {
                guard let span = item.first("timeSpan") else { continue }
                guard let s = parseUtc(span.val("startTime")) else { continue }
                guard let e = parseUtc(span.val("endTime")) else { continue }
                let desc = item.first("mediaSegmentDescriptor")
                let uri = desc?.val("playbackURI") ?? ""
                list.append(RecordSegment(start: s, end: e, playbackUri: uri))
            }
        }
        list.sort { $0.start < $1.start }
        return HikSearchPage(ok: ok, status: status, more: more, count: count, segments: merge(list))
    }

    static func merge(_ segments: [RecordSegment]) -> [RecordSegment] {
        var merged: [RecordSegment] = []
        for seg in segments.sorted(by: { $0.start < $1.start }) {
            if seg.end <= seg.start { continue }
            if let last = merged.last, seg.start <= last.end.addingTimeInterval(1) {
                if seg.end > last.end {
                    merged[merged.count - 1] = RecordSegment(start: last.start, end: seg.end, playbackUri: last.playbackUri)
                }
            } else {
                merged.append(seg)
            }
        }
        return merged
    }

    private static func parseUtc(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if let d = utcFormatter.date(from: t) { return d }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: t) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: t)
    }
}
