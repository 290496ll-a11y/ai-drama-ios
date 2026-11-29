import AVFoundation
import SwiftUI
import UIKit

// MARK: - 报告结构

struct DiagStep: Codable, Identifiable {
    let name: String
    let ok: Bool
    let milliseconds: Int
    let detail: String

    var id: String { name }
}

struct DiagReport: Codable {
    var device: [String: String]
    var steps: [DiagStep]
    var finishedAt: Date

    var plainText: String {
        let head = device.keys.sorted().map { "\($0)：\(device[$0] ?? "")" }.joined(separator: "\n")
        let body = steps.map { "\($0.ok ? "✓" : "✗") \($0.name)（\($0.milliseconds) ms）：\($0.detail)" }
            .joined(separator: "\n")
        return head + "\n" + body
    }
}

// MARK: - 检测流程
// 按真实使用顺序把链路走一遍：核心 → 首页 → 详情 → 取流 → 播放器首帧。
// 出问题时用户不用懂技术，把结果截图发过来就能定位是哪一步坏了。

@MainActor
final class DiagnosticsRunner: ObservableObject {
    @Published private(set) var steps: [DiagStep] = []
    @Published private(set) var running = false

    private let api: CoreAPI

    init(api: CoreAPI) {
        self.api = api
    }

    static func deviceInfo(core: CoreInfo?, fixture: Bool) -> [String: String] {
        var info: [String: String] = [:]
        let device = UIDevice.current
        var system = utsname()
        uname(&system)
        let machine = withUnsafePointer(to: &system.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
        info["机型"] = machine == "arm64" || machine == "x86_64" ? "\(device.model)（模拟器）" : machine
        info["系统"] = "\(device.systemName) \(device.systemVersion)"
        info["数据源"] = fixture ? "内置样本" : "真实核心"
        if let core {
            info["核心"] = "v\(core.version) · \(core.target)"
            info["流媒体"] = core.mediaBaseUrl
        }
        return info
    }

    func run(core: CoreInfo?, fixture: Bool) async -> DiagReport {
        running = true
        steps = []
        let device = Self.deviceInfo(core: core, fixture: fixture)
        var seriesId = ""
        var episodeVid = ""
        var mediaURL: URL?

        await step("核心信息") {
            let info = try await api.coreInfo()
            return "v\(info.version) · \(info.target) · 流媒体 \(info.mediaBaseUrl)"
        }
        await step("首页") {
            let home = try await api.home()
            if let first = home.forYou.items.first { seriesId = first.id }
            return "继续观看 \(home.continueWatching.count) 条 · 推荐 \(home.forYou.items.count) 条 · 频道 \(home.channels.map(\.label).joined(separator: " / "))"
        }
        await step("推荐榜") {
            let page = try await api.rank(board: "ranklist_hot_sc")
            return "\(page.items.count) 条 · 还能翻页=\(page.more)"
        }
        await step("分类选项") {
            let options = try await api.categoryOptions(type: "all")
            return "类型 \(options.types.count) 个 · 榜单 \(options.boards.count) 个"
        }
        await step("搜索") {
            let result = try await api.search("总裁", page: 1)
            return "“总裁” \(result.items.count) 条"
        }
        await step("详情") {
            guard !seriesId.isEmpty else { throw CoreError.callFailed("首页没有返回剧集，无法测试详情") }
            let response = try await api.detail(id: seriesId)
            if let episode = response.detail.episodes.first { episodeVid = episode.vid }
            return "《\(response.detail.title)》共 \(response.detail.episodes.count) 集"
        }
        await step("取流") {
            guard !episodeVid.isEmpty else { throw CoreError.callFailed("没有可测试的分集") }
            let info = try await api.play(vid: episodeVid, quality: "720p")
            mediaURL = URL(string: info.mediaUrl)
            return "清晰度 \(info.definition) · \(info.width)×\(info.height) · 档位 \(info.gears.map(\.definition).joined(separator: " / "))"
        }
        await step("播放器起播") {
            guard let url = mediaURL else { throw CoreError.callFailed("没有播放地址") }
            return try await Self.probePlayback(url: url)
        }
        await step("弹幕") {
            guard !seriesId.isEmpty, !episodeVid.isEmpty else { throw CoreError.callFailed("没有可测试的分集") }
            let page = try await api.danmaku(seriesId: seriesId, vid: episodeVid)
            return "\(page.items.count) 条（未登录时平台只下发少量）"
        }

        running = false
        return DiagReport(device: device, steps: steps, finishedAt: Date())
    }

    private func step(_ name: String, _ work: () async throws -> String) async {
        let started = Date()
        do {
            let detail = try await work()
            steps.append(DiagStep(name: name, ok: true, milliseconds: Self.elapsed(since: started), detail: detail))
        } catch {
            steps.append(DiagStep(name: name, ok: false, milliseconds: Self.elapsed(since: started),
                                  detail: error.localizedDescription))
        }
    }

    private static func elapsed(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }

    /// 真的让 AVPlayer 起播并等到第一帧画面，验证"取到的地址在这台设备上能解码"
    private static func probePlayback(url: URL) async throws -> String {
        let started = Date()
        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        player.play()
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if item.status == .failed {
                throw CoreError.callFailed(item.error?.localizedDescription ?? "播放器加载失败")
            }
            if item.status == .readyToPlay, output.hasNewPixelBuffer(forItemTime: item.currentTime()) {
                _ = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil)
                return "首帧 \(elapsed(since: started)) ms"
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw CoreError.callFailed("30 秒内没有出首帧（播放器状态 \(item.status.rawValue)）")
    }
}

// MARK: - 自动诊断（CI 冒烟用）
// 启动参数带 -AutoDiagnose 时，开屏后自动跑一遍并把报告写到环境变量 DIAG_OUT 指定的路径。

enum AutoDiagnose {
    @MainActor
    static func runIfRequested(app: AppState) async {
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("-AutoDiagnose"), app.api.isLive, app.boot == .ready else { return }
        let runner = DiagnosticsRunner(api: app.api)
        let report = await runner.run(core: app.coreInfo, fixture: app.isFixture)
        guard let target = process.environment["DIAG_OUT"], !target.isEmpty else { return }
        if let data = try? JSONEncoder().encode(report) {
            try? data.write(to: URL(fileURLWithPath: target), options: .atomic)
        }
    }
}

// MARK: - 页面

struct DiagnosticsView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var runner: DiagnosticsRunner

