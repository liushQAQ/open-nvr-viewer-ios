import SwiftUI

struct LiveView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var live = LiveController()
    @State private var showGroups = false
    @State private var showPolls = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                toolbar
                content
                if live.mode == "mosaic" {
                    bottomBar
                }
            }
        }
        .onAppear {
            live.reloadFromStore(store: store)
        }
        .onDisappear {
            live.teardown()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                live.teardown()
            } else if phase == .active && live.pageCameras.isEmpty && live.mode == "mosaic" {
                live.reloadFromStore(store: store)
            }
        }
        .onChange(of: store.data.settings) { _ in
            live.settingsChanged(store: store)
        }
        .onChange(of: store.data.devices) { _ in
            if live.mode == "mosaic" {
                live.reloadFromStore(store: store)
            }
        }
        .onChange(of: store.data.groups) { _ in
            if live.mode == "mosaic" {
                live.reloadFromStore(store: store)
            }
        }
        .sheet(isPresented: $showGroups) {
            GroupsView().environmentObject(store)
        }
        .sheet(isPresented: $showPolls) {
            PollPlansView(onStart: { plan in
                showPolls = false
                live.startPolling(plan: plan, store: store)
            }).environmentObject(store)
        }
    }

    // MARK: - Toolbar

    private var directoryLabel: String {
        if live.groupId.isEmpty {
            return "全部（\(store.allCameras.count) 路）"
        }
        let name = store.groupName(live.groupId)
        return "\(name)（\(live.sourceCameras.count) 路）"
    }

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if live.mode == "single" {
                    Button {
                        live.exitSingle(store: store)
                    } label: {
                        chipText("‹ 返回拼接", active: true)
                    }
                } else {
                    directoryMenu
                    layoutMenu
                    if !live.polling {
                        columnsMenu
                        pageSizeMenu
                    }
                }
                liveMenu
                pollMenu
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color(UIColor.secondarySystemBackground))
    }

    private var directoryMenu: some View {
        Menu {
            Button("全部（\(store.allCameras.count) 路）") {
                live.setGroup("", store: store)
            }
            ForEach(store.data.groups, id: \.id) { g in
                Button("\(g.name)（\(store.cameraCount(inGroup: g)) 路）") {
                    live.setGroup(g.id, store: store)
                }
            }
            Divider()
            Button("管理目录…") { showGroups = true }
        } label: {
            chipText("目录：\(directoryLabel)", active: false)
        }
    }

    private var layoutMenu: some View {
        Menu {
            Button("拼接画面") {
                if live.mode == "single" { live.exitSingle(store: store) }
            }
            Button("单画面") {
                enterSingleDefault()
            }
        } label: {
            chipText(live.mode == "single" ? "视图：单画面" : "视图：拼接", active: false)
        }
    }

    private var columnsLabel: String {
        let c = store.data.settings.mosaicColumns
        return c == 0 ? "自动" : "\(c) 列"
    }

    private var columnsMenu: some View {
        Menu {
            Button("自动") { store.data.settings.mosaicColumns = 0 }
            ForEach([2, 3, 4, 5], id: \.self) { c in
                Button("\(c) 列") { store.data.settings.mosaicColumns = c }
            }
        } label: {
            chipText("列数：\(columnsLabel)", active: false)
        }
    }

    private var pageSizeLabel: String {
        let s = store.data.settings.mosaicPageSize
        return s == 0 ? "全部" : "\(s)"
    }

    private var pageSizeMenu: some View {
        Menu {
            ForEach([4, 6, 9, 16, 0], id: \.self) { s in
                Button(s == 0 ? "全部" : "每页 \(s) 路") { store.data.settings.mosaicPageSize = s }
            }
        } label: {
            chipText("每页：\(pageSizeLabel)", active: false)
        }
    }

    private var liveMenu: some View {
        Menu {
            ForEach([1, 2, 3, 4, 6, 9, 12, 16, 25], id: \.self) { n in
                Button("同播 \(n) 路") { store.data.settings.maxLiveStreams = n }
            }
        } label: {
            chipText("同播：\(store.data.settings.maxLiveStreams)", active: false)
        }
    }

    private var pollMenu: some View {
        Menu {
            if live.polling {
                Button("停止轮询") { live.stopPolling(store: store) }
                Button("下一组") { live.nextPollGroup(store: store) }
                Divider()
            }
            ForEach(store.data.pollPlans, id: \.id) { plan in
                Button("\(plan.name)（\(plan.cameraIds.count) 路 · \(plan.intervalSeconds) 秒）") {
                    live.startPolling(plan: plan, store: store)
                }
            }
            Divider()
            Button("管理轮询方案…") { showPolls = true }
        } label: {
            chipText(live.polling ? "轮询中…" : "轮询", active: live.polling)
        }
    }

    private func chipText(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? Color.accentColor : Color.white.opacity(0.12))
            .foregroundColor(.white)
            .cornerRadius(8)
    }

    private func enterSingleDefault() {
        if live.sourceCameras.isEmpty {
            ToastCenter.shared.show("该目录下没有可显示的摄像头")
            return
        }
        let ref = live.pageCameras.first ?? live.sourceCameras[0]
        live.enterSingle(ref, store: store)
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        if live.mode == "single", let p = live.singlePlayer {
            SingleCameraView(
                player: p,
                candidates: live.sourceCameras.isEmpty ? store.allCameras : live.sourceCameras,
                onExit: { live.exitSingle(store: store) },
                onSwitch: { ref in live.switchSingleCamera(ref, store: store) }
            )
        } else if store.allCameras.isEmpty {
            emptyView(text: "暂无摄像头 —— 请先在「设备」中添加设备")
        } else if live.pageCameras.isEmpty {
            emptyView(text: "该目录下没有可显示的摄像头")
        } else {
            mosaicGrid
        }
    }

    private func emptyView(text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "video.slash")
                .font(.system(size: 40))
                .foregroundColor(.gray)
            Text(text)
                .font(.callout)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private var mosaicGrid: some View {
        GeometryReader { geo in
            let cols = max(1, live.columns)
            let rows = max(1, live.rows)
            let spacing: CGFloat = 2
            let totalW = max(1, geo.size.width - spacing * CGFloat(cols - 1))
            let totalH = max(1, geo.size.height - spacing * CGFloat(rows - 1))
            let cellW = totalW / CGFloat(cols)
            let cellH = totalH / CGFloat(rows)
            ZStack(alignment: .topLeading) {
                ForEach(live.pageCameras) { ref in
                    if let p = live.players[ref.id] {
                        let idx = live.pageCameras.firstIndex(where: { $0.id == ref.id }) ?? 0
                        TileView(player: p, maxLive: store.data.settings.maxLiveStreams) {
                            live.enterSingle(ref, store: store)
                        }
                        .frame(width: cellW, height: cellH)
                        .position(
                            x: CGFloat(idx % cols) * (cellW + spacing) + cellW / 2,
                            y: CGFloat(idx / cols) * (cellH + spacing) + cellH / 2
                        )
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(Color.black)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if live.polling {
                Text("轮询中 · \(live.pollPlanName) · \(live.pollInfo)")
                    .font(.caption)
                    .foregroundColor(.green)
                    .lineLimit(1)
            } else if live.pageCount > 1 {
                Button("‹ 上页") { live.prevPage(store: store) }
                    .font(.caption)
                Text("第 \(live.pageIndex + 1)/\(live.pageCount) 页")
                    .font(.caption)
                    .foregroundColor(.gray)
                Button("下页 ›") { live.nextPage(store: store) }
                    .font(.caption)
            } else {
                Text("共 \(live.pageCameras.count) 路 · 同播上限 \(store.data.settings.maxLiveStreams) 路")
                    .font(.caption)
                    .foregroundColor(.gray)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !live.pageCameras.isEmpty {
                Button("▶ 全播") { live.playAll(store: store) }
                    .font(.caption)
                Button("■ 全停") { live.stopAll() }
                    .font(.caption)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(UIColor.secondarySystemBackground))
    }
}

struct TileView: View {
    @ObservedObject var player: LivePlayer
    let maxLive: Int
    var onTap: () -> Void

    var body: some View {
        ZStack {
            LiveCanvas(player: player)
            if player.statusKind != .playing {
                statusOverlay
            }
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(player.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.55))
                        .cornerRadius(4)
                    Spacer(minLength: 0)
                    smallButton(player.useSub ? "子" : "主") { player.toggleStream() }
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    smallButton("↻") { player.reconnect() }
                    smallButton("📷") { player.takeSnapshot() }
                    smallButton(player.isLive ? "■" : "▶") { player.toggle() }
                }
            }
            .padding(4)
        }
        .background(Color.black)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
    }

    @ViewBuilder private var statusOverlay: some View {
        if player.statusKind == .paused {
            VStack(spacing: 2) {
                Text("已暂停")
                    .font(.caption)
                    .bold()
                    .foregroundColor(.white.opacity(0.85))
                Text("同播上限 \(maxLive) 路")
                    .font(.system(size: 10))
                    .foregroundColor(.gray)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.5))
            .cornerRadius(6)
        } else {
            Text(player.statusText)
                .font(.caption)
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.5))
                .cornerRadius(6)
        }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .frame(minWidth: 26, minHeight: 24)
                .padding(.horizontal, 3)
                .background(Color.black.opacity(0.6))
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }
}

