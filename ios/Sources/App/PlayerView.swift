import AVKit
import SwiftUI

// 全屏播放器：入口由 AiDramaApp 的 fullScreenCover(item: $app.playback) 弹出，
// 入参就是 AppState.playback 的模型 PlaybackRequest（所以拿不到外部传 api，从 app 环境对象里取）。
// 流程：起播集（request.startEpisode / 上次看到 / 第 1 集）→ api.play(vid:quality:) 拿 mediaUrl
// → AVPlayerViewController 播放。换清晰度 = 用新档位重新 play 并 seek 到当前进度。
// 倍速与清晰度档位定义在 Support.swift 的 Settings（与设置页共用同一份 UserDefaults）。

@MainActor
final class PlayerModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var episodes: [Episode] = []
    @Published private(set) var gears: [Gear] = []
    @Published private(set) var definition = ""
    @Published private(set) var episodeIndex = 1
    @Published private(set) var episodeTitle = ""
    @Published private(set) var title = ""
    @Published private(set) var cover = ""
    @Published var currentTime: Double = 0
    @Published private(set) var duration: Double = 0

    let player = AVPlayer()
    /// 一集播完时的钩子（先于自动连播执行）；给外层留的扩展点
    var onEpisodeEnded: (() -> Void)?

    private let request: PlaybackRequest
    private var api: CoreAPI?
    private var pendingResumeMs = 0
    private var lastReportedAt: Double = 0
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?

    init(request: PlaybackRequest) {
        self.request = request
        title = request.title
        cover = request.cover
        let fromHistory = Settings.lastEpisode(of: request.seriesId)
        episodeIndex = max(1, request.startEpisode ?? (fromHistory > 0 ? fromHistory : 1))
        pendingResumeMs = max(0, request.resumeMs ?? 0)
    }

    var hasNext: Bool { episodeIndex < episodes.count }

    /// 当前生效的倍速（读 UserDefaults，供菜单勾选态对比）
    var currentSpeed: Double {
        Double(currentRate)
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        if !request.title.isEmpty { return request.title }
        return "播放"
    }

    /// 清晰度菜单：核心给了档位用档位，否则退回 Settings.qualities
    var qualityOptions: [String] {
        if gears.isEmpty { return Settings.qualities }
        return gears.sorted { $0.shortSide > $1.shortSide }.map(\.definition)
    }

    var qualityLabel: String {
        if let gear = gears.first(where: { $0.definition == definition }), gear.height > 0 {
            return "\(gear.height)p"
        }
        return definition.isEmpty ? "清晰度" : definition
    }

    private var currentRate: Float {
        let stored = UserDefaults.standard.double(forKey: Settings.speed)
        return stored > 0 ? Float(stored) : 1.0
    }

    // MARK: 生命周期

    func setup(api: CoreAPI) async {
        self.api = api
        installObservers()
        let list = request.detail?.episodes ?? []
        if list.isEmpty {
            await fetchDetailAndStart()
        } else {
            episodes = list
            await startCurrentEpisode()
        }
    }

    func cleanup() {
        reportProgress()
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.removeObserver(endObserver)
        }
        endObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
    }

    func retry() async {
        if episodes.isEmpty {
            await fetchDetailAndStart()
        } else {
            await load(episodeIndex: episodeIndex, resumeMs: 0)
        }
    }

    private func fetchDetailAndStart() async {
        guard let api else { return }
        phase = .loading
        do {
            let response = try await api.detail(id: request.seriesId)
            episodes = response.detail.episodes
            if title.isEmpty { title = response.detail.title }
            if cover.isEmpty { cover = response.detail.cover }
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        await startCurrentEpisode()
    }

    private func startCurrentEpisode() async {
        guard !episodes.isEmpty else {
            phase = .failed("没有可播放的剧集")
            return
        }
        let index = min(max(episodeIndex, 1), episodes.count)
        episodeIndex = index
        episodeTitle = episodes[index - 1].title
        Settings.setLastEpisode(index, of: request.seriesId)
        await load(episodeIndex: index, resumeMs: pendingResumeMs)
    }

    // MARK: 播放控制

    private func load(episodeIndex index: Int, resumeMs: Int) async {
        guard let api, episodes.indices.contains(index - 1) else { return }
        phase = .loading
        let episode = episodes[index - 1]
        do {
            let info = try await api.play(vid: episode.vid, quality: preferredQuality())
            let urlString = !info.mediaUrl.isEmpty ? info.mediaUrl : (info.localFile ?? "")
            guard !urlString.isEmpty else {
                phase = .failed("没有拿到可播放的地址")
                return
            }
            gears = info.gears
            definition = info.definition.isEmpty ? preferredQuality() : info.definition
            pendingResumeMs = resumeMs
            mount(urlString: urlString)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func preferredQuality() -> String {
        let cap = UserDefaults.standard.string(forKey: Settings.qualityCap) ?? ""
        if !cap.isEmpty { return cap }
        return Settings.qualities.first ?? "1080p"
    }

    private func mount(urlString: String) {
        let url: URL
        if urlString.hasPrefix("/") {
            url = URL(fileURLWithPath: urlString)
        } else if let parsed = URL(string: urlString) {
            url = parsed
        } else {
            phase = .failed("播放地址无法解析")
            return
        }
        let item = AVPlayerItem(url: url)
        statusObservation?.invalidate()
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in self?.itemStatusChanged(item) }
        }
        player.replaceCurrentItem(item)
    }

    private func itemStatusChanged(_ item: AVPlayerItem) {
        switch item.status {
        case .readyToPlay:
            let seconds = item.duration.seconds
            duration = seconds.isFinite && seconds > 0 ? seconds : 0
            if pendingResumeMs > 0 {
                let target = Double(pendingResumeMs) / 1000
                // 结尾 3 秒内就别续了，直接重看开头
                if target < duration - 3 {
                    player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
                    currentTime = target
                } else {
                    pendingResumeMs = 0
                }
            }
            pendingResumeMs = 0
            player.play()
            player.rate = currentRate
            phase = .ready
        case .failed:
            phase = .failed(item.error?.localizedDescription ?? "播放器加载失败")
        default:
            break
        }
    }

    func setSpeed(_ value: Double) {
        UserDefaults.standard.set(value, forKey: Settings.speed)
        player.defaultRate = Float(value)
        player.rate = Float(value)
    }

    /// 换清晰度 = 换 URL 重播，并 seek 回当前进度
    func switchQuality(_ newDefinition: String) async {
        guard newDefinition != definition else { return }
        let resume = Int(currentTime * 1000)
        await load(episodeIndex: episodeIndex, resumeMs: resume)
    }

    func select(episode index: Int) async {
        guard episodes.indices.contains(index - 1) else { return }
        episodeIndex = index
        episodeTitle = episodes[index - 1].title
        Settings.setLastEpisode(index, of: request.seriesId)
        await load(episodeIndex: index, resumeMs: 0)
    }

    func playNext() async {
        guard hasNext else { return }
        await select(episode: episodeIndex + 1)
    }

    // MARK: 观察者与进度

    private func installObservers() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 2),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in self?.tick(time.seconds) }
        }
        endObserver = NotificationCenter.addObserver(
            forName: AVPlayerItem.didPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleEnded() }
        }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        currentTime = seconds
        if duration <= 0, let item = player.currentItem {
            let total = item.duration.seconds
            if total.isFinite, total > 0 { duration = total }
        }
        // 播放中每 10 秒静默上报一次进度
        if seconds - lastReportedAt >= 10 {
            lastReportedAt = seconds
            reportProgress()
        }
    }

    private func handleEnded() {
        reportProgress()
        lastReportedAt = 0
        onEpisodeEnded?()
        // 自动连播开关与设置页共用
        let autoNext = UserDefaults.standard.object(forKey: Settings.autoNext) as? Bool ?? true
        guard autoNext, hasNext else { return }
        Task { await playNext() }
    }

    func reportProgress() {
        guard currentTime > 3 else { return }
        guard episodes.indices.contains(episodeIndex - 1) else { return }
        let entry = HistoryEntry(
            seriesId: request.seriesId,
            title: title,
            cover: cover,
            vid: episodes[episodeIndex - 1].vid,
            episodeIndex: episodeIndex,
            episodeCount: episodes.count,
            positionMs: Int(currentTime * 1000),
            time: Date().timeIntervalSince1970 * 1000
        )
        Task { _ = try? await api?.reportProgress(entry: entry) }
    }
}

