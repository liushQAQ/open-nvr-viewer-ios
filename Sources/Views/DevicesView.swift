import SwiftUI

struct DeviceEditTarget: Identifiable {
    let id = UUID().uuidString
    let device: DeviceConfig?
}

struct DevicesView: View {
    @EnvironmentObject var store: AppStore
    @State private var editTarget: DeviceEditTarget?

    var body: some View {
        NavigationView {
            List {
                if store.data.devices.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("还没有设备")
                            .font(.headline)
                        Text("点右上角「添加设备」，填写 NVR 的 IP、用户名和密码，点「测试并获取摄像头」后再保存。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 12)
                }
                ForEach(store.data.devices) { dev in
                    Button {
                        editTarget = DeviceEditTarget(device: dev)
                    } label: {
                        deviceRow(dev)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.deleteDevice(dev.id)
                            ToastCenter.shared.show("已删除设备：\(dev.name.isEmpty ? dev.host : dev.name)")
                        } label: {
                            Text("删除")
                        }
                    }
                }
            }
            .navigationTitle("设备管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("添加设备") {
                        editTarget = DeviceEditTarget(device: nil)
                    }
                }
            }
            .sheet(item: $editTarget) { target in
                DeviceEditView(original: target.device).environmentObject(store)
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func deviceRow(_ dev: DeviceConfig) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(dev.name.isEmpty ? dev.host : dev.name)
                    .font(.headline)
                    .foregroundColor(.primary)
                Text(DevicesView.kindLabel(dev.kind))
                    .font(.caption2)
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(dev.kind == "nvr" ? Color.blue.opacity(0.8) : Color.gray.opacity(0.6))
                    .cornerRadius(4)
                Spacer()
            }
            Text("\(dev.displayAddress) · \(DevicesView.modeLabel(dev.mode)) · \(dev.cameras.count) 路")
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
            if !dev.username.isEmpty {
                Text("用户：\(dev.username)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "nvr": return "NVR（刻录机）"
        case "ipc": return "摄像头"
        default: return "设备"
        }
    }

    static func modeLabel(_ mode: String) -> String {
        switch mode {
        case "isapi": return "海康 ISAPI"
        case "dahua": return "大华 CGI"
        case "manual": return "手动 RTSP"
        default: return "ONVIF"
        }
    }
}

