import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var updater = AppUpdater.shared
    @State private var showResetConfirm = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("实时预览")) {
                    Toggle("默认播放子码流（更省带宽）", isOn: Binding(
                        get: { store.data.settings.preferSubStream },
                        set: { store.data.settings.preferSubStream = $0 }
                    ))
                    Stepper(value: Binding(
                        get: { store.data.settings.maxLiveStreams },
                        set: { store.data.settings.maxLiveStreams = min(25, max(1, $0)) }
                    ), in: 1...25) {
                        Text("同时预览上限：\(store.data.settings.maxLiveStreams) 路")
                    }
                    Picker("拼接列数", selection: Binding(
                        get: { store.data.settings.mosaicColumns },
                        set: { store.data.settings.mosaicColumns = $0 }
                    )) {
                        Text("自动").tag(0)
                        Text("2 列").tag(2)
                        Text("3 列").tag(3)
                        Text("4 列").tag(4)
                        Text("5 列").tag(5)
                    }
                    Picker("每页路数", selection: Binding(
                        get: { store.data.settings.mosaicPageSize },
                        set: { store.data.settings.mosaicPageSize = $0 }
                    )) {
                        Text("4 路").tag(4)
                        Text("6 路").tag(6)
                        Text("9 路").tag(9)
                        Text("16 路").tag(16)
                        Text("全部").tag(0)
                    }
                }

                Section(header: Text("更新")) {
                    HStack {
                        Text("当前版本")
                        Spacer()
                        Text(SettingsView.appVersion())
                            .foregroundColor(.secondary)
                    }
                    Toggle("启动时自动检查更新（弹窗提示）", isOn: Binding(
                        get: { store.data.settings.autoCheckUpdate },
                        set: { store.data.settings.autoCheckUpdate = $0 }
                    ))
                    TextField("自定义更新清单地址（可选）", text: Binding(
                        get: { store.data.settings.updateManifestUrl },
                        set: { store.data.settings.updateManifestUrl = $0 }
                    ))
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    Button {
                        updater.check(store: store)
                    } label: {
                        HStack {
                            Text(updater.checking ? "正在检查更新…" : "检查更新")
                            Spacer()
                            if updater.checking { ProgressView() }
                        }
                    }
                    .disabled(updater.checking)
                    if !updater.statusText.isEmpty {
                        Text(updater.statusText)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    if let u = updater.available, !u.preferredUrl.isEmpty {
                        Button {
                            updater.install(u)
                        } label: {
                            Text("立即更新到 \(u.version)（巨魔自动安装）")
                                .foregroundColor(.green)
                        }
                    }
                    Text("更新通过巨魔（TrollStore）下载并覆盖安装，配置保留。需先在 TrollStore → 设置里打开「URL Scheme Enabled」并点「Rebuild Now」注销生效（只需一次）。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("说明")) {
                    Text("子码流：在 NVR 上把相机的子码流分辨率 / 码率调到最低，可显著降低局域网带宽。实时预览默认走子码流，单画面或回放可切主码流。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Text("回放：录像保留在 NVR 硬盘上；本 APP 不录制、不保存录像、不上传任何数据。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Text("抓拍：保存在系统相册，同时在应用目录 Documents/Snapshots 保留一份。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("关于")) {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(SettingsView.appVersion())
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("开源许可")
                        Spacer()
                        Text("MIT")
                            .foregroundColor(.secondary)
                    }
                    Text("OpenNVR 查看器 iOS 客户端 · 局域网使用 · 配置保存在本机 Documents/config.json")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section {
                    Button(role: .destructive) {
                        showResetConfirm = true
                    } label: {
                        Text("清空全部配置（设备 / 目录 / 方案）")
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("确定清空全部配置？设备、目录、轮询方案都会被删除。", isPresented: $showResetConfirm, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    store.data = AppData()
                    ToastCenter.shared.show("已清空全部配置")
                }
                Button("取消", role: .cancel) { }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    static func appVersion() -> String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.3"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "3"
        return "\(v) (\(b))"
    }
}
