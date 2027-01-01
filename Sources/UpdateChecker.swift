import Foundation
import UIKit
import Combine

/// 一条更新清单（version.json）
struct UpdateInfo: Equatable, Identifiable {
    let version: String
    let notes: String
    let tipaUrl: String
    let ipaUrl: String
    let pageUrl: String

    var id: String { version }

    /// 优先用 ad-hoc 签名的 tipa（巨魔安装后自动替换）
    var preferredUrl: String {
        let t = tipaUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        return ipaUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 应用内更新：启动自动检查清单 → 弹窗提示 → 点击后走巨魔（TrollStore）URL Scheme 下载并覆盖安装。
/// 未安装巨魔时复制下载链接并打开更新页（Safari / 巨魔手动导入）。
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    @Published var available: UpdateInfo? = nil
    @Published var checking: Bool = false
    @Published var statusText: String = ""
    @Published var lastChecked: Date? = nil

    /// 默认更新清单地址（jsDelivr 国内较快，失败自动回退 raw.githubusercontent）
    static let defaultManifestUrls: [String] = [
        "https://cdn.jsdelivr.net/gh/liushQAQ/open-nvr-viewer-ios@main/version.json",
        "https://raw.githubusercontent.com/liushQAQ/open-nvr-viewer-ios/main/version.json"
    ]

    private var didAutoCheck = false
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 18
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: cfg)
    }()

    private init() {}

    static var currentVersion: String {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var currentBuild: String {
        return Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    /// 启动后自动检查一次（每次启动最多一次）
    func autoCheckIfNeeded(store: AppStore) {
        if didAutoCheck { return }
        didAutoCheck = true
        guard store.data.settings.autoCheckUpdate else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.check(store: store)
        }
    }

    func dismissPrompt() {
        if available != nil { available = nil }
    }

    func manifestUrls(store: AppStore) -> [URL] {
        var raw: [String] = []
        let custom = store.data.settings.updateManifestUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { raw.append(custom) }
        raw.append(contentsOf: AppUpdater.defaultManifestUrls)
        var urls: [URL] = []
        for s in raw {
            if let u = URL(string: s), let scheme = u.scheme, scheme == "http" || scheme == "https", !urls.contains(u) {
                urls.append(u)
            }
        }
        return urls
    }

    func check(store: AppStore) {
        if checking { return }
        let urls = manifestUrls(store: store)
        if urls.isEmpty {
            statusText = "更新地址无效"
            return
        }
        checking = true
        statusText = "正在检查更新…"
        fetchManifest(urls: urls, index: 0, best: nil, lastError: "")
    }

    private func fetchManifest(urls: [URL], index: Int, best: UpdateInfo?, lastError: String) {
        if index >= urls.count {
            DispatchQueue.main.async {
                self.checking = false
                self.lastChecked = Date()
                if let b = best {
                    self.apply(b)
                } else {
                    self.available = nil
                    self.statusText = "检查更新失败：\(lastError.isEmpty ? "网络不可用" : lastError)"
                }
            }
            return
        }
        var req = URLRequest(url: urls[index])
        req.httpMethod = "GET"
        req.timeoutInterval = 8
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let task = session.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            var info: UpdateInfo? = nil
            var errText = ""
            if let e = err {
                errText = e.localizedDescription
            } else if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                errText = "HTTP \(http.statusCode)"
            } else if let d = data, let parsed = AppUpdater.parseManifest(d) {
                info = parsed
            } else {
                errText = "清单格式错误"
            }
            if let info = info {
                let chosen: UpdateInfo
                if let b = best, AppUpdater.compareVersions(b.version, info.version) >= 0 {
                    chosen = b
                } else {
                    chosen = info
                }
                self.fetchManifest(urls: urls, index: index + 1, best: chosen, lastError: lastError)
            } else {
                self.fetchManifest(urls: urls, index: index + 1, best: best, lastError: errText)
            }
        }
        task.resume()
    }

    private func apply(_ info: UpdateInfo) {
        let cur = AppUpdater.currentVersion
        if AppUpdater.isNewer(info.version, than: cur) {
            statusText = "发现新版本 \(info.version)（当前 \(cur)）"
            available = info
        } else {
            available = nil
            statusText = "已是最新版本（\(cur)）"
        }
    }

    // MARK: - Install

    /// 打开巨魔（TrollStore）安装 URL；失败时弹窗教用户开启巨魔的 URL Scheme。
    func install(_ info: UpdateInfo) {
        let raw = info.preferredUrl
        guard let direct = URL(string: raw), let scheme = direct.scheme, scheme == "http" || scheme == "https" else {
            ToastCenter.shared.show("更新地址无效")
            return
        }
        var candidates: [URL] = []
        if let u = URL(string: "apple-magnifier://install?url=\(raw)") { candidates.append(u) }
        let encoded = RtspUrl.escapeComponent(raw)
        if let u = URL(string: "apple-magnifier://install?url=\(encoded)"), !candidates.contains(u) { candidates.append(u) }
        tryOpen(candidates, index: 0, info: info)
    }

    private func tryOpen(_ urls: [URL], index: Int, info: UpdateInfo) {
        if index >= urls.count {
            presentTrollStoreHelp(info)
            return
        }
        UIApplication.shared.open(urls[index], options: [:]) { [weak self] ok in
            guard let self = self else { return }
            if ok {
                DispatchQueue.main.async { self.statusText = "已交给巨魔下载并安装" }
            } else {
                self.tryOpen(urls, index: index + 1, info: info)
            }
        }
    }

    private func presentTrollStoreHelp(_ info: UpdateInfo) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let raw = info.preferredUrl
            UIPasteboard.general.string = raw
            self.statusText = "无法唤起巨魔：请先在巨魔设置中开启 URL Scheme Enabled 并点 Rebuild Now"
            let msg = "自动更新需要巨魔开启 URL Scheme：\n\n打开 TrollStore → 设置（Settings）→ 打开「URL Scheme Enabled」→ 弹出提示后点「Rebuild Now」注销生效，再回来点「立即更新」。\n\n下载链接已复制到剪贴板，也可以直接用 Safari 下载 TIPA 后到巨魔里安装。"
            let alert = UIAlertController(title: "无法唤起巨魔自动安装", message: msg, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "浏览器下载 TIPA", style: .default) { _ in
                if let u = URL(string: raw), let s = u.scheme, s == "http" || s == "https" {
                    UIApplication.shared.open(u, options: [:], completionHandler: nil)
                }
            })
            alert.addAction(UIAlertAction(title: "复制链接", style: .default) { _ in
                UIPasteboard.general.string = raw
                ToastCenter.shared.show("下载链接已复制")
            })
            alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
            self.topViewController()?.present(alert, animated: true)
        }
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        if let nav = top as? UINavigationController { return nav.visibleViewController ?? nav }
        if let tab = top as? UITabBarController { return tab.selectedViewController ?? tab }
        return top
    }

    // MARK: - Manifest / version utils

    static func parseManifest(_ data: Data) -> UpdateInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let version = (obj["version"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if version.isEmpty { return nil }
        let notes = obj["notes"] as? String ?? ""
        let tipa = (obj["tipa"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let ipa = (obj["ipa"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let page = (obj["page"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if tipa.isEmpty && ipa.isEmpty && page.isEmpty { return nil }
        return UpdateInfo(version: version, notes: notes, tipaUrl: tipa, ipaUrl: ipa, pageUrl: page)
    }

    /// 1 = a 新，0 = 相同，-1 = a 旧
    static func compareVersions(_ a: String, _ b: String) -> Int {
        let pa = numericParts(a)
        let pb = numericParts(b)
        let n = max(pa.count, pb.count)
        if n == 0 { return 0 }
        for i in 0..<n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    static func isNewer(_ remote: String, than current: String) -> Bool {
        return compareVersions(remote, current) > 0
    }

    private static func numericParts(_ v: String) -> [Int] {
        var cleaned = v.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.hasPrefix("v") { cleaned = String(cleaned.dropFirst()) }
        var parts: [Int] = []
        for seg in cleaned.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" || $0 == "+" }) {
            var digits = ""
            for ch in seg {
                if ch.isNumber { digits.append(ch) } else { break }
            }
            if let n = Int(digits) { parts.append(n) }
        }
        return parts
    }
}