struct SingleCameraView: View {
    @ObservedObject var player: LivePlayer
    let candidates: [CameraRef]
    var onExit: () -> Void
    var onSwitch: (CameraRef) -> Void

    var body: some View {
        ZStack {
            LiveCanvas(player: player)
            if player.statusKind != .playing {
                Text(player.statusKind == .paused ? "未播放" : player.statusText)
                    .font(.callout)
                    .foregroundColor(.white.opacity(0.9))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(8)
            }
            VStack {
                HStack(spacing: 6) {
                    Button(action: onExit) { topChip("‹ 返回拼接") }
                    Menu {
                        ForEach(candidates) { c in
                            Button(c.camera.name) { onSwitch(c) }
                        }
                    } label: {
                        topChip(player.displayName)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(player.useSub ? "子码流" : "主码流")
                        .font(.caption2)
                        .foregroundColor(.gray)
                    Spacer(minLength: 0)
                    topButton(player.useSub ? "切主码流" : "切子码流") { player.toggleStream() }
                    topButton("↻ 重连") { player.reconnect() }
                    topButton("📷 抓拍") { player.takeSnapshot() }
                    topButton(player.isLive ? "■ 停止" : "▶ 播放") { player.toggle() }
                }
                .padding(8)
            }
        }
        .background(Color.black)
    }

    private func topChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.6))
            .foregroundColor(.white)
            .cornerRadius(8)
    }

    private func topButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.6))
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}
