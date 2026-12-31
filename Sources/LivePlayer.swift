import Foundation
import UIKit
import MobileVLCKit

enum TileStatusKind {
    case paused
    case connecting
    case playing
    case error
}

/// One live RTSP playback session for a single camera tile.
final class LivePlayer: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    let ref: CameraRef
    private let player: VLCMediaPlayer

    @Published var statusKind: TileStatusKind = .paused
    @Published var statusText: String = "未播放"
    @Published var isLive: Bool = false
    @Published var useSub: Bool
    @Published var zoom: CGFloat = 1

    weak var drawable: UIView?

    private var reconnectItem: DispatchWorkItem?
    private var snapshotFile: URL?
    private var snapshotTimerItem: DispatchWorkItem?
    private var lastRequestedAspect = ""
    private var lastAppliedAspect = ""
    private var disposed = false

    var displayName: String { ref.camera.name }

    init(ref: CameraRef, preferSub: Bool) {
        self.ref = ref
        self.useSub = preferSub && !ref.camera.subUri.isEmpty
        self.player = VlcEngine.newPlayer()
        super.init()
        self.player.delegate = self
    }

    // MARK: - Controls

    func play() {
        if disposed { return }
        cancelReconnect()
        isLive = true
        let urlStr = AppStore.shared.rtspUrl(ref, useSub: useSub)
        guard !urlStr.isEmpty, let media = VlcEngine.liveMedia(url: urlStr) else {
            isLive = false
            setStatus(.error, "无可用码流")
            return
        }
        if let v = drawable { player.drawable = v }
        player.stop()
        lastAppliedAspect = ""
        player.media = media
        setStatus(.connecting, "连接中…")
        player.play()
        applyAspect(force: true)
    }

    func stop() {
        if disposed { return }
        isLive = false
        cancelReconnect()
        player.stop()
        setStatus(.paused, "未播放")
    }

    func toggle() {
        if isLive { stop() } else { play() }
    }

    func toggleStream() {
        if disposed { return }
        if useSub && ref.camera.subUri.isEmpty { return }
        useSub.toggle()
        if isLive { play() }
    }

    func reconnect() {
        if disposed || !isLive { return }
        play()
    }

    /// Tear down permanently (tile removed from screen). Does not block the UI thread.
    func shutdown() {
        if disposed { return }
        disposed = true
        cancelReconnect()
        isLive = false
        player.delegate = nil
        player.drawable = nil
        drawable = nil
        let p = player
        DispatchQueue.global(qos: .utility).async {
            p.stop()
            p.media = nil
        }
    }

    // MARK: - Drawable / aspect fit

    func attachDrawable(_ view: UIView) {
        if disposed { return }
        drawable = view
        player.drawable = view
        applyAspect(force: true)
    }

    func detachDrawable(_ view: UIView) {
        if drawable === view {
            player.drawable = nil
            drawable = nil
        }
    }

    func updateAspect(size: CGSize) {
        if disposed { return }
        if size.width <= 2 || size.height <= 2 { return }
        let aspect = "\(max(1, Int(size.width.rounded()))):\(max(1, Int(size.height.rounded())))"
        if aspect == lastRequestedAspect { return }
        lastRequestedAspect = aspect
        if isLive { applyAspect(force: false) }
    }

    private func applyAspect(force: Bool) {
        if disposed { return }
        guard let v = drawable, v.bounds.width > 2, v.bounds.height > 2 else { return }
        let aspect = "\(max(1, Int(v.bounds.width.rounded()))):\(max(1, Int(v.bounds.height.rounded())))"
        if !force && aspect == lastAppliedAspect { return }
        lastAppliedAspect = aspect
        if let c = strdup(aspect) {
            player.videoAspectRatio = c
        }
    }

    // MARK: - Snapshot

    func takeSnapshot() {
        if disposed || !isLive {
            ToastCenter.shared.show("抓拍失败：该画面未播放")
            return
        }
        let file = SnapshotStore.makeFileUrl(prefix: displayName)
        snapshotFile = file
        snapshotTimerItem?.cancel()
        let timer = DispatchWorkItem { [weak self] in
            guard let self = self, let f = self.snapshotFile else { return }
            if !FileManager.default.fileExists(atPath: f.path) {
                self.snapshotFile = nil
                ToastCenter.shared.show("抓拍失败")
            }
        }
        snapshotTimerItem = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: timer)
        player.saveVideoSnapshot(at: file.path, withWidth: 0, andHeight: 0)
    }

    func mediaPlayerSnapshot(_ aNotification: Notification) {
        guard let p = aNotification.object as? VLCMediaPlayer, p === player else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let f = self.snapshotFile else { return }
            self.snapshotTimerItem?.cancel()
            self.snapshotTimerItem = nil
            self.snapshotFile = nil
            if FileManager.default.fileExists(atPath: f.path) {
                SnapshotSaver.saveToPhotos(fileURL: f)
            } else {
                ToastCenter.shared.show("抓拍失败")
            }
        }
    }

    // MARK: - VLC delegate

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard let p = aNotification.object as? VLCMediaPlayer, p === player else { return }
        let raw = Int(p.state.rawValue)
        DispatchQueue.main.async { [weak self] in
            self?.handleState(raw)
        }
    }

    private func handleState(_ raw: Int) {
        if disposed || !isLive { return }
        switch raw {
        case 1, 2:
            setStatus(.connecting, "连接中…")
        case 5:
            setStatus(.playing, "播放中")
            applyAspect(force: true)
        case 4:
            setStatus(.error, "连接失败")
            scheduleReconnect()
        case 3:
            setStatus(.error, "无信号")
            scheduleReconnect()
        default:
            break
        }
    }

    private func scheduleReconnect() {
        if disposed || !isLive { return }
        cancelReconnect()
        setStatus(.error, "无信号，3 秒后重连…")
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.disposed || !self.isLive { return }
            self.play()
        }
        reconnectItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
    }

    private func cancelReconnect() {
        reconnectItem?.cancel()
        reconnectItem = nil
    }

    private func setStatus(_ kind: TileStatusKind, _ text: String) {
        if Thread.isMainThread {
            statusKind = kind
            statusText = text
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.statusKind = kind
                self?.statusText = text
            }
        }
    }
}
