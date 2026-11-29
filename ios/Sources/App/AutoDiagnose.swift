import Foundation

// 自动诊断：启动参数带 "-AutoDiagnose" 时（外部自动化 / TestFlight 反馈场景触发），
// 收集核心启动状态与 core.info 结果，写入沙盒 Documents/diagnostic.json 并弹一个 toast。
// 调用点在 RootView.task（bootIfNeeded / refreshAccount 之后），所以这里能读到启动结果。

enum AutoDiagnose {
    /// 可编码的诊断快照；DiagnosticsView 的"复制"按钮也复用这个结构
    struct Snapshot: Codable {
        /// Unix 时间戳（秒）
        var generatedAt: Double
        var boot: String
        var liveCore: Bool
        var coreInfo: CoreInfo?
        var error: String?
    }

    static let fileName = "diagnostic.json"

    static func fileURL() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return documents.appendingPathComponent(fileName)
    }

    /// AppState.Boot 转成可读字符串（诊断页也用）
    static func bootText(_ boot: AppState.Boot) -> String {
        switch boot {
        case .idle: return "idle（尚未启动）"
        case .booting: return "booting（启动中）"
        case .ready: return "ready（就绪）"
        case .failed(let message): return "failed（\(message)）"
        }
    }

    // MARK: 主流程

    @MainActor
    static func runIfRequested(app: AppState) async {
        guard ProcessInfo.processInfo.arguments.contains("-AutoDiagnose") else { return }

        // bootIfNeeded 已跑完；coreInfo 若还没拿到就再主动问一次核心
        var info = app.coreInfo
        var error: String?
        if case .failed(let message) = app.boot {
            error = message
        }
        if info == nil {
            do {
                info = try await app.api.coreInfo()
            } catch {
                error = error.localizedDescription
            }
        }

        let snapshot = Snapshot(
            generatedAt: Date().timeIntervalSince1970,
            boot: bootText(app.boot),
            liveCore: app.api.isLive,
            coreInfo: info,
            error: error
        )
        let written = write(snapshot)
        app.showToast(written ? "自检完成，报告已写入 diagnostic.json" : "自检失败：无法写入 diagnostic.json")
    }

    // MARK: 落盘

    @discardableResult
    static func write(_ snapshot: Snapshot) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return false }
        let url = fileURL()
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// 诊断页展示用：已存在则返回原始 JSON 文本
    static func readExisting() -> String? {
        try? String(contentsOf: fileURL(), encoding: .utf8)
    }
}
