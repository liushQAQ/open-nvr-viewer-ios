import Foundation

func newId() -> String {
    return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
}

/// A single camera / stream profile discovered on a device.
struct CameraConfig: Codable, Identifiable, Equatable {
    var id: String = newId()
    var name: String = ""
    var originalName: String = ""
    var profileToken: String = ""
    var mainUri: String = ""
    var subUri: String = ""
    /// onvif | isapi | dahua | manual
    var streamSource: String = "onvif"
    var order: Int = 0
    var excludeFromMosaic: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, name, originalName, profileToken, mainUri, subUri, streamSource, order, excludeFromMosaic
    }

    init() {}

    init(id: String, name: String, originalName: String, profileToken: String, mainUri: String, subUri: String, streamSource: String, order: Int) {
        self.id = id
        self.name = name
        self.originalName = originalName
        self.profileToken = profileToken
        self.mainUri = mainUri
        self.subUri = subUri
        self.streamSource = streamSource
        self.order = order
        self.excludeFromMosaic = false
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newId()
        if id.isEmpty { id = newId() }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        originalName = try c.decodeIfPresent(String.self, forKey: .originalName) ?? ""
        profileToken = try c.decodeIfPresent(String.self, forKey: .profileToken) ?? ""
        mainUri = try c.decodeIfPresent(String.self, forKey: .mainUri) ?? ""
        subUri = try c.decodeIfPresent(String.self, forKey: .subUri) ?? ""
        streamSource = try c.decodeIfPresent(String.self, forKey: .streamSource) ?? "onvif"
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        excludeFromMosaic = try c.decodeIfPresent(Bool.self, forKey: .excludeFromMosaic) ?? false
    }
}

/// An NVR / DVR / IP camera device entry.
struct DeviceConfig: Codable, Identifiable, Equatable {
    var id: String = newId()
    var name: String = ""
    var host: String = ""
    var httpPort: Int = 80
    var rtspPort: Int = 554
    var useHttps: Bool = false
    var username: String = ""
    var password: String = ""
    /// onvif | isapi | dahua | manual
    var mode: String = "onvif"
    /// nvr | ipc | "" (unknown)
    var kind: String = ""
    var manualMainUri: String = ""
    var manualSubUri: String = ""
    var cameras: [CameraConfig] = []

    enum CodingKeys: String, CodingKey {
        case id, name, host, httpPort, rtspPort, useHttps, username, password, mode, kind, manualMainUri, manualSubUri, cameras
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newId()
        if id.isEmpty { id = newId() }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        httpPort = try c.decodeIfPresent(Int.self, forKey: .httpPort) ?? 80
        if httpPort <= 0 { httpPort = 80 }
        rtspPort = try c.decodeIfPresent(Int.self, forKey: .rtspPort) ?? 554
        if rtspPort <= 0 { rtspPort = 554 }
        useHttps = try c.decodeIfPresent(Bool.self, forKey: .useHttps) ?? false
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "onvif"
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        manualMainUri = try c.decodeIfPresent(String.self, forKey: .manualMainUri) ?? ""
        manualSubUri = try c.decodeIfPresent(String.self, forKey: .manualSubUri) ?? ""
        cameras = try c.decodeIfPresent([CameraConfig].self, forKey: .cameras) ?? []
    }

    var displayAddress: String { "\(host):\(httpPort)" }
}

/// A user-defined live-view directory: a named subset of cameras.
struct CameraGroup: Codable, Identifiable, Equatable {
    var id: String = newId()
    var name: String = ""
    var deviceIds: [String] = []
    var cameraIds: [String] = []

    enum CodingKeys: String, CodingKey { case id, name, deviceIds, cameraIds }

    init() {}

    init(id: String, name: String, deviceIds: [String], cameraIds: [String]) {
        self.id = id
        self.name = name
        self.deviceIds = deviceIds
        self.cameraIds = cameraIds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newId()
        if id.isEmpty { id = newId() }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        deviceIds = try c.decodeIfPresent([String].self, forKey: .deviceIds) ?? []
        cameraIds = try c.decodeIfPresent([String].self, forKey: .cameraIds) ?? []
    }
}

/// A user-defined polling (tour) plan.
struct PollPlan: Codable, Identifiable, Equatable {
    var id: String = newId()
    var name: String = ""
    var cameraIds: [String] = []
    var intervalSeconds: Int = 15
    var pageSize: Int = 4

