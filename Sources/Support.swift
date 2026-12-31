import Foundation
import Combine
import UIKit
import Photos

/// Simple global toast banner shown at the top of the root view.
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()
    @Published var message: String?
    private var clearItem: DispatchWorkItem?

    func show(_ text: String) {
        DispatchQueue.main.async {
            self.message = text
            self.clearItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.message = nil
            }
            self.clearItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: item)
        }
    }
}

enum SnapshotStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("Snapshots", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func safeName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t ")
        let parts = name.components(separatedBy: bad).filter { !$0.isEmpty }
        let s = parts.joined(separator: "_")
        return s.isEmpty ? "camera" : String(s.prefix(40))
    }

    static func makeFileUrl(prefix: String) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        let name = "\(safeName(prefix))_\(f.string(from: Date())).jpg"
        return folder.appendingPathComponent(name)
    }
}

enum SnapshotSaver {
    /// Copy a finished snapshot file into the system photo library.
    static func saveToPhotos(fileURL: URL) {
        let complete: (Bool) -> Void = { ok in
            if ok {
                ToastCenter.shared.show("已抓拍，保存到相册")
            } else {
                ToastCenter.shared.show("已抓拍（相册权限未开启，文件已存应用目录）")
            }
        }
        if #available(iOS 14, *) {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    complete(false)
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
                }, completionHandler: { ok, _ in
                    complete(ok)
                })
            }
        } else {
            PHPhotoLibrary.requestAuthorization { status in
                guard status == .authorized else {
                    complete(false)
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
                }, completionHandler: { ok, _ in
                    complete(ok)
                })
            }
        }
    }
}

enum TimeFmt {
    static func hms(_ seconds: TimeInterval) -> String {
        if seconds < 0 || !seconds.isFinite { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    static func hms(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    static func hm(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func ymd(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
