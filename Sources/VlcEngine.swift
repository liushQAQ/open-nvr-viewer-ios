import Foundation
import MobileVLCKit

/// Shared libvlc library + low-footprint media option profiles.
enum VlcEngine {
    static let library: VLCLibrary = {
        return VLCLibrary(options: ["--no-video-title-show", "--quiet"])
    }()

    static func newPlayer() -> VLCMediaPlayer {
        return VLCMediaPlayer(library: library)
    }

    /// Live stream profile: RTSP over TCP, no audio pipeline, small caches, drop late frames.
    static func liveMedia(url: String) -> VLCMedia? {
        guard let u = URL(string: url) else { return nil }
        let media = VLCMedia(url: u)
        let options = [
            ":rtsp-tcp",
            ":no-audio",
            ":avcodec-threads=1",
            ":network-caching=300",
            ":live-caching=300",
            ":clock-jitter=0",
            ":clock-synchro=0",
            ":drop-late-frames",
            ":skip-frames",
            ":no-osd"
        ]
        for opt in options { media.addOption(opt) }
        return media
    }

    /// Recorder-side playback (NVR RTSP track replay) profile.
    static func playbackMedia(url: String) -> VLCMedia? {
        guard let u = URL(string: url) else { return nil }
        let media = VLCMedia(url: u)
        let options = [
            ":rtsp-tcp",
            ":no-audio",
            ":avcodec-threads=1",
            ":network-caching=500",
            ":clock-jitter=0",
            ":clock-synchro=0",
            ":no-osd"
        ]
        for opt in options { media.addOption(opt) }
        return media
    }
}
