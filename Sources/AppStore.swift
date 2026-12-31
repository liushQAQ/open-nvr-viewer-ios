import Foundation
import Combine

final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var data: AppData {
        didSet { save() }
    }

    let dataDir: URL

    var configPath: URL { dataDir.appendingPathComponent("config.json") }

    private init() {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        dataDir = base
        var loaded = AppData()
        let path = base.appendingPathComponent("config.json")
        if let raw = try? Data(contentsOf: path), let obj = try? JSONDecoder().decode(AppData.self, from: raw) {
            loaded = obj
        }
        loaded.settings.normalize()
        data = loaded
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let raw = try? encoder.encode(data) {
            try? raw.write(to: configPath, options: .atomic)
        }
    }

    // MARK: - Cameras & directories

    var allCameras: [CameraRef] {
        var out: [CameraRef] = []
        for d in data.devices {
            let sorted = d.cameras.sorted { a, b in
                if a.order != b.order { return a.order < b.order }
                return a.name < b.name
            }
            for c in sorted {
                out.append(CameraRef(device: d, camera: c))
            }
        }
        return out
    }

    func cameraRef(id: String) -> CameraRef? {
        return allCameras.first { $0.camera.id == id }
    }

    func cameraRefs(inGroup groupId: String) -> [CameraRef] {
        let all = allCameras
        if groupId.isEmpty { return all }
        guard let g = data.groups.first(where: { $0.id == groupId }) else { return all }
        let ids = resolveCameraIds(group: g)
        return all.filter { ids.contains($0.camera.id) }
    }

    func resolveCameraIds(group: CameraGroup) -> Set<String> {
        var result = Set<String>()
        let deviceIds = Set(group.deviceIds)
        for d in data.devices where deviceIds.contains(d.id) {
            for c in d.cameras { result.insert(c.id) }
        }
        for id in group.cameraIds where !id.isEmpty { result.insert(id) }
        return result
    }

    func cameraCount(inGroup group: CameraGroup) -> Int {
        return resolveCameraIds(group: group).count
    }

    func resolvedCameraCount(groupId: String) -> Int {
        return cameraRefs(inGroup: groupId).count
    }

    func groupName(_ groupId: String) -> String {
        if groupId.isEmpty { return "" }
        return data.groups.first(where: { $0.id == groupId })?.name ?? ""
    }

    // MARK: - Stream URL

    func rtspUrl(_ ref: CameraRef, useSub: Bool) -> String {
        let c = ref.camera
        var uri = ""
        if useSub && !c.subUri.isEmpty {
            uri = c.subUri
        } else if !c.mainUri.isEmpty {
            uri = c.mainUri
        } else {
            uri = c.subUri
        }
        if uri.isEmpty { return "" }
        return RtspUrl.withCredentials(uri, user: ref.device.username, password: ref.device.password)
    }

    // MARK: - Mutations

    func upsertDevice(_ device: DeviceConfig) {
        var dev = device
        dev.cameras = dev.cameras.enumerated().map { idx, cam in
            var c = cam
            c.order = idx
            return c
        }
        if let idx = data.devices.firstIndex(where: { $0.id == dev.id }) {
            data.devices[idx] = dev
        } else {
            data.devices.append(dev)
        }
    }

    func deleteDevice(_ id: String) {
        guard let dev = data.devices.first(where: { $0.id == id }) else { return }
        let camIds = Set(dev.cameras.map { $0.id })
        data.devices.removeAll { $0.id == id }
        for i in data.groups.indices {
            data.groups[i].deviceIds.removeAll { $0 == id }
            data.groups[i].cameraIds.removeAll { camIds.contains($0) }
        }
        for i in data.pollPlans.indices {
            data.pollPlans[i].cameraIds.removeAll { camIds.contains($0) }
        }
        if data.settings.liveGroupId == id {
            data.settings.liveGroupId = ""
        }
    }

    /// Merge freshly discovered cameras with existing ones, preserving ids, names and flags.
    static func mergeCameras(existing: [CameraConfig], fetched: [CameraConfig]) -> [CameraConfig] {
        let old = existing
        var result: [CameraConfig] = []
        var order = 0
        for var f in fetched {
            if let match = old.first(where: { o in
                (!f.profileToken.isEmpty && o.profileToken == f.profileToken) ||
                (!f.mainUri.isEmpty && o.mainUri == f.mainUri)
            }) {
                var m = match
                let hadDeviceName = !m.originalName.isEmpty && m.name == m.originalName
                if !f.profileToken.isEmpty { m.profileToken = f.profileToken }
                m.mainUri = f.mainUri
                m.subUri = f.subUri
                m.streamSource = f.streamSource
                m.originalName = f.originalName
                if m.name.isEmpty || hadDeviceName { m.name = f.name }
                m.order = order
                order += 1
                result.append(m)
            } else {
                f.order = order
                order += 1
                if f.name.isEmpty { f.name = f.originalName }
                result.append(f)
            }
        }
        return result
    }
}
