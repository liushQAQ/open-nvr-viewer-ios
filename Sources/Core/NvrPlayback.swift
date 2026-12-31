import Foundation

/// Which vendor playback protocol a camera's recorder speaks.
enum PlaybackProtocol {
    case unsupported
    /// Hikvision ISAPI / RTSP track playback (NVR or camera with /Streaming/tracks/<id>).
    case hikvision
    /// Uniview (ULUCU / UNV) NVR RTSP replay (/c<ch>/b<begin>/e<end>/replay/).
    case uniview
    /// Dahua NVR RTSP playback (/cam/playback?channel=..&starttime=..&endtime=..).
    case dahua

    var title: String {
        switch self {
        case .hikvision: return "海康 ISAPI 回放"
        case .uniview: return "宇视 NVR 回放"
        case .dahua: return "大华 NVR 回放"
        case .unsupported: return "不支持回放"
        }
    }
}

/// Builds recorder-side playback (回放) RTSP URLs for supported vendors.
/// The stream comes straight from the NVR's own recordings; nothing is recorded on the phone.
enum NvrPlayback {
    static func detect(_ ref: CameraRef) -> PlaybackProtocol {
        let cam = ref.camera
        let dev = ref.device
        if dev.mode.lowercased() == "isapi" || cam.streamSource.lowercased() == "isapi" {
            return .hikvision
        }
        if dev.mode.lowercased() == "dahua" || cam.streamSource.lowercased() == "dahua" {
            return .dahua
        }
        if univiewChannel(cam.mainUri) > 0 || univiewChannel(cam.subUri) > 0 {
            return .uniview
        }
        if hikChannelFromToken(cam.profileToken) > 0 || hikChannelFromUri(cam.mainUri) > 0 {
            return .hikvision
        }
        return .unsupported
    }

    /// 1-based recorder channel number for the camera (0 = cannot determine).
    static func channelOf(_ ref: CameraRef) -> Int {
        let cam = ref.camera
        switch detect(ref) {
        case .hikvision:
            var c = hikChannelFromToken(cam.profileToken)
            if c <= 0 { c = hikChannelFromUri(cam.mainUri) }
            if c <= 0 { c = hikChannelFromUri(cam.subUri) }
            return c
        case .uniview:
            var u = univiewChannel(cam.mainUri)
            if u <= 0 { u = univiewChannel(cam.subUri) }
            if u <= 0 { u = UniviewClient.channelFromProfileToken(cam.profileToken) }
            if u <= 0 { u = UniviewClient.channelFromSourceName(cam.originalName) }
            return u
        case .dahua:
            let t = cam.profileToken.trimmingCharacters(in: .whitespaces)
            if let d = Int(t), d > 0 { return d }
            return 0
        case .unsupported:
            return 0
        }
    }

    /// Full playback RTSP URL (with credentials) between two times. Empty when unsupported.
    static func buildUrl(_ ref: CameraRef, start: Date, end: Date, sub: Bool = false) -> String {
        let proto = detect(ref)
        let ch = channelOf(ref)
        if proto == .unsupported || ch <= 0 { return "" }
        var e = end
        if e <= start { e = start.addingTimeInterval(30) }
        let dev = ref.device
        var url = ""
        switch proto {
        case .hikvision:
            url = buildHikUrl(host: dev.host, rtspPort: dev.rtspPort, channel: ch, sub: sub, start: start, end: e)
        case .uniview:
            url = buildUniviewUrl(host: dev.host, rtspPort: dev.rtspPort, channel: ch, start: start, end: e)
        case .dahua:
            url = buildDahuaUrl(host: dev.host, rtspPort: dev.rtspPort, channel: ch, sub: sub, start: start, end: e)
        case .unsupported:
            url = ""
        }
        if url.isEmpty { return "" }
        return RtspUrl.withCredentials(url, user: dev.username, password: dev.password)
    }

    static func hikTrackId(channel: Int, sub: Bool) -> Int {
        return channel * 100 + (sub ? 2 : 1)
    }

    private static let hikUtcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f
    }()

    private static let dahuaLocalFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy_MM_dd_HH_mm_ss"
        return f
    }()

    /// Hikvision RTSP playback URL (no credentials):
    /// rtsp://host:554/Streaming/tracks/<track>/?starttime=YYYYMMDDThhmmssZ&endtime=...Z
    static func buildHikUrl(host: String, rtspPort: Int, channel: Int, sub: Bool, start: Date, end: Date) -> String {
        if channel <= 0 { return "" }
        let track = hikTrackId(channel: channel, sub: sub)
        let s = hikUtcFormatter.string(from: start)
        let e = hikUtcFormatter.string(from: end)
        let port = rtspPort > 0 ? rtspPort : 554
        return "rtsp://\(RtspUrl.formatHost(host)):\(port)/Streaming/tracks/\(track)/?starttime=\(s)&endtime=\(e)"
    }

    /// Uniview NVR playback URL (no credentials):
    /// rtsp://host:554/c<channel>/b<beginUnix>/e<endUnix>/replay/
    static func buildUniviewUrl(host: String, rtspPort: Int, channel: Int, start: Date, end: Date) -> String {
        if channel <= 0 { return "" }
        var b = Int(start.timeIntervalSince1970)
        var e = Int(end.timeIntervalSince1970)
        if e <= b { e = b + 30 }
        if b < 0 { b = 0 }
        let port = rtspPort > 0 ? rtspPort : 554
        return "rtsp://\(RtspUrl.formatHost(host)):\(port)/c\(channel)/b\(b)/e\(e)/replay/"
    }

    /// Dahua NVR playback URL (no credentials):
    /// rtsp://host:554/cam/playback?channel=<ch>&subtype=<0|1>&starttime=yyyy_MM_dd_HH_mm_ss&endtime=...
    static func buildDahuaUrl(host: String, rtspPort: Int, channel: Int, sub: Bool, start: Date, end: Date) -> String {
        if channel <= 0 { return "" }
        let s = dahuaLocalFormatter.string(from: start)
        let e = dahuaLocalFormatter.string(from: end)
        let port = rtspPort > 0 ? rtspPort : 554
        return "rtsp://\(RtspUrl.formatHost(host)):\(port)/cam/playback?channel=\(channel)&subtype=\(sub ? 1 : 0)&starttime=\(s)&endtime=\(e)"
    }

    // MARK: - channel detection helpers

    /// Channel from a Uniview live URI: rtsp://ip:554/unicast/c5/s0/live → 5.
    static func univiewChannel(_ uri: String) -> Int {
        guard let r = uri.range(of: "/unicast/c", options: .caseInsensitive) else { return 0 }
        var digits = ""
        for ch in uri[r.upperBound...] {
            if ch.isNumber { digits.append(ch) } else { break }
        }
        if let n = Int(digits), n > 0 { return n }
        return 0
    }

    /// ISAPI-style numeric profile token ("14") → 14.
    static func hikChannelFromToken(_ token: String) -> Int {
        let t = token.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return 0 }
        if t.contains(":") || t.contains("/") { return 0 }
        if let n = Int(t), n > 0 { return n }
        return 0
    }

    /// Channel from a Hikvision live URI: .../Streaming/Channels/1202 → 12.
    static func hikChannelFromUri(_ uri: String) -> Int {
        guard let r = uri.range(of: "/Streaming/Channels/", options: .caseInsensitive) else { return 0 }
        var digits = ""
        for ch in uri[r.upperBound...] {
            if ch.isNumber { digits.append(ch) } else { break }
        }
        guard let id = Int(digits), id > 0 else { return 0 }
        return id >= 100 ? id / 100 : id
    }
}
