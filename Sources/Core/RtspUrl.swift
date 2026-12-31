import Foundation

/// Helpers for building RTSP URLs with credentials and stripping them for storage.
enum RtspUrl {
    static func escapeComponent(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func looksLikeRtsp(_ uri: String) -> Bool {
        let t = uri.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.hasPrefix("rtsp://") || t.hasPrefix("rtsps://")
    }

    /// Insert/override user info in an RTSP URL.
    static func withCredentials(_ uri: String, user: String, password: String) -> String {
        var s = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        if !s.contains("://") { s = "rtsp://" + s }
        if user.isEmpty { return s }
        guard let schemeRange = s.range(of: "://") else { return s }
        let prefix = String(s[..<schemeRange.upperBound])
        var rest = String(s[schemeRange.upperBound...])
        // Drop any existing userinfo (text before the first '@' when it comes before the first '/')
        let slash = rest.firstIndex(of: "/")
        if let at = rest.firstIndex(of: "@"), (slash == nil || at < slash!) {
            rest = String(rest[rest.index(after: at)...])
        }
        let info = "\(escapeComponent(user)):\(escapeComponent(password))"
        return prefix + info + "@" + rest
    }

    /// Remove user info from a URI for safe storage.
    static func stripCredentials(_ uri: String) -> String {
        let s = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        if !s.contains("://") { return s }
        guard let schemeRange = s.range(of: "://") else { return s }
        let prefix = String(s[..<schemeRange.upperBound])
        var rest = String(s[schemeRange.upperBound...])
        let slash = rest.firstIndex(of: "/")
        if let at = rest.firstIndex(of: "@"), (slash == nil || at < slash!) {
            rest = String(rest[rest.index(after: at)...])
        }
        return prefix + rest
    }

    /// Split embedded user:pass@ from a URI. Returns the clean URI, plus username/password out values.
    static func splitCredentials(_ uri: String) -> (clean: String, user: String, password: String) {
        var s = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return ("", "", "") }
        if !s.contains("://") { s = "rtsp://" + s }
        guard let schemeRange = s.range(of: "://") else { return (s, "", "") }
        let prefix = String(s[..<schemeRange.upperBound])
        var rest = String(s[schemeRange.upperBound...])
        var user = ""
        var password = ""
        let slash = rest.firstIndex(of: "/")
        if let at = rest.firstIndex(of: "@"), (slash == nil || at < slash!) {
            let info = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
            if let colon = info.firstIndex(of: ":") {
                user = String(info[..<colon]).removingPercentEncoding ?? String(info[..<colon])
                password = String(info[info.index(after: colon)...]).removingPercentEncoding ?? ""
            } else {
                user = info.removingPercentEncoding ?? info
            }
        }
        return (prefix + rest, user, password)
    }

    static func formatHost(_ host: String) -> String {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.contains(":") && !h.hasPrefix("[") { return "[\(h)]" }
        return h
    }
}

/// Pure helpers for building polling (tour) pages.
enum PollingPlanner {
    static let validPageSizes = [1, 4, 6, 9, 16]

    static func buildPages<T>(_ items: [T], pageSize: Int) -> [[T]] {
        let size = max(1, pageSize)
        var pages: [[T]] = []
        var i = 0
        while i < items.count {
            let end = min(items.count, i + size)
            pages.append(Array(items[i..<end]))
            i += size
        }
        return pages
    }

    static func gridFor(_ pageSize: Int) -> (columns: Int, rows: Int) {
        switch pageSize {
        case 1: return (1, 1)
        case 4: return (2, 2)
        case 6: return (3, 2)
        case 9: return (3, 3)
        case 16: return (4, 4)
        default:
            if pageSize <= 1 { return (1, 1) }
            if pageSize <= 4 { return (2, 2) }
            if pageSize <= 9 { return (3, 3) }
            return (4, 4)
        }
    }

    static func normalizePageSize(_ pageSize: Int) -> Int {
        return validPageSizes.contains(pageSize) ? pageSize : 4
    }
}
