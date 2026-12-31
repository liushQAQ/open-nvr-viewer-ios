import SwiftUI
import Combine

final class PlaybackController: ObservableObject {
    let player = PlaybackPlayer()
    private var bag = Set<AnyCancellable>()

    init() {
        player.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &bag)
    }

    @Published var cameraId: String = ""
    @Published var day: Date = Calendar.current.startOfDay(for: Date())
    @Published var proto: PlaybackProtocol = .unsupported
    @Published var segments: [RecordSegment] = []
    @Published var searching: Bool = false
    @Published var message: String = ""
    @Published var hasList: Bool = false
    @Published var playing: Bool = false
    @Published var rate: Float = 1.0

    private var currentStart: Date? = nil
    private var currentEnd: Date? = nil
    private var playToken: Int = 0

    func onAppear(store: AppStore) {
        if cameraId.isEmpty {
            if let first = store.allCameras.first {
                cameraId = first.camera.id
                refresh(store: store)
            }
        }
    }

    func selectCamera(_ id: String, store: AppStore) {
        if cameraId == id { return }
        cameraId = id
        stopPlayback()
        refresh(store: store)
    }

    func setDay(_ d: Date, store: AppStore) {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: d)
        if dayStart == day { return }
        day = dayStart
        stopPlayback()
        refresh(store: store)
    }

    func shiftDay(_ delta: Int, store: AppStore) {
        if let d = Calendar.current.date(byAdding: .day, value: delta, to: day) {
            setDay(d, store: store)
        }
    }

    func refresh(store: AppStore) {
        segments = []
        message = ""
        hasList = false
        guard let ref = store.cameraRef(id: cameraId) else {
            proto = .unsupported
            message = "请先选择摄像头"
            return
        }
        proto = NvrPlayback.detect(ref)
        if proto == .unsupported {
            message = "该摄像头不支持回放（支持海康 ISAPI、宇视 NVR、大华 NVR）"
            return
        }
        if proto == .hikvision {
            hasList = true
            searchHik(ref: ref)
        } else {
            hasList = false
            message = "该 NVR 不提供录像清单：点时间轴或「播放」按所选时间直接回放，每段 10 分钟自动续播"
        }
    }

    private func searchHik(ref: CameraRef) {
        let ch = NvrPlayback.channelOf(ref)
        if ch <= 0 {
            searching = false
            message = "无法确定通道号"
            return
        }
        let track = NvrPlayback.hikTrackId(channel: ch, sub: false)
        let start = day
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
        let camId = ref.camera.id
        searching = true
        message = ""
        let isapi = IsapiClient(host: ref.device.host, httpPort: ref.device.httpPort, rtspPort: ref.device.rtspPort,
                                https: ref.device.useHttps, user: ref.device.username, pass: ref.device.password, timeout: 12)
        Task {
            do {
                let segs = try await isapi.searchRecordings(trackId: track, start: start, end: end)
                DispatchQueue.main.async {
                    if self.cameraId != camId { return }
                    self.searching = false
                    self.segments = segs
                    self.message = segs.isEmpty ? "当天没有录像" : ""
                }
            } catch {
                let msg: String
                if let h = error as? HttpError, let d = h.errorDescription { msg = d } else { msg = error.localizedDescription }
                DispatchQueue.main.async {
                    if self.cameraId != camId { return }
                    self.searching = false
                    self.segments = []
                    self.message = "查询录像失败：\(msg)"
                }
            }
        }
    }

    func stopPlayback() {
        playToken += 1
        playing = false
        currentStart = nil
        currentEnd = nil
        player.stop()
    }

    func setRate(_ r: Float) {
        rate = r
        player.setRate(r)
    }

    func playFromStart(store: AppStore) {
        guard let ref = store.cameraRef(id: cameraId) else {
            ToastCenter.shared.show("请先选择摄像头")
            return
        }
        if proto == .unsupported {
            ToastCenter.shared.show("该摄像头不支持回放")
            return
        }
        let dayStart = day
        let dayEnd = dayStart.addingTimeInterval(86400)
        if proto == .hikvision {
            if segments.isEmpty {
                ToastCenter.shared.show("当天没有录像")
                return
            }
            if let seg = segments.first {
                playRange(ref: ref, start: seg.start, end: seg.end)
            }
        } else {
            var end = dayStart.addingTimeInterval(600)
            if end > dayEnd { end = dayEnd }
            playRange(ref: ref, start: dayStart, end: end)
        }
    }

    func playSegment(at index: Int, store: AppStore) {
        guard segments.indices.contains(index), let ref = store.cameraRef(id: cameraId) else { return }
        let seg = segments[index]
        playRange(ref: ref, start: seg.start, end: seg.end)
    }

    private func distanceToSegment(_ seg: RecordSegment, _ t: Date) -> TimeInterval {
        if t < seg.start { return seg.start.timeIntervalSince(t) }
        if t > seg.end { return t.timeIntervalSince(seg.end) }
        return 0
    }

    /// User tapped the 24h timeline at fraction 0...1.
    func tapTimeline(fraction: Double, store: AppStore) {
        guard let ref = store.cameraRef(id: cameraId) else { return }
        if proto == .unsupported { return }
        let dayStart = day
        let dayEnd = dayStart.addingTimeInterval(86400)
        let t = dayStart.addingTimeInterval(max(0, min(1, fraction)) * 86400)
        if proto == .hikvision {
            if segments.isEmpty {
                ToastCenter.shared.show("当天没有录像")
                return
            }
            if let seg = segments.first(where: { t >= $0.start && t <= $0.end }) {
                var end = seg.end
                if end <= t { end = t.addingTimeInterval(30) }
                playRange(ref: ref, start: t, end: end)
                return
            }
            if let nearest = segments.min(by: { distanceToSegment($0, t) < distanceToSegment($1, t) }) {
                ToastCenter.shared.show("该时段没有录像，已跳到最近的录像 \(TimeFmt.hms(nearest.start))")
                playRange(ref: ref, start: nearest.start, end: nearest.end)
            }
        } else {
            var start = t
            var end = start.addingTimeInterval(600)
            if end > dayEnd { end = dayEnd }
            if end <= start {
                start = dayEnd.addingTimeInterval(-60)
                end = dayEnd
            }
            playRange(ref: ref, start: start, end: end)
        }
    }

    private func playRange(ref: CameraRef, start: Date, end: Date) {
        let url = NvrPlayback.buildUrl(ref, start: start, end: end, sub: false)
        if url.isEmpty {
            ToastCenter.shared.show("该摄像头不支持回放")
            return
        }
        currentStart = start
        currentEnd = end
        playToken += 1
        let token = playToken
        player.onEnded = { [weak self] in
            guard let self = self else { return }
            if token != self.playToken { return }
            self.onPlaybackEnded(store: AppStore.shared)
        }
        player.play(url: url)
        playing = true
    }

    private func onPlaybackEnded(store: AppStore) {
        guard let ref = store.cameraRef(id: cameraId), let prevEnd = currentEnd else {
            playing = false
            return
        }
        let dayEnd = day.addingTimeInterval(86400)
        if proto == .hikvision {
            if let next = segments.first(where: { $0.start >= prevEnd.addingTimeInterval(-1) && $0.start < dayEnd }) {
                let start = max(next.start, prevEnd)
                if next.end > start {
                    playRange(ref: ref, start: start, end: next.end)
                    return
                }
            }
            playing = false
            message = "当天录像回放结束"
        } else {
            if prevEnd >= dayEnd.addingTimeInterval(-1) {
                playing = false
                message = "当天录像回放结束"
                return
            }
            let start = prevEnd
            var end = start.addingTimeInterval(600)
            if end > dayEnd { end = dayEnd }
            playRange(ref: ref, start: start, end: end)
        }
    }
}

