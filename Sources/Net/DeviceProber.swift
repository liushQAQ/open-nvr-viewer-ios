import Foundation

struct ProbeResult {
    var manufacturer: String = ""
    var model: String = ""
    var firmwareVersion: String = ""
    var serialNumber: String = ""
    var modeUsed: String = "onvif"
    var kind: String = ""
    var cameras: [CameraConfig] = []
    var note: String = ""
}

/// Connects to a device using the configured mode and returns its cameras.
enum DeviceProber {
    static func probe(device: DeviceConfig, password: String, timeout: TimeInterval = 10) async throws -> ProbeResult {
        switch device.mode {
        case "manual":
            return try probeManual(device)
        case "isapi":
            return try await probeIsapi(device, password: password, modeUsed: "isapi", timeout: timeout)
        case "dahua":
            return try await probeDahua(device, password: password, modeUsed: "dahua", note: "", timeout: timeout)
        default:
            return try await probeOnvifWithFallback(device, password: password, timeout: timeout)
        }
    }

    private static func errText(_ e: Error) -> String {
        if let h = e as? HttpError, let d = h.errorDescription { return d }
        return e.localizedDescription
    }

    private static func probeManual(_ device: DeviceConfig) throws -> ProbeResult {
        if !RtspUrl.looksLikeRtsp(device.manualMainUri) {
            throw HttpError.message("请填写以 rtsp:// 开头的 RTSP 地址")
        }
        let name = device.name.trimmingCharacters(in: .whitespaces).isEmpty ? "手动摄像头" : device.name.trimmingCharacters(in: .whitespaces)
        let cam = CameraConfig(
            id: newId(),
            name: name,
            originalName: name,
            profileToken: "manual",
            mainUri: RtspUrl.stripCredentials(device.manualMainUri),
            subUri: RtspUrl.stripCredentials(device.manualSubUri),
            streamSource: "manual",
            order: 0
        )
        return ProbeResult(manufacturer: "Manual", model: "RTSP", modeUsed: "manual", kind: "ipc", cameras: [cam], note: "")
    }

    private static func probeOnvifWithFallback(_ device: DeviceConfig, password: String, timeout: TimeInterval) async throws -> ProbeResult {
        var onvifError = ""
        do {
            return try await probeOnvif(device, password: password, timeout: timeout)
        } catch {
            onvifError = errText(error)
        }

        var isapiError = ""
        do {
            var r = try await probeIsapi(device, password: password, modeUsed: "isapi", timeout: timeout)
            r.note = "ONVIF 不可用，已自动切换为海康 ISAPI"
            return r
        } catch {
            isapiError = errText(error)
        }

        do {
            return try await probeDahua(device, password: password, modeUsed: "dahua", note: "ONVIF 不可用，已自动切换为大华 CGI", timeout: timeout)
        } catch {
            throw HttpError.message("ONVIF 失败：\(onvifError)；ISAPI 回退失败：\(isapiError)；大华 CGI 回退失败：\(errText(error))")
        }
    }

