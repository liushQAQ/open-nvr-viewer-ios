import SwiftUI

struct PollPlansView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.presentationMode) private var presentationMode

    var onStart: (PollPlan) -> Void

    @State private var draft: [PollPlan] = []
    @State private var selectedId: String = ""
    @State private var editName: String = ""
    @State private var editIntervalText: String = "15"
    @State private var editPageSize: Int = 4
    @State private var editCams: Set<String> = []
    @State private var loaded = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("轮询方案")) {
                    ForEach(draft) { p in
                        planRow(p)
                    }
                    Button("新建方案") { newPlan() }
                    Button("复制所选方案") { duplicatePlan() }
                }

                if let idx = draft.firstIndex(where: { $0.id == selectedId }) {
                    Section(header: Text("方案设置")) {
                        TextField("方案名称", text: $editName)
                        HStack {
                            Text("轮询间隔（5~3600 秒）")
                            Spacer()
                            TextField("秒", text: $editIntervalText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                            Text("秒")
                                .foregroundColor(.secondary)
                        }
                        Stepper(value: Binding(get: { intervalValue() }, set: { editIntervalText = String($0) }), in: 5...3600, step: 5) {
                            Text("每 \(intervalValue()) 秒切换一组")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        Picker("每屏路数", selection: $editPageSize) {
                            ForEach([1, 4, 6, 9, 16], id: \.self) { n in
                                Text(pageSizeLabel(n)).tag(n)
                            }
                        }
                        Text("已选 \(editCams.count) 路摄像头")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Section(header: Text("参与轮询的摄像头（可整台 NVR 勾选，也可只勾某一路）")) {
                        if store.data.devices.isEmpty {
                            Text("还没有设备，请先在「设备」中添加")
                                .foregroundColor(.secondary)
                        } else {
                            Button("全选") { editCams = Set(store.allCameras.map { $0.camera.id }) }
                            Button("全不选") { editCams = [] }
                            CameraPickerList(devices: store.data.devices, selected: $editCams)
                        }
                    }
                    .id(idx)

                    Section {
                        Button("开始轮询此方案") { startSelected() }
                            .font(.headline)
                    }
                }
            }
            .navigationTitle("轮询方案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { saveAll() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            if !loaded {
                loaded = true
                draft = store.data.pollPlans
                if let first = draft.first {
                    selectPlan(first)
                }
            }
        }
    }

    private func pageSizeLabel(_ n: Int) -> String {
        switch n {
        case 1: return "1 路（单画面）"
        case 4: return "4 路（2×2）"
        case 6: return "6 路（3×2）"
        case 9: return "9 路（3×3）"
        case 16: return "16 路（4×4）"
        default: return "\(n) 路"
        }
    }

    private func intervalValue() -> Int {
        let v = Int(editIntervalText.trimmingCharacters(in: .whitespaces)) ?? 15
        return min(3600, max(5, v))
    }

    private func planRow(_ p: PollPlan) -> some View {
        Button {
            selectPlan(p)
        } label: {
            HStack {
                Image(systemName: p.id == selectedId ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(p.id == selectedId ? .accentColor : .gray)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name.isEmpty ? "(未命名)" : p.name)
                        .foregroundColor(.primary)
                    Text("\(p.cameraIds.count) 路 · 每 \(p.intervalSeconds) 秒 · 每屏 \(p.pageSize) 路")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deletePlan(p)
            } label: {
                Text("删除")
            }
        }
    }

    private func selectPlan(_ p: PollPlan) {
        commitCurrent()
        guard let idx = draft.firstIndex(where: { $0.id == p.id }) else { return }
        let cur = draft[idx]
        selectedId = cur.id
        editName = cur.name
        editIntervalText = String(cur.intervalSeconds)
        editPageSize = PollingPlanner.normalizePageSize(cur.pageSize)
        editCams = Set(cur.cameraIds)
    }

    private func commitCurrent() {
        guard let idx = draft.firstIndex(where: { $0.id == selectedId }) else { return }
        draft[idx].name = editName.trimmingCharacters(in: .whitespaces)
        draft[idx].intervalSeconds = intervalValue()
        draft[idx].pageSize = PollingPlanner.normalizePageSize(editPageSize)
        draft[idx].cameraIds = Array(editCams)
    }

    private func newPlan() {
        commitCurrent()
        var n = draft.count + 1
        let names = Set(draft.map { $0.name })
        while names.contains("方案 \(n)") { n += 1 }
        let p = PollPlan(id: newId(), name: "方案 \(n)", cameraIds: [], intervalSeconds: 15, pageSize: 4)
        draft.append(p)
        selectedId = ""
        selectPlan(p)
    }

    private func duplicatePlan() {
        commitCurrent()
        guard let idx = draft.firstIndex(where: { $0.id == selectedId }) else {
            ToastCenter.shared.show("请先选择一个方案")
            return
        }
        let src = draft[idx]
        var name = src.name + " 副本"
        var n = 2
        let names = Set(draft.map { $0.name })
        while names.contains(name) {
            name = src.name + " 副本 \(n)"
            n += 1
        }
        let copy = PollPlan(id: newId(), name: name, cameraIds: src.cameraIds, intervalSeconds: src.intervalSeconds, pageSize: src.pageSize)
        draft.append(copy)
        selectedId = ""
        selectPlan(copy)
    }

    private func deletePlan(_ p: PollPlan) {
        draft.removeAll { $0.id == p.id }
        if selectedId == p.id {
            selectedId = ""
            editName = ""
            editCams = []
            if let first = draft.first { selectPlan(first) }
        }
    }

    private func validate() -> Bool {
        commitCurrent()
        var seen = Set<String>()
        for p in draft {
            let name = p.name.trimmingCharacters(in: .whitespaces)
            if name.isEmpty {
                ToastCenter.shared.show("请输入方案名称")
                return false
            }
            if seen.contains(name) {
                ToastCenter.shared.show("方案名称已存在：\(name)")
                return false
            }
            seen.insert(name)
            if p.cameraIds.isEmpty {
                ToastCenter.shared.show("方案「\(name)」请至少勾选一个摄像头")
                return false
            }
            if p.intervalSeconds < 5 || p.intervalSeconds > 3600 {
                ToastCenter.shared.show("轮询间隔需为 5~3600 秒")
                return false
            }
        }
        return true
    }

    private func saveAll() {
        if !validate() { return }
        store.data.pollPlans = draft
        ToastCenter.shared.show("轮询方案已保存")
        presentationMode.wrappedValue.dismiss()
    }

    private func startSelected() {
        if !validate() { return }
        store.data.pollPlans = draft
        guard let p = draft.first(where: { $0.id == selectedId }) else { return }
        onStart(p)
    }
}