struct PlaybackView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var ctl = PlaybackController()

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                headerBar
                TimelineBar(day: ctl.day, segments: ctl.segments) { fraction in
                    ctl.tapTimeline(fraction: fraction, store: store)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(UIColor.secondarySystemBackground))

                ZStack {
                    Color.black
                    PlaybackCanvas(player: ctl.player)
                    if ctl.player.statusKind != .playing {
                        VStack(spacing: 4) {
                            if ctl.player.statusText.isEmpty {
                                Text("选择摄像头和日期，点「播放」或时间轴开始回放")
                                    .font(.footnote)
                                    .foregroundColor(.white.opacity(0.75))
                                    .multilineTextAlignment(.center)
                            } else {
                                Text(ctl.player.statusText)
                                    .font(.callout)
                                    .foregroundColor(.white.opacity(0.9))
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.5))
                        .cornerRadius(8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)

                infoBar
                controlsBar
                if ctl.hasList {
                    segmentList
                }
            }
            .navigationTitle("录像回放")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            ctl.onAppear(store: store)
        }
        .onDisappear {
            ctl.stopPlayback()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                ctl.stopPlayback()
            }
        }
    }

    // MARK: - Header

    private var cameraLabel: String {
        if let ref = store.cameraRef(id: ctl.cameraId) {
            return ref.camera.name
        }
        return "选择摄像头"
    }

    private var headerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(store.allCameras) { ref in
                        Button("\(ref.device.name.isEmpty ? ref.device.host : ref.device.name) · \(ref.camera.name)") {
                            ctl.selectCamera(ref.camera.id, store: store)
                        }
                    }
                } label: {
                    chip("摄像头：\(cameraLabel)")
                }

                DatePicker("", selection: Binding(get: { ctl.day }, set: { d in ctl.setDay(d, store: store) }), displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .environment(\.locale, Locale(identifier: "zh_CN"))

                Button("‹ 前一天") { ctl.shiftDay(-1, store: store) }
                    .font(.system(size: 13, weight: .medium))
                Button("今天") { ctl.setDay(Date(), store: store) }
                    .font(.system(size: 13, weight: .medium))
                Button("后一天 ›") { ctl.shiftDay(1, store: store) }
                    .font(.system(size: 13, weight: .medium))
                Button("查询录像") { ctl.refresh(store: store) }
                    .font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color(UIColor.secondarySystemBackground))
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.12))
            .foregroundColor(.white)
            .cornerRadius(8)
    }

    // MARK: - Info & controls

    private var infoBar: some View {
        HStack(spacing: 6) {
            if ctl.searching {
                ProgressView().scaleEffect(0.7)
                Text("正在查询录像…")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("\(ctl.proto.title) · \(ctl.message.isEmpty ? (ctl.hasList ? "点时间轴绿色段或下方片段开始回放" : "点时间轴任意位置开始回放") : ctl.message)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(UIColor.secondarySystemBackground))
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Button("▶ 播放") { ctl.playFromStart(store: store) }
                .font(.system(size: 13, weight: .semibold))
            Button(ctl.player.isPlaying ? "⏸ 暂停" : "⏸ 继续") { ctl.player.togglePause() }
                .font(.system(size: 13, weight: .semibold))
                .disabled(!ctl.playing)
            Button("■ 停止") { ctl.stopPlayback() }
                .font(.system(size: 13, weight: .semibold))
                .disabled(!ctl.playing)
            Text(ctl.player.posText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.secondary)
            Spacer(minLength: 4)
            Menu {
                ForEach([Float(0.5), 1.0, 2.0, 4.0, 8.0], id: \.self) { r in
                    Button("\(rateLabel(r)) 倍速") { ctl.setRate(r) }
                }
            } label: {
                Text("倍速 \(rateLabel(ctl.rate))")
                    .font(.system(size: 13, weight: .medium))
            }
            Button("📷 抓拍") {
                let prefix = store.cameraRef(id: ctl.cameraId)?.camera.name ?? "回放"
                ctl.player.takeSnapshot(prefix: "回放_\(prefix)")
            }
            .font(.system(size: 13, weight: .semibold))
            .disabled(!ctl.playing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemBackground))
    }

    private func rateLabel(_ r: Float) -> String {
        if r == floor(r) { return "\(Int(r))×" }
        return "\(r)×"
    }

    // MARK: - Segments list

    private var segmentList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("录像片段（\(ctl.segments.count)）")
                    .font(.caption)
                    .bold()
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            if ctl.segments.isEmpty {
                Text(ctl.searching ? "正在查询录像…" : "当天没有录像")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(ctl.segments.indices, id: \.self) { i in
                            let seg = ctl.segments[i]
                            Button {
                                ctl.playSegment(at: i, store: store)
                            } label: {
                                HStack {
                                    Image(systemName: "play.circle")
                                        .foregroundColor(.green)
                                    Text("\(TimeFmt.hm(seg.start)) – \(TimeFmt.hm(seg.end))")
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundColor(.primary)
                                    Spacer()
                                    Text(durationText(seg.duration))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 32)
                        }
                    }
                }
            }
        }
        .frame(height: 170)
        .background(Color(UIColor.secondarySystemBackground))
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        if seconds >= 3600 { return String(format: "%.1f 小时", seconds / 3600.0) }
        if seconds >= 60 { return String(format: "%.0f 分钟", seconds / 60.0) }
        return String(format: "%.0f 秒", seconds)
    }
}

/// 24-hour timeline: green blocks are recorded periods; tap anywhere to start playback there.
struct TimelineBar: View {
    let day: Date
    let segments: [RecordSegment]
    var onTap: (Double) -> Void

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.08))
                    ForEach(segments.indices, id: \.self) { i in
                        let seg = segments[i]
                        let f0 = seg.start.timeIntervalSince(day) / 86400.0
                        let f1 = seg.end.timeIntervalSince(day) / 86400.0
                        let x = CGFloat(max(0, min(1, f0))) * w
                        let wid = max(2, CGFloat(max(0, min(1, f1) - max(0, min(1, f0)))) * w)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.green.opacity(0.75))
                            .frame(width: wid, height: geo.size.height - 8)
                            .offset(x: x, y: 4)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    let f = Double(value.location.x / w)
                    onTap(max(0, min(1, f)))
                })
            }
            .frame(height: 30)

            HStack {
                Text("00:00")
                Spacer()
                Text("06:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("18:00")
                Spacer()
                Text("24:00")
            }
            .font(.system(size: 9))
            .foregroundColor(.gray)
        }
    }
}
