import SwiftUI
import UIKit

/// UIView that hosts libvlc's video output and re-asserts the fill aspect on every layout pass.
final class VlcSurfaceView: UIView {
    weak var livePlayer: LivePlayer?
    weak var playbackPlayer: PlaybackPlayer?

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        livePlayer?.updateAspect(size: size)
        playbackPlayer?.updateAspect(size: size)
    }
}

struct LiveCanvas: UIViewRepresentable {
    let player: LivePlayer

    func makeUIView(context: Context) -> VlcSurfaceView {
        let v = VlcSurfaceView()
        v.backgroundColor = .black
        v.isOpaque = true
        v.livePlayer = player
        player.attachDrawable(v)
        return v
    }

    func updateUIView(_ uiView: VlcSurfaceView, context: Context) {
        if uiView.livePlayer !== player {
            uiView.livePlayer?.detachDrawable(uiView)
            uiView.livePlayer = player
            player.attachDrawable(uiView)
        }
    }
}

struct PlaybackCanvas: UIViewRepresentable {
    let player: PlaybackPlayer

    func makeUIView(context: Context) -> VlcSurfaceView {
        let v = VlcSurfaceView()
        v.backgroundColor = .black
        v.isOpaque = true
        v.playbackPlayer = player
        player.attachDrawable(v)
        return v
    }

    func updateUIView(_ uiView: VlcSurfaceView, context: Context) {
        if uiView.playbackPlayer !== player {
            uiView.playbackPlayer?.detachDrawable(uiView)
            uiView.playbackPlayer = player
            player.attachDrawable(uiView)
        }
    }
}