    private static func probeOnvif(_ device: DeviceConfig, password: String, timeout: TimeInterval) async throws -> ProbeResult {
        let client = OnvifClient(host: device.host, port: device.httpPort, useHttps: device.useHttps,
                                 user: device.username, pass: password, timeout: timeout)
        let info = try await client.getDeviceInformation()
        let mediaUri = await client.getMediaServiceUri()
        let profiles = try await client.getProfiles(mediaUri: mediaUri)
        if profiles.isEmpty { throw HttpError.message("设备未返回任何 ONVIF Profile") }

        var uris: [String: String] = [:]
        for p in profiles {
            if let u = try? await client.getStreamUri(mediaUri: mediaUri, profileToken: p.token) {
                uris[p.token] = u
            }
        }

        // Group profiles that share the same video source (one physical camera may expose main + sub).
        var order: [String] = []
        var groups: [String: [OnvifProfile]] = [:]
        for p in profiles where uris[p.token] != nil {
            let key = p.sourceToken.isEmpty ? p.token : p.sourceToken
            if groups[key] == nil {
                order.append(key)
                groups[key] = []
            }
            groups[key]?.append(p)
        }

        var cameras: [CameraConfig] = []
        for key in order {
            let list = groups[key] ?? []
            if list.isEmpty { continue }
            let main = list.sorted { a, b in
                let aa = a.width * a.height
                let bb = b.width * b.height
                if aa != bb { return aa > bb }
                return a.token > b.token
            }[0]
            let subCandidate = list.sorted { a, b in
                let aa = a.width * a.height
                let bb = b.width * b.height
                if aa != bb { return aa < bb }
                return a.token < b.token
            }[0]
            let sub: OnvifProfile? = subCandidate.token == main.token ? nil : subCandidate

            var name = ""
            if !key.isEmpty && !key.lowercased().hasPrefix("profile") {
                name = list.first(where: { !$0.sourceName.isEmpty })?.sourceName ?? ""
            }
            if name.isEmpty { name = main.name }
            if name.isEmpty { name = main.sourceName }
            if name.isEmpty { name = main.token }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)

            var cam = CameraConfig(
                id: newId(),
                name: trimmed,
                originalName: trimmed,
                profileToken: main.token,
                mainUri: RtspUrl.stripCredentials(uris[main.token] ?? ""),
                subUri: "",
                streamSource: "onvif",
                order: 0
            )
            if let s = sub, let subUri = uris[s.token] {
                cam.subUri = RtspUrl.stripCredentials(subUri)
            }
            cameras.append(cam)
        }

        if cameras.isEmpty { throw HttpError.message("设备未返回可用的码流地址") }

        await applyUniviewChannelNames(device, password: password, cameras: &cameras, timeout: timeout)
        makeNamesUnique(&cameras)