// MARK: - 视图

struct PlayerView: View {
    let request: PlaybackRequest

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PlayerModel
    @State private var showEpisodes = false

    init(request: PlaybackRequest) {
        self.request = request
        _model = StateObject(wrappedValue: PlayerModel(request: request))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerContainer(player: model.player)
                .ignoresSafeArea()

            switch model.phase {
            case .loading:
                LoadingView("正在拉取播放地址…")
            case .failed(let message):
                failureView(message)
            case .ready:
                EmptyView()
            }

            topBar
        }
        .task { await model.setup(api: app.api) }
        .onDisappear { model.cleanup() }
        .sheet(isPresented: $showEpisodes) {
            episodeSheet
        }
        .accessibilityIdentifier("screen.player")
    }

    // MARK: 顶栏

    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Palette.onVideo)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("button.closePlayer")

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.displayTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.onVideo)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(Palette.onVideo.opacity(0.72))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Menu {
                    ForEach(Settings.speeds, id: \.self) { value in
                        Button {
                            model.setSpeed(value)
                        } label: {
                            if abs(model.currentSpeed - value) < 0.001 {
                                Label("\(Settings.formatSpeed(value))×", systemImage: "checkmark")
                            } else {
                                Text("\(Settings.formatSpeed(value))×")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "speedometer")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(Palette.onVideo)
                        .frame(width: 34, height: 34)
                }
                .accessibilityIdentifier("menu.speed")

                Menu {
                    ForEach(model.qualityOptions, id: \.self) { option in
                        Button {
                            Task { await model.switchQuality(option) }
                        } label: {
                            if option == model.definition {
                                Label(qualityOptionLabel(option), systemImage: "checkmark")
                            } else {
                                Text(qualityOptionLabel(option))
                            }
                        }
                    }
                } label: {
                    Text(model.qualityLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Palette.onVideo)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                }
                .accessibilityIdentifier("menu.quality")

                Button {
                    showEpisodes = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(Palette.onVideo)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("button.episodes")
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.55), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .top)
            }
            Spacer()
        }
    }

    private var subtitle: String {
        if model.episodes.isEmpty { return "加载中…" }
        var parts = ["第 \(model.episodeIndex) 集 / 共 \(model.episodes.count) 集"]
        if !model.episodeTitle.isEmpty {
            parts.append(model.episodeTitle)
        }
        return parts.joined(separator: " · ")
    }

    private func qualityOptionLabel(_ option: String) -> String {
        if let gear = model.gears.first(where: { $0.definition == option }), gear.height > 0 {
            return "\(gear.height)p"
        }
        return option
    }

    // MARK: 失败态

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32))
                .foregroundColor(Palette.textTertiary)
            Text(message)
                .font(.system(size: 14))
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .padding(.horizontal, 40)
            Button {
                Task { await model.retry() }
            } label: {
                Text("重试")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.ink)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Palette.cream))
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("button.retry")
        }
    }

    // MARK: 选集面板

    private var episodeSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "选集", detail: model.episodes.isEmpty ? "" : "共 \(model.episodes.count) 集")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 10)], spacing: 10) {
                    ForEach(model.episodes) { episode in
                        Button {
                            showEpisodes = false
                            Task { await model.select(episode: episode.index) }
                        } label: {
                            Text("\(episode.index)")
                                .font(.system(size: 14, weight: episode.index == model.episodeIndex ? .bold : .medium))
                                .foregroundColor(episode.index == model.episodeIndex ? Palette.ink : Palette.text)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(episode.index == model.episodeIndex ? Palette.cream : Palette.raised)
                                )
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("episode.\(episode.index)")
                    }
                }
            }
            .padding(.vertical, 18)
        }
        .background(Palette.background)
        .presentationDetents([.medium, .large])
    }
}

/// AVPlayerViewController 的 UIViewControllerRepresentable 封装，
/// 系统播放控件（进度条 / 暂停 / 手势）直接沿用。
struct PlayerContainer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.videoGravity = .resizeAspect
        controller.showsPlaybackControls = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }
    }
}