    enum CodingKeys: String, CodingKey { case id, name, cameraIds, intervalSeconds, pageSize }

    init() {}

    init(id: String, name: String, cameraIds: [String], intervalSeconds: Int, pageSize: Int) {
        self.id = id
        self.name = name
        self.cameraIds = cameraIds
        self.intervalSeconds = intervalSeconds
        self.pageSize = pageSize
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newId()
        if id.isEmpty { id = newId() }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        cameraIds = try c.decodeIfPresent([String].self, forKey: .cameraIds) ?? []
        intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? 15
        pageSize = try c.decodeIfPresent(Int.self, forKey: .pageSize) ?? 4
    }
}

struct AppSettings: Codable, Equatable {
    var preferSubStream: Bool = true
    var maxLiveStreams: Int = 9
    /// 0 = auto, otherwise 2...5
    var mosaicColumns: Int = 0
    /// Tiles per mosaic page: 0 = all on one page, otherwise 4, 6, 9, 16
    var mosaicPageSize: Int = 9
    var liveGroupId: String = ""
    var activePollPlanId: String = ""
    var pollSeconds: Int = 15
    var pollPageSize: Int = 4
    /// 启动时自动检查更新（弹窗提示，一键由巨魔下载覆盖安装）
    var autoCheckUpdate: Bool = true
    /// 自定义更新清单地址，留空用内置地址
    var updateManifestUrl: String = ""

    enum CodingKeys: String, CodingKey {
        case preferSubStream, maxLiveStreams, mosaicColumns, mosaicPageSize, liveGroupId, activePollPlanId, pollSeconds, pollPageSize, autoCheckUpdate, updateManifestUrl
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preferSubStream = try c.decodeIfPresent(Bool.self, forKey: .preferSubStream) ?? true
        maxLiveStreams = try c.decodeIfPresent(Int.self, forKey: .maxLiveStreams) ?? 9
        mosaicColumns = try c.decodeIfPresent(Int.self, forKey: .mosaicColumns) ?? 0
        mosaicPageSize = try c.decodeIfPresent(Int.self, forKey: .mosaicPageSize) ?? 9
        liveGroupId = try c.decodeIfPresent(String.self, forKey: .liveGroupId) ?? ""
        activePollPlanId = try c.decodeIfPresent(String.self, forKey: .activePollPlanId) ?? ""
        pollSeconds = try c.decodeIfPresent(Int.self, forKey: .pollSeconds) ?? 15
        pollPageSize = try c.decodeIfPresent(Int.self, forKey: .pollPageSize) ?? 4
        autoCheckUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdate) ?? true
        updateManifestUrl = try c.decodeIfPresent(String.self, forKey: .updateManifestUrl) ?? ""
        normalize()
    }

    mutating func normalize() {
        if maxLiveStreams < 1 { maxLiveStreams = 1 }
        if maxLiveStreams > 25 { maxLiveStreams = 25 }
        if mosaicColumns != 0 && (mosaicColumns < 2 || mosaicColumns > 5) { mosaicColumns = 0 }
        if ![0, 4, 6, 9, 16].contains(mosaicPageSize) { mosaicPageSize = 9 }
        if pollSeconds < 5 { pollSeconds = 5 }
        if pollSeconds > 3600 { pollSeconds = 3600 }
        if ![1, 4, 6, 9, 16].contains(pollPageSize) { pollPageSize = 4 }
    }
}

/// Root persisted document.
struct AppData: Codable {
    var settings: AppSettings = AppSettings()
    var devices: [DeviceConfig] = []
    var groups: [CameraGroup] = []
    var pollPlans: [PollPlan] = []

    enum CodingKeys: String, CodingKey { case settings, devices, groups, pollPlans }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        devices = try c.decodeIfPresent([DeviceConfig].self, forKey: .devices) ?? []
        groups = try c.decodeIfPresent([CameraGroup].self, forKey: .groups) ?? []
        pollPlans = try c.decodeIfPresent([PollPlan].self, forKey: .pollPlans) ?? []
    }
}

/// Flat view of a camera with its owning device (not persisted).
struct CameraRef: Identifiable, Equatable {
    let device: DeviceConfig
    let camera: CameraConfig
    var id: String { camera.id }
}