    init(api: CoreAPI) {
        _runner = StateObject(wrappedValue: DiagnosticsRunner(api: api))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                deviceCard
                ForEach(runner.steps) { item in
                    stepRow(item)
                }
                if runner.running {
                    HStack(spacing: 10) {
                        ProgressView().tint(Palette.cream)
                        Text("检测中…")
                            .font(.system(size: 14))
                            .foregroundColor(Palette.textSecondary)
                    }
                    .padding(.vertical, 8)
                }
                HStack(spacing: 12) {
                    Button {
                        Task { _ = await runner.run(core: app.coreInfo, fixture: app.isFixture) }
                    } label: {
                        Text(runner.steps.isEmpty ? "开始检测" : "重新检测")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Palette.ink)
                            .padding(.horizontal, 24)
                            .frame(height: 42)
                            .neuSelected(shape: Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(runner.running)
                    .accessibilityIdentifier("button.runDiagnostics")
                    if !runner.steps.isEmpty {
                        Button {
                            UIPasteboard.general.string = reportText
                        } label: {
                            Text("复制结果")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Palette.text)
                                .padding(.horizontal, 24)
                                .frame(height: 42)
                                .neuRaised(shape: Capsule())
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .background(Palette.background)
        .navigationTitle("运行诊断")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            if runner.steps.isEmpty, !runner.running {
                _ = await runner.run(core: app.coreInfo, fixture: app.isFixture)
            }
        }
        .accessibilityIdentifier("screen.diagnostics")
    }

    private var reportText: String {
        runner.steps.map { "\($0.ok ? "✓" : "✗") \($0.name)（\($0.milliseconds) ms）：\($0.detail)" }
            .joined(separator: "\n")
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(DiagnosticsRunner.deviceInfo(core: app.coreInfo, fixture: app.isFixture).keys.sorted(), id: \.self) { key in
                if let value = DiagnosticsRunner.deviceInfo(core: app.coreInfo, fixture: app.isFixture)[key] {
                    HStack(alignment: .top) {
                        Text(key)
                            .font(.system(size: 13))
                            .foregroundColor(Palette.textTertiary)
                            .frame(width: 60, alignment: .leading)
                        Text(value)
                            .font(.system(size: 13))
                            .foregroundColor(Palette.textSecondary)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(16)
        .neuInset(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func stepRow(_ step: DiagStep) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: step.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 18))
                .foregroundColor(step.ok ? Color(hex: 0x6FBF84) : Palette.danger)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(step.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.text)
                    Text("\(step.milliseconds) ms")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textTertiary)
                }
                Text(step.detail)
                    .font(.system(size: 13))
                    .foregroundColor(step.ok ? Palette.textSecondary : Palette.danger)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .neuRaised(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("diag.\(step.name)")
    }
}
