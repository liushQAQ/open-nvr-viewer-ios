import Foundation
import Combine

/// Drives the live-view page: directories, paging, max-live budget, single view and polling plans.
final class LiveController: ObservableObject {
    @Published var pageCameras: [CameraRef] = []
    @Published var players: [String: LivePlayer] = [:]
    @Published var pageIndex: Int = 0
    @Published var pageCount: Int = 1
    /// "mosaic" or "single"
    @Published var mode: String = "mosaic"
    @Published var columns: Int = 3
    @Published var rows: Int = 3
    @Published var polling: Bool = false
    @Published var pollPlanName: String = ""
    @Published var pollInfo: String = ""
    @Published var singleCamera: CameraRef? = nil
    @Published var singlePlayer: LivePlayer? = nil
    @Published var sourceCameras: [CameraRef] = []
    @Published var groupId: String = ""

    private var mosaicPages: [[CameraRef]] = []
    private var pageSize: Int = 9
    private var pollTimer: Timer?
    private var pollPages: [[CameraRef]] = []
    private var pollPlan: PollPlan? = nil
    private var pollIndex: Int = 0
    private var pollColumns: Int = 2
    private var pollRows: Int = 2
    private var lastLayoutSignature: String = ""

    // MARK: - Lifecycle

    func reloadFromStore(store: AppStore) {
        stopPollingInternal(clearState: true)
        teardownSingle()
        mode = "mosaic"
        groupId = store.data.settings.liveGroupId
        if !groupId.isEmpty && !store.data.groups.contains(where: { $0.id == groupId }) {
            groupId = ""
        }
        sourceCameras = store.cameraRefs(inGroup: groupId)
        lastLayoutSignature = layoutSignature(store: store)
        rebuildMosaic(store: store, resetPage: true)
    }

    /// Leaving the live tab or backgrounding: release every stream to save bandwidth/battery.
    func teardown() {
        stopPollingInternal(clearState: true)
        teardownSingle()
        for (_, p) in players { p.shutdown() }
        players = [:]
        pageCameras = []
        mode = "mosaic"
    }

    private func layoutSignature(store: AppStore) -> String {
        let s = store.data.settings
        let ids = sourceCameras.map { $0.id + ":" + $0.camera.name }.joined(separator: ",")
        return "\(s.mosaicColumns)|\(s.mosaicPageSize)|\(groupId)|\(ids)"
    }

    // MARK: - Directory / settings changes

    func setGroup(_ id: String, store: AppStore) {
        stopPollingInternal(clearState: true)
        teardownSingle()
        mode = "mosaic"
        store.data.settings.liveGroupId = id
        groupId = id
        sourceCameras = store.cameraRefs(inGroup: id)
        lastLayoutSignature = layoutSignature(store: store)
        rebuildMosaic(store: store, resetPage: true)
    }

    func settingsChanged(store: AppStore) {
        updateBudget(store: store)
        if polling || mode == "single" { return }
        let sig = layoutSignature(store: store)
        if sig != lastLayoutSignature {
            reloadFromStore(store: store)
        }
    }

    // MARK: - Mosaic paging

    private func autoColumns(for pageSize: Int) -> Int {
        switch pageSize {
        case 1: return 1
        case 2: return 2
        case 4: return 2
        case 6: return 3
        case 9: return 3
        case 16: return 4
        default:
            let c = Int(ceil(sqrt(Double(max(1, pageSize)))))
            return min(5, max(1, c))
        }
    }

    private func rebuildMosaic(store: AppStore, resetPage: Bool) {
        let s = store.data.settings
        let all = sourceCameras.filter { !$0.camera.excludeFromMosaic }
        var size = s.mosaicPageSize == 0 ? max(1, all.count) : s.mosaicPageSize
        if size < 1 { size = 1 }
        pageSize = size
        mosaicPages = PollingPlanner.buildPages(all, pageSize: size)
        pageCount = max(1, mosaicPages.count)
        if resetPage { pageIndex = 0 }
        if pageIndex >= pageCount { pageIndex = pageCount - 1 }
        if pageIndex < 0 { pageIndex = 0 }
        let cols = s.mosaicColumns != 0 ? s.mosaicColumns : autoColumns(for: size)
        columns = min(5, max(1, cols))
        rows = max(1, Int(ceil(Double(size) / Double(columns))))
        loadCurrentPage(store: store)
    }

    private func currentMosaicCameras() -> [CameraRef] {
        if pageIndex >= 0 && pageIndex < mosaicPages.count { return mosaicPages[pageIndex] }
        return []
    }

    private func loadCurrentPage(store: AppStore) {
        applyCameras(currentMosaicCameras(), store: store)
    }

    func nextPage(store: AppStore) {
        if polling || mode != "mosaic" || pageCount <= 1 { return }
        pageIndex = (pageIndex + 1) % pageCount
        loadCurrentPage(store: store)
    }

    func prevPage(store: AppStore) {
        if polling || mode != "mosaic" || pageCount <= 1 { return }
        pageIndex = (pageIndex + pageCount - 1) % pageCount
        loadCurrentPage(store: store)
    }

    // MARK: - Player pool

