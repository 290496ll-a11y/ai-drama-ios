import SwiftUI

@main
struct AiDramaApp: App {
    @StateObject private var model = CoreModel.shared

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
    }
}

final class CoreModel: ObservableObject {
    static let shared = CoreModel()

    @Published var statusText = "正在初始化核心…"
    @Published var ready = false
    @Published var mediaBase = ""

    private init() {}

    /// 后台启动：init → start_http → core.info；全部同步 C 调用，禁止在主线程跑
    func boot() {
        guard !ready else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let dir = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true)[0]
                .appending("/AiDrama")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

            let initMsg = Lvguo.initCore(dataDir: dir) ?? "lvguo_init 返回空"
            _ = Lvguo.startHTTP()
            let info = Lvguo.call("core.info")

            DispatchQueue.main.async {
                guard let self, !self.ready else { return }
                if info.ok {
                    self.ready = true
                    self.mediaBase = (info.data["mediaBaseUrl"] as? String) ?? ""
                    let ver = (info.data["version"] as? String) ?? "?"
                    self.statusText = "核心就绪 v\(ver)"
                } else {
                    self.statusText = "核心初始化失败：\(info.error ?? initMsg)"
                }
            }
        }
    }
}
