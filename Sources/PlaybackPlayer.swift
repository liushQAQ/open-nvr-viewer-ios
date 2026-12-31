import Foundation
import UIKit
import MobileVLCKit

/// One recorder-side playback session (NVR RTSP track replay).
final class PlaybackPlayer: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    private let player: VLCMediaPlayer

    @Published var statusKind: TileStatusKind = .paused
    @Published var statusText: String = ""
    @Published var isPlaying: Bool = false
    @Published var posText: String = "00:00"

    weak var drawable: UIView?
    /// Called when the current playback request reaches its end (for 10-minute auto continuation).
    var onEnded: (() -> Void)?

    private var snapshotFile: URL?
    private var snapshotTimerItem: DispatchWorkItem?
    private var lastAppliedAspect = ""
    private var lastRequestedAspect = ""
    private var disposed = false

    override init() {
        self.player = VlcEngine.newPlayer()
        super.init()
        self.player.delegate = self
    }

    func play(url: String) {
        if disposed { return }
        guard let media = VlcEngine.playbackMedia(url: url) else {
            statusKind = .error
            statusText = "无效的回放地址"
            isPlaying = false
            return
        }
        if let v = drawable { player.drawable = v }
        player.stop()
        lastAppliedAspect = ""
        player.media = media
        statusKind = .connecting
        statusText = "正在打开回放…"
        isPlaying = true
        player.play()
        applyAspect(force: true)
    }

    func togglePause() {
        if disposed { return }
        if player.isPlaying {
            player.pause()
        } else if statusKind == .playing || statusKind == .paused {
            player.play()
        }
    }

    func stop() {
        if disposed { return }
        isPlaying = false
        player.stop()
        statusKind = .paused
        statusText = ""
        posText = "00:00"
    }

    func setRate(_ r: Float) {
        if disposed { return }
        player.rate = r
    }

    func shutdown() {
        if disposed { return }
        disposed = true
        isPlaying = false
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
        applyAspect(force: false)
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

    func takeSnapshot(prefix: String) {
        if disposed || !isPlaying {
            ToastCenter.shared.show("抓拍失败：当前未播放")
            return
        }
        let file = SnapshotStore.makeFileUrl(prefix: prefix)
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
        if disposed { return }
        switch raw {
        case 1, 2:
            statusKind = .connecting
            statusText = "正在打开回放…"
        case 5:
            statusKind = .playing
            statusText = ""
            isPlaying = true
            applyAspect(force: true)
        case 6:
            statusKind = .paused
            statusText = "已暂停"
        case 3:
            statusKind = .paused
            isPlaying = false
            if let cb = onEnded { cb() }
        case 4:
            statusKind = .error
            isPlaying = false
            statusText = "该时段无录像或设备拒绝回放"
        default:
            break
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        guard let p = aNotification.object as? VLCMediaPlayer, p === player else { return }
        let ms = Double(p.time.intValue)
        let text = TimeFmt.hms(ms / 1000.0)
        DispatchQueue.main.async { [weak self] in
            self?.posText = text
        }
    }
}