    private func applyCameras(_ cams: [CameraRef], store: AppStore) {
        let newIds = Set(cams.map { $0.id })
        for (id, p) in players where !newIds.contains(id) {
            p.shutdown()
            players.removeValue(forKey: id)
        }
        var next: [String: LivePlayer] = [:]
        for c in cams {
            if let existing = players[c.id] {
                next[c.id] = existing
            } else {
                next[c.id] = LivePlayer(ref: c, preferSub: store.data.settings.preferSubStream)
            }
        }
        players = next
        pageCameras = cams
        updateBudget(store: store)
    }

    /// Start paused tiles while under the max-live budget; stop surplus tiles when the budget shrinks.
    func updateBudget(store: AppStore) {
        let budget = max(1, min(25, store.data.settings.maxLiveStreams))
        var used = 0
        for c in pageCameras {
            guard let p = players[c.id] else { continue }
            if p.isLive {
                if used < budget {
                    used += 1
                } else {
                    p.stop()
                }
            }
        }
        for c in pageCameras {
            guard let p = players[c.id] else { continue }
            if !p.isLive && used < budget {
                p.play()
                used += 1
            }
        }
    }

    func stopAll() {
        for c in pageCameras {
            players[c.id]?.stop()
        }
    }

    func playAll(store: AppStore) {
        updateBudget(store: store)
    }

    // MARK: - Single view

    func enterSingle(_ ref: CameraRef, store: AppStore) {
        stopPollingInternal(clearState: true)
        let existing = players[ref.id]
        for (id, p) in players where id != ref.id {
            p.shutdown()
        }
        players = [:]
        pageCameras = []
        mode = "single"
        singleCamera = ref
        let p = existing ?? LivePlayer(ref: ref, preferSub: store.data.settings.preferSubStream)
        singlePlayer = p
        if !p.isLive {
            p.play()
        }
    }

    func switchSingleCamera(_ ref: CameraRef, store: AppStore) {
        if singleCamera?.camera.id == ref.camera.id { return }
        singlePlayer?.shutdown()
        singlePlayer = nil
        singleCamera = ref
        let p = LivePlayer(ref: ref, preferSub: store.data.settings.preferSubStream)
        singlePlayer = p
        p.play()
    }

    func exitSingle(store: AppStore) {
        teardownSingle()
        mode = "mosaic"
        rebuildMosaic(store: store, resetPage: false)
    }

    private func teardownSingle() {
        singlePlayer?.shutdown()
        singlePlayer = nil
        singleCamera = nil
    }

    // MARK: - Polling plans

    func startPolling(plan: PollPlan, store: AppStore) {
        let all = store.allCameras
        let idSet = Set(plan.cameraIds)
        let refs = all.filter { idSet.contains($0.camera.id) }
        if refs.isEmpty {
            ToastCenter.shared.show("方案「\(plan.name)」里没有可用摄像头")
            return
        }
        let size = PollingPlanner.normalizePageSize(plan.pageSize)
        let pages = PollingPlanner.buildPages(refs, pageSize: size)
        if pages.isEmpty {
            ToastCenter.shared.show("方案里没有可用摄像头")
            return
        }
        stopPollingInternal(clearState: true)
        teardownSingle()
        mode = "mosaic"
        pollPlan = plan
        pollPages = pages
        pollIndex = 0
        polling = true
        pollPlanName = plan.name
        let grid = PollingPlanner.gridFor(size)
        pollColumns = grid.columns
        pollRows = grid.rows
        columns = pollColumns
        rows = pollRows
        pageCount = pages.count
        pageIndex = 0
        store.data.settings.activePollPlanId = plan.id
        updatePollInfo(plan: plan)
        applyPollPage(store: store)
        schedulePollTimer(plan: plan, store: store)
        ToastCenter.shared.show("轮询已开始：\(pages.count) 组，每 \(plan.intervalSeconds) 秒")
    }

    private func schedulePollTimer(plan: PollPlan, store: AppStore) {
        pollTimer?.invalidate()
        let interval = TimeInterval(max(5, plan.intervalSeconds))
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.nextPollGroup(store: store)
        }
        pollTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func applyPollPage(store: AppStore) {
        if pollIndex < 0 || pollIndex >= pollPages.count { return }
        pageIndex = pollIndex
        pageCount = pollPages.count
        columns = pollColumns
        rows = pollRows
        applyCameras(pollPages[pollIndex], store: store)
    }

    func nextPollGroup(store: AppStore) {
        if !polling || pollPages.isEmpty { return }
        pollIndex = (pollIndex + 1) % pollPages.count
        applyPollPage(store: store)
        updatePollInfo(plan: pollPlan)
    }

    private func updatePollInfo(plan: PollPlan?) {
        let total = pollPages.count
        let idx = min(pollIndex + 1, total)
        let iv = plan?.intervalSeconds ?? 15
        pollInfo = "第 \(idx)/\(total) 组 · 每 \(iv) 秒"
    }

    func stopPolling(store: AppStore) {
        let was = polling
        stopPollingInternal(clearState: true)
        if was {
            mode = "mosaic"
            groupId = store.data.settings.liveGroupId
            sourceCameras = store.cameraRefs(inGroup: groupId)
            lastLayoutSignature = layoutSignature(store: store)
            rebuildMosaic(store: store, resetPage: true)
        }
    }

    private func stopPollingInternal(clearState: Bool) {
        pollTimer?.invalidate()
        pollTimer = nil
        pollPages = []
        pollPlan = nil
        pollIndex = 0
        polling = false
        if clearState {
            pollPlanName = ""
            pollInfo = ""
        }
    }
}
