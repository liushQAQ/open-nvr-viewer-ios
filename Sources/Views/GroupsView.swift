import SwiftUI

/// Reusable grouped camera checklist: device row toggles the whole NVR, camera rows toggle single channels.
struct CameraPickerList: View {
    let devices: [DeviceConfig]
    @Binding var selected: Set<String>

    var body: some View {
        ForEach(devices) { dev in
            deviceRows(dev)
        }
    }

    @ViewBuilder private func deviceRows(_ dev: DeviceConfig) -> some View {
        let ids = dev.cameras.map { $0.id }
        let allSelected = !ids.isEmpty && ids.allSatisfy { selected.contains($0) }
        let someSelected = ids.contains { selected.contains($0) }
        Button {
            if allSelected {
                for id in ids { selected.remove(id) }
            } else {
                for id in ids { selected.insert(id) }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: allSelected ? "checkmark.square.fill" : (someSelected ? "minus.square" : "square"))
                    .foregroundColor(allSelected || someSelected ? .accentColor : .gray)
                Text("\(dev.name.isEmpty ? dev.host : dev.name)（\(ids.count) 路）")
                    .font(.subheadline)
                    .bold()
                    .foregroundColor(.primary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        ForEach(dev.cameras.sorted(by: { $0.order < $1.order })) { cam in
            Button {
                if selected.contains(cam.id) {
                    selected.remove(cam.id)
                } else {
                    selected.insert(cam.id)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: selected.contains(cam.id) ? "checkmark.square.fill" : "square")
                        .foregroundColor(selected.contains(cam.id) ? .accentColor : .gray)
                    Text(cam.name.isEmpty ? cam.originalName : cam.name)
                        .font(.subheadline)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct GroupsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.presentationMode) private var presentationMode

    @State private var draft: [CameraGroup] = []
    @State private var selectedId: String = ""
    @State private var editName: String = ""
    @State private var editCams: Set<String> = []
    @State private var loaded = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("目录（实时预览用）")) {
                    ForEach(draft) { g in
                        groupRow(g)
                    }
                    Button("新建目录") { newGroup() }
                    Button("按 NVR 生成") { generateFromDevices() }
                }

                if let idx = draft.firstIndex(where: { $0.id == selectedId }) {
                    Section(header: Text("目录设置")) {
                        TextField("目录名称", text: $editName)
                        Text("已选 \(editCams.count) 路摄像头")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Section(header: Text("目录内的摄像头（可整台 NVR 勾选，也可只勾某一路）")) {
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
                }
            }
            .navigationTitle("管理目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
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
                draft = store.data.groups
                if let first = draft.first {
                    selectGroup(first)
                }
            }
        }
    }

    private func groupRow(_ g: CameraGroup) -> some View {
        Button {
            selectGroup(g)
        } label: {
            HStack {
                Image(systemName: g.id == selectedId ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(g.id == selectedId ? .accentColor : .gray)
                Text(g.name.isEmpty ? "(未命名)" : g.name)
                    .foregroundColor(.primary)
                Spacer()
                Text("\(countFor(g)) 路")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteGroup(g)
            } label: {
                Text("删除")
            }
        }
    }

    private func countFor(_ g: CameraGroup) -> Int {
        var ids = Set(g.cameraIds)
        let devIds = Set(g.deviceIds)
        for d in store.data.devices where devIds.contains(d.id) {
            for c in d.cameras { ids.insert(c.id) }
        }
        return ids.count
    }

    private func selectGroup(_ g: CameraGroup) {
        commitCurrent()
        guard let idx = draft.firstIndex(where: { $0.id == g.id }) else { return }
        selectedId = g.id
        editName = draft[idx].name
        editCams = store.resolveCameraIds(group: draft[idx])
    }

    private func commitCurrent() {
        guard let idx = draft.firstIndex(where: { $0.id == selectedId }) else { return }
        draft[idx].name = editName.trimmingCharacters(in: .whitespaces)
        draft[idx].cameraIds = Array(editCams)
        draft[idx].deviceIds = []
    }

    private func newGroup() {
        commitCurrent()
        var n = draft.count + 1
        let names = Set(draft.map { $0.name })
        while names.contains("目录 \(n)") { n += 1 }
        let g = CameraGroup(id: newId(), name: "目录 \(n)", deviceIds: [], cameraIds: [])
        draft.append(g)
        selectedId = ""
        selectGroup(g)
    }

    private func generateFromDevices() {
        commitCurrent()
        let existing = Set(draft.map { $0.name })
        var created = 0
        for d in store.data.devices {
            let baseName = d.name.isEmpty ? d.host : d.name
            if existing.contains(baseName) { continue }
            let camIds = d.cameras.map { $0.id }
            if camIds.isEmpty { continue }
            draft.append(CameraGroup(id: newId(), name: baseName, deviceIds: [], cameraIds: camIds))
            created += 1
        }
        if created > 0 {
            ToastCenter.shared.show("已生成 \(created) 个目录")
        } else {
            ToastCenter.shared.show("每台 NVR 都已有对应目录")
        }
    }

    private func deleteGroup(_ g: CameraGroup) {
        draft.removeAll { $0.id == g.id }
        if selectedId == g.id {
            selectedId = ""
            editName = ""
            editCams = []
            if let first = draft.first { selectGroup(first) }
        }
    }

    private func saveAll() {
        commitCurrent()
        var seen = Set<String>()
        for g in draft {
            let name = g.name.trimmingCharacters(in: .whitespaces)
            if name.isEmpty {
                ToastCenter.shared.show("请输入目录名称")
                return
            }
            if seen.contains(name) {
                ToastCenter.shared.show("目录名称已存在：\(name)")
                return
            }
            seen.insert(name)
            var ids = Set(g.cameraIds)
            let devIds = Set(g.deviceIds)
            for d in store.data.devices where devIds.contains(d.id) {
                for c in d.cameras { ids.insert(c.id) }
            }
            if ids.isEmpty {
                ToastCenter.shared.show("目录「\(name)」请至少勾选一个摄像头")
                return
            }
        }
        store.data.groups = draft
        ToastCenter.shared.show("目录已保存")
        presentationMode.wrappedValue.dismiss()
    }
}