struct DeviceEditView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.presentationMode) private var presentationMode
    let original: DeviceConfig?

    @State private var loaded = false
    @State private var name = ""
    @State private var host = ""
    @State private var httpPort = "80"
    @State private var rtspPort = "554"
    @State private var useHttps = false
    @State private var username = ""
    @State private var password = ""
    @State private var mode = "onvif"
    @State private var manualMain = ""
    @State private var manualSub = ""

    @State private var busy = false
    @State private var testMessage = ""
    @State private var testIsError = false
    @State private var testNote = ""
    @State private var fetched: [CameraConfig] = []
    @State private var picked: Set<String> = []
    @State private var probeModeUsed = "onvif"
    @State private var probeKind = ""
    @State private var probeManufacturer = ""
    @State private var probeModel = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("基本信息")) {
                    TextField("名称（如：东区 NVR）", text: $name)
                    TextField("地址（IP / 域名）", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    HStack {
                        Text("HTTP 端口")
                        Spacer()
                        TextField("80", text: $httpPort)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }
                    HStack {
                        Text("RTSP 端口")
                        Spacer()
                        TextField("554", text: $rtspPort)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }
                    Toggle("使用 HTTPS", isOn: $useHttps)
                    TextField("用户名", text: $username)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    SecureField("密码", text: $password)
                }

                Section(header: Text("连接方式")) {
                    Picker("连接方式", selection: $mode) {
                        Text("ONVIF（自动回退 ISAPI / 大华）").tag("onvif")
                        Text("海康 ISAPI").tag("isapi")
                        Text("大华 NVR（CGI）").tag("dahua")
                        Text("手动 RTSP").tag("manual")
                    }
                    if mode == "manual" {
                        TextField("主码流 RTSP 地址（rtsp://...）", text: $manualMain)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        TextField("子码流 RTSP 地址（可选）", text: $manualSub)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        Text("地址中如带用户名密码，会自动拆分并保存。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        Text("ONVIF 失败时会自动尝试海康 ISAPI，再尝试大华 CGI；宇视 NVR 自动读取 LAPI 通道名。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("连接测试")) {
                    Button {
                        runTest()
                    } label: {
                        HStack {
                            Text(busy ? "正在连接设备…" : "测试并获取摄像头")
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(busy)
                    if !testMessage.isEmpty {
                        Text(testMessage)
                            .font(.footnote)
                            .foregroundColor(testIsError ? .red : .green)
                    }
                    if !testNote.isEmpty {
                        Text(testNote)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if !fetched.isEmpty {
                    Section(header: Text("摄像头 / 通道（勾选要添加的）")) {
                        HStack {
                            Button("全选") { picked = Set(fetched.map { $0.id }) }
                            Spacer()
                            Text("已选 \(picked.count)/\(fetched.count)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("全不选") { picked = [] }
                        }
                        ForEach(fetched) { cam in
                            Button {
                                if picked.contains(cam.id) {
                                    picked.remove(cam.id)
                                } else {
                                    picked.insert(cam.id)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: picked.contains(cam.id) ? "checkmark.square.fill" : "square")
                                        .foregroundColor(picked.contains(cam.id) ? .accentColor : .gray)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(cam.name)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text("\(cam.mainUri)\(cam.subUri.isEmpty ? "" : " · 有子码流")")
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(original == nil ? "添加设备" : "编辑设备")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { save() }
                        .disabled(busy)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            if !loaded {
                loaded = true
                if let d = original {
                    name = d.name
                    host = d.host
                    httpPort = String(d.httpPort)
                    rtspPort = String(d.rtspPort)
                    useHttps = d.useHttps
                    username = d.username
                    password = d.password
                    mode = d.mode
                    manualMain = d.manualMainUri
                    manualSub = d.manualSubUri
                }
            }
        }
    }

    private func buildDraftDevice() -> DeviceConfig {
        var dev = original ?? DeviceConfig()
        dev.name = name.trimmingCharacters(in: .whitespaces)
        dev.host = host.trimmingCharacters(in: .whitespaces)
        dev.httpPort = Int(httpPort.trimmingCharacters(in: .whitespaces)) ?? 80
        dev.rtspPort = Int(rtspPort.trimmingCharacters(in: .whitespaces)) ?? 554
        dev.useHttps = useHttps
        dev.username = username.trimmingCharacters(in: .whitespaces)
        dev.mode = mode
        dev.manualMainUri = manualMain.trimmingCharacters(in: .whitespaces)
        dev.manualSubUri = manualSub.trimmingCharacters(in: .whitespaces)
        return dev
    }

    private func applyManualCredentialSplit() -> DeviceConfig {
        var dev = buildDraftDevice()
        if dev.mode == "manual" {
            let m = RtspUrl.splitCredentials(dev.manualMainUri)
            dev.manualMainUri = m.clean
            if !m.user.isEmpty {
                dev.username = m.user
                dev.password = m.password
                username = m.user
                password = m.password
                manualMain = m.clean
            }
            let s = RtspUrl.splitCredentials(dev.manualSubUri)
            dev.manualSubUri = s.clean
            if dev.username.isEmpty && !s.user.isEmpty {
                dev.username = s.user
                dev.password = s.password
                username = s.user
                password = s.password
            }
            manualSub = s.clean
        }
        return dev
    }

    private func errMessage(_ error: Error) -> String {
        if let h = error as? HttpError, let d = h.errorDescription { return d }
        return error.localizedDescription
    }

    private func runTest() {
        let dev = applyManualCredentialSplit()
        if dev.mode == "manual" {
            if !RtspUrl.looksLikeRtsp(dev.manualMainUri) {
                testIsError = true
                testMessage = "连接失败：请填写以 rtsp:// 开头的 RTSP 地址"
                return
            }
        } else if dev.host.isEmpty {
            testIsError = true
            testMessage = "连接失败：请填写设备地址"
            return
        }
        let pass = password
        busy = true
        testMessage = ""
        testIsError = false
        testNote = ""
        fetched = []
        picked = []
        Task {
            do {
                let res = try await DeviceProber.probe(device: dev, password: pass)
                DispatchQueue.main.async {
                    self.busy = false
                    self.testIsError = false
                    self.testMessage = "连接成功：\(res.manufacturer) \(res.model)，发现 \(res.cameras.count) 个摄像头"
                    self.testNote = res.note
                    self.fetched = res.cameras
                    self.picked = Set(res.cameras.map { $0.id })
                    self.probeModeUsed = res.modeUsed
                    self.probeKind = res.kind
                    self.probeManufacturer = res.manufacturer
                    self.probeModel = res.model
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.testIsError = true
                    self.testMessage = "连接失败：\(self.errMessage(error))"
                }
            }
        }
    }

    private func save() {
        if fetched.isEmpty {
            ToastCenter.shared.show("请先点击「测试并获取摄像头」")
            return
        }
        if picked.isEmpty {
            ToastCenter.shared.show("请至少勾选一个摄像头 / 通道")
            return
        }
        var dev = applyManualCredentialSplit()
        if dev.name.isEmpty {
            dev.name = dev.host.isEmpty ? "NVR" : dev.host
        }
        let chosen = fetched.filter { picked.contains($0.id) }
        let merged = AppStore.mergeCameras(existing: original?.cameras ?? [], fetched: chosen)
        if merged.isEmpty {
            ToastCenter.shared.show("请至少勾选一个摄像头 / 通道")
            return
        }
        dev.cameras = merged
        dev.mode = probeModeUsed
        dev.kind = probeKind
        store.upsertDevice(dev)
        ToastCenter.shared.show("已保存：\(dev.name)（\(merged.count) 路）")
        presentationMode.wrappedValue.dismiss()
    }
}
