import SwiftUI

@main
struct AiDramaApp: App {
    @StateObject private var app: AppState

    init() {
        // -FixtureMode：不碰核心，用内置样本把界面跑起来（CI 截图自检用）。
        // 被单元测试宿主加载时同样走样本，免得测试一启动就去初始化核心。
        let process = ProcessInfo.processInfo
        let fixture = process.arguments.contains("-FixtureMode")
            || process.environment["XCTestConfigurationFilePath"] != nil
            || process.environment["XCTestBundlePath"] != nil
        let core: CoreAPI = fixture ? FixtureCore() : LiveCore()
        _app = StateObject(wrappedValue: AppState(api: core))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ZStack {
            switch app.boot {
            case .ready:
                MainTabView()
            case .failed(let message):
                BootFailureView(message: message)
            case .idle, .booting:
                SplashView()
            }
            if let toast = app.toast {
                VStack {
                    Spacer()
                    ToastView(text: toast)
                }
            }
        }
        .animation(.easeInOut(duration: 0.22), value: app.toast)
        .fullScreenCover(item: $app.playback) { request in
            PlayerView(request: request, api: app.api)
                .environmentObject(app)
        }
        .task {
            await app.bootIfNeeded()
            await app.refreshAccount()
            await AutoDiagnose.runIfRequested(app: app)
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        TabView(selection: $app.selectedTab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                NavigationStack {
                    TabRoot(api: app.api) {
                        page(for: tab)
                    }
                }
                .tabItem {
                    Label(tab.title, systemImage: tab.systemImage)
                }
                .tag(tab)
            }
        }
        .tint(Palette.cream)
        .toolbarBackground(Palette.background.opacity(0.94), for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    @ViewBuilder
    private func page(for tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView(api: app.api)
        case .category: CategoryView(api: app.api)
        case .rank: RankView(api: app.api)
        case .library: LibraryView(api: app.api)
        }
    }
}

/// 四个底部页共用的一套跳转：点剧集进详情，点入口进搜索 / 设置 / 诊断
struct TabRoot<Content: View>: View {
    let api: CoreAPI
    @ViewBuilder var content: Content

    var body: some View {
        content
            .navigationDestination(for: Series.self) { series in
                DetailView(series: series, api: api)
            }
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .search: SearchView(api: api)
                case .settings: SettingsView(api: api)
                case .diagnostics: DiagnosticsView(api: api)
                }
            }
    }
}

struct SplashView: View {
    @EnvironmentObject var app: AppState
    @State private var slow = false

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            VStack(spacing: 22) {
                ZStack {
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(Palette.raised)
                        .frame(width: 108, height: 108)
                        .shadow(color: .black.opacity(0.34), radius: 10, x: 5, y: 7)
                        .shadow(color: .white.opacity(0.08), radius: 7, x: -4, y: -4)
                    Image(systemName: "play.fill")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundColor(Palette.cream)
                        .offset(x: 4)
                }
                Text("漫剧")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(Palette.text)
                ProgressView()
                    .tint(Palette.textSecondary)
                    .padding(.top, 6)
                if slow {
                    Text("启动时间有点长，可以重试一次")
                        .font(.system(size: 13))
                        .foregroundColor(Palette.textSecondary)
                    Button {
                        Task { await app.retryBoot() }
                    } label: {
                        Text("重试")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Palette.ink)
                            .padding(.horizontal, 30)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(Palette.cream))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .accessibilityIdentifier("view.splash")
        .task {
            // 看门狗：等太久还停在启动页，就把重试按钮亮出来
            let nanos = UInt64(AppState.splashWatchdogSeconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            slow = true
        }
    }
}

struct BootFailureView: View {
    let message: String
    @EnvironmentObject var app: AppState

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 40))
                    .foregroundColor(Palette.danger)
                Text("核心初始化失败")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Palette.text)
                Text(message)
                    .font(.system(size: 14))
                    .foregroundColor(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(8)
                    .padding(.horizontal, 36)
                    .accessibilityIdentifier("text.boot.error")
                Button {
                    Task { await app.retryBoot() }
                } label: {
                    Text("重试")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Palette.ink)
                        .padding(.horizontal, 36)
                        .padding(.vertical, 12)
                        .background(
                            Capsule().fill(Palette.cream)
                                .shadow(color: .black.opacity(0.32), radius: 7, x: 4, y: 5)
                        )
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("button.retry")
            }
        }
    }
}
