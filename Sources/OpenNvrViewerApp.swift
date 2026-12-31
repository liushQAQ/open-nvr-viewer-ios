import SwiftUI

@main
struct OpenNvrViewerApp: App {
    @StateObject private var store = AppStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var toast = ToastCenter.shared
    @State private var tab: Int = 0

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $tab) {
                LiveView()
                    .tabItem { Label("实时预览", systemImage: "video") }
                    .tag(0)
                PlaybackView()
                    .tabItem { Label("回放", systemImage: "clock.arrow.circlepath") }
                    .tag(1)
                DevicesView()
                    .tabItem { Label("设备", systemImage: "server.rack") }
                    .tag(2)
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .tag(3)
            }
            .accentColor(.green)

            if let msg = toast.message {
                Text(msg)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.85))
                    .cornerRadius(10)
                    .padding(.horizontal, 24)
                    .padding(.top, 2)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: toast.message)
    }
}