        return ProbeResult(
            manufacturer: info.manufacturer,
            model: info.model,
            firmwareVersion: info.firmwareVersion,
            serialNumber: info.serialNumber,
            modeUsed: "onvif",
            kind: inferKind(manufacturer: info.manufacturer, model: info.model, deviceType: "", cameraCount: cameras.count),
            cameras: cameras,
            note: ""
        )
    }

    private static func probeIsapi(_ device: DeviceConfig, password: String, modeUsed: String, timeout: TimeInterval) async throws -> ProbeResult {
        let isapi = IsapiClient(host: device.host, httpPort: device.httpPort, rtspPort: device.rtspPort,
                                https: device.useHttps, user: device.username, pass: password, timeout: timeout)
        let info = try await isapi.getDeviceInfo()
        let channels = try await isapi.getChannels()
        if channels.isEmpty { throw HttpError.message("未找到任何通道") }

        var cameras: [CameraConfig] = channels.map { ch in
            CameraConfig(id: newId(), name: ch.name, originalName: ch.name, profileToken: String(ch.channelNumber),
                         mainUri: ch.mainUri, subUri: ch.subUri, streamSource: "isapi", order: 0)
        }
        makeNamesUnique(&cameras)

        return ProbeResult(
            manufacturer: "Hikvision",
            model: info.model,
            serialNumber: info.serialNumber,
            modeUsed: modeUsed,
            kind: inferKind(manufacturer: "Hikvision", model: info.model, deviceType: "", cameraCount: cameras.count),
            cameras: cameras,
            note: modeUsed == "isapi" ? "海康 ISAPI 模式" : ""
        )
    }

    private static func probeDahua(_ device: DeviceConfig, password: String, modeUsed: String, note: String, timeout: TimeInterval) async throws -> ProbeResult {
        let dahua = DahuaClient(host: device.host, httpPort: device.httpPort, rtspPort: device.rtspPort,
                                https: device.useHttps, user: device.username, pass: password, timeout: timeout)
        let info = try await dahua.getDeviceInfo()
        let channels = try await dahua.getChannels()
        if channels.isEmpty { throw HttpError.message("未找到任何通道") }

        var cameras: [CameraConfig] = channels.map { ch in
            CameraConfig(id: newId(), name: ch.name, originalName: ch.name, profileToken: String(ch.channelNumber),
                         mainUri: ch.mainUri, subUri: ch.subUri, streamSource: "dahua", order: 0)
        }
        makeNamesUnique(&cameras)

        let model = info.deviceType.isEmpty ? "NVR/DVR" : info.deviceType
        let displayName = info.deviceName
        return ProbeResult(
            manufacturer: "Dahua",
            model: displayName.isEmpty ? model : "\(model) (\(displayName))",
            firmwareVersion: info.softwareVersion,
            serialNumber: info.serialNumber,
            modeUsed: modeUsed,
            kind: inferKind(manufacturer: "Dahua", model: model, deviceType: info.deviceType, cameraCount: cameras.count),
            cameras: cameras,
            note: note.isEmpty ? "大华 CGI 模式" : note
        )
    }

    /// Decide whether a device is a recorder (NVR/DVR) or a single camera.
    static func inferKind(manufacturer: String, model: String, deviceType: String, cameraCount: Int) -> String {
        if cameraCount > 1 { return "nvr" }
        let m = model.trimmingCharacters(in: .whitespaces).uppercased()
        let all = "\(manufacturer) \(model) \(deviceType)".uppercased()
        for k in ["NVR", "DVR", "XVR", "HCVR", "RECORDER", "录像机", "刻录"] {
            if all.contains(k) { return "nvr" }
        }
        for k in ["IPC", "IP CAMERA", "CAMERA", "摄像"] {
            if all.contains(k) { return "ipc" }
        }
        var bare = m
        if bare.hasPrefix("IDS-") {
            bare = String(bare.dropFirst(4))
            bare = String(bare.drop(while: { $0 == "-" }))
        }
        if bare.hasPrefix("DS-") { bare = String(bare.dropFirst(3)) }
        if let f = bare.first {
            if f == "7" || f == "8" || f == "9" { return "nvr" }
            if f == "2" { return "ipc" }
        }
        if cameraCount == 1 && !manufacturer.isEmpty && manufacturer.lowercased() != "manual" {
            return "ipc"
        }
        return ""
    }

    /// Replace ONVIF channel codes with the real channel names configured on a Uniview NVR.
    private static func applyUniviewChannelNames(_ device: DeviceConfig, password: String, cameras: inout [CameraConfig], timeout: TimeInterval) async {
        let unv = UniviewClient(host: device.host, httpPort: device.httpPort, https: device.useHttps,
                                user: device.username, pass: password, timeout: min(timeout, 6))
        let names = await unv.getChannelNames()
        if names.isEmpty { return }

        cameras.removeAll { UniviewClient.isZeroChannelProfileToken($0.profileToken) }

        for i in cameras.indices {
            var ch = UniviewClient.channelFromProfileToken(cameras[i].profileToken)
            if ch <= 0 { ch = UniviewClient.channelFromSourceName(cameras[i].originalName) }
            if ch <= 0 { ch = UniviewClient.channelFromSourceName(cameras[i].name) }
            if ch > 0, let real = names[ch], !real.isEmpty {
                cameras[i].name = real
                cameras[i].originalName = real
            }
        }
    }

    private static func makeNamesUnique(_ cameras: inout [CameraConfig]) {
        var counts: [String: Int] = [:]
        for i in cameras.indices {
            if cameras[i].name.trimmingCharacters(in: .whitespaces).isEmpty {
                cameras[i].name = "Camera"
            }
            let key = cameras[i].name.lowercased()
            if let n = counts[key] {
                let next = n + 1
                counts[key] = next
                cameras[i].name = "\(cameras[i].name) (\(next))"
            } else {
                counts[key] = 1
            }
            if cameras[i].originalName.isEmpty {
                cameras[i].originalName = cameras[i].name
            }
        }
    }
}
