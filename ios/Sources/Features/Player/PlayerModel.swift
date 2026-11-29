import AVFoundation
import Combine
import SwiftUI

/// 一次播放的全程状态：拉详情 → 逐集取流 → 喂给 AVPlayer，同时上报进度、拉弹幕、预热下一集
@MainActor
final class PlayerModel: ObservableObject {
    enum Phase: Equatable {
        /// 还在取播放地址
        case preparing
        /// 地址有了，播放器在缓冲
        case buffering
        case playing
        case paused
        case failed(String)
        case ended
    }

    enum DanmakuArea: String, CaseIterable {
        case top = "top"
        case full = "full"
        case hidden = "hidden"

        var label: String {
            switch self {
            case .top: return "上方"
            case .full: return "全屏"
            case .hidden: return "隐藏"
            }
        }
    }

    let request: PlaybackRequest
    let player = AVPlayer()

    @Published private(set) var detail: Detail?
    /// 当前集在 episodes 数组里的下标
    @Published private(set) var index = 0
    @Published private(set) var phase: Phase = .preparing
    @Published var controlsVisible = true
    @Published var settingsVisible = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var buffered: Double = 0
    @Published private(set) var gears: [Gear] = []
    @Published private(set) var definition = ""
    @Published private(set) var videoSize: CGSize = .zero
    @Published private(set) var danmaku: [DanmakuItem] = []
    @Published var scrubbing = false

    @Published private(set) var speed: Double
    @Published private(set) var qualityCap: String
    @Published private(set) var danmakuEnabled: Bool
    @Published private(set) var danmakuArea: DanmakuArea
    @Published private(set) var danmakuOpacity: Double
    @Published private(set) var danmakuFontSize: Double
    @Published private(set) var autoNext: Bool

    private let api: CoreAPI
    /// 核心内嵌流媒体服务的基础地址，由外层在起播前填进来
    var mediaBaseUrl = ""
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var centerObservers: [NSObjectProtocol] = []
    private var loadGeneration = 0
    private var lastSavedAt = -100.0
    private var pendingSeek: Double?
    private var resumeMs: Int?
    private var resumeIndex: Int?
    private var hideTask: Task<Void, Never>?
    private var failedOnce = false

    init(request: PlaybackRequest, api: CoreAPI) {
        self.request = request
        self.api = api
        detail = request.detail
        let defaults = UserDefaults.standard
        let savedSpeed = defaults.double(forKey: Settings.speed)
        speed = savedSpeed > 0 ? savedSpeed : 1
        qualityCap = defaults.string(forKey: Settings.qualityCap) ?? "720p"
        danmakuEnabled = defaults.object(forKey: Settings.danmakuEnabled) == nil
            ? true : defaults.bool(forKey: Settings.danmakuEnabled)
        danmakuArea = DanmakuArea(rawValue: defaults.string(forKey: Settings.danmakuArea) ?? "") ?? .top
        let savedOpacity = defaults.double(forKey: Settings.danmakuOpacity)
        danmakuOpacity = savedOpacity > 0 ? savedOpacity : 0.9
        let savedSize = defaults.double(forKey: Settings.danmakuSize)
        danmakuFontSize = savedSize > 0 ? savedSize : 17
        autoNext = defaults.object(forKey: Settings.autoNext) == nil ? true : defaults.bool(forKey: Settings.autoNext)
    }

    // MARK: 便捷读取

    var currentEpisode: Episode? { detail?.episodes.indices.contains(index) == true ? detail?.episodes[index] : nil }

    var episodeCount: Int { detail?.episodes.count ?? 0 }

    var hasNext: Bool { index + 1 < episodeCount }

    var hasPrevious: Bool { index > 0 }

    var isPlaying: Bool { phase == .playing }

    // MARK: 生命周期

    func start() async {
        if detail == nil {
            do {
                let response = try await api.detail(id: request.seriesId)
                detail = response.detail
                // 没指定从哪集开始时，接上次的进度
                if request.startEpisode == nil, let progress = response.progress, progress.episodeIndex > 0 {
                    resumeIndex = progress.episodeIndex - 1
                    resumeMs = progress.positionMs
                }
            } catch {
                phase = .failed(error.localizedDescription)
                return
            }
        }
        guard let episodes = detail?.episodes, !episodes.isEmpty else {
            phase = .failed("这部剧暂时没有可播放的剧集")
            return
        }
        let wanted = (request.startEpisode ?? (resumeIndex.map { $0 + 1 }) ?? 1) - 1
        let position = episodes.indices.contains(wanted) ? wanted : 0
        observePlayer()
        await loadEpisode(position, resumeMs: request.resumeMs ?? resumeMs)
    }

    func stop() {
        saveProgress(force: true)
        loadGeneration += 1
        hideTask?.cancel()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        statusObservation = nil
        centerObservers.forEach { NotificationCenter.default.removeObserver($0) }
        centerObservers.removeAll()
        player.replaceCurrentItem(with: nil)
    }

    // MARK: 取流与起播

    func loadEpisode(_ position: Int, resumeMs startMs: Int?, forceFresh: Bool = false) async {
        guard let episodes = detail?.episodes, episodes.indices.contains(position) else { return }
        loadGeneration += 1
        let generation = loadGeneration
        let api = self.api
        index = position
        phase = .preparing
        currentTime = 0
        buffered = 0
        lastSavedAt = -100
        pendingSeek = nil
        danmaku = []
        definition = ""
        videoSize = .zero
        statusObservation = nil
        player.replaceCurrentItem(with: nil)
        duration = Double(episodes[position].duration)
        Settings.setLastEpisode(position + 1, of: request.seriesId)
        ImagePrefetcher.warm(episodes.dropFirst(position + 1).prefix(2).map(\.cover))
        controlsVisible = true

        let episode = episodes[position]
        let quality = qualityCap
        var playInfo: PlayInfo?
        var lastError: Error?
        // 第一次失败（多半是地址过期）时让核心丢掉缓存再取一次
        for fresh in (forceFresh ? [true] : [false, true]) {
            do {
                playInfo = try await api.play(vid: episode.vid, quality: quality, fresh: fresh)
                break
            } catch {
                lastError = error
                if !fresh {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            guard generation == loadGeneration else { return }
        }
        guard generation == loadGeneration else { return }
        guard let info = playInfo else {
            failedOnce = true
            phase = .failed(lastError?.localizedDescription ?? "取不到播放地址")
            return
        }
        failedOnce = false
        gears = info.gears
        definition = info.definition
        if info.width > 0, info.height > 0 {
            videoSize = CGSize(width: info.width, height: info.height)
        }
        guard let url = mediaURL(info.mediaUrl) else {
            phase = .failed("播放地址无效")
            return
        }

        phase = .buffering
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in self?.handleStatus(observed) }
        }
        pendingSeek = startMs.map { Double($0) / 1000 }
        player.replaceCurrentItem(with: item)

        // 弹幕和下一集预热都放后台，不挡起播
        let seriesId = request.seriesId
        let vid = episode.vid
        Task { [weak self] in
            if let page = try? await api.danmaku(seriesId: seriesId, vid: vid) {
                self?.danmaku = page.items
            }
        }
        if episodes.indices.contains(position + 1) {
            let nextVid = episodes[position + 1].vid
            Task { try? await api.play(vid: nextVid, quality: quality, prefetch: true) }
        }
    }

    /// 核心给的是 127.0.0.1 上的解密流地址；万一是相对路径就补上核心的基础地址
    private func mediaURL(_ raw: String) -> URL? {
        if raw.hasPrefix("http") { return URL(string: raw) }
        guard !raw.isEmpty else { return nil }
        return URL(string: mediaBaseUrl + raw)
    }

    private func observePlayer() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor in self?.tick(time) }
        }
        let center = NotificationCenter.default
        centerObservers.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                  object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleEnded() }
        })
        centerObservers.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                                  object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in self?.handlePlaybackFailure(note) }
        })
        // 来电、Siri 这类打断：先暂停，等用户自己点继续
        centerObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                                  object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            guard type == .began else { return }
            Task { @MainActor in self?.pause() }
        })
    }

    private func handleStatus(_ item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 {
                duration = seconds
            }
            beginPlayback()
        case .failed:
            let message = item.error?.localizedDescription ?? "播放器无法解码这个视频"
            if failedOnce {
                phase = .failed(message)
            } else {
                // 核心会换线路重试；这里再给一次丢弃缓存重新取流的机会
                failedOnce = true
                let position = index
                Task { await loadEpisode(position, resumeMs: Int(currentTime * 1000), forceFresh: true) }
            }
        default:
            break
        }
    }

    private func beginPlayback() {
        let seek = pendingSeek
        pendingSeek = nil
        if let seek, seek > 0.5, duration == 0 || seek < duration - 1 {
            player.seek(to: CMTime(seconds: seek, preferredTimescale: 600)) { [weak self] _ in
                Task { @MainActor in self?.resumePlayback() }
            }
        } else {
            resumePlayback()
        }
    }

    private func resumePlayback() {
        player.defaultRate = Float(speed)
        player.rate = Float(speed)
        phase = .playing
        scheduleControlsHide()
    }

    private func tick(_ time: CMTime) {
        let seconds = time.seconds
        guard seconds.isFinite else { return }
        if !scrubbing {
            currentTime = seconds
        }
        if duration <= 0, let total = player.currentItem?.duration.seconds, total.isFinite, total > 0 {
            duration = total
        }
        let ranges = player.currentItem?.loadedTimeRanges ?? []
        let end = ranges.map { ($0.timeRangeValue.start + $0.timeRangeValue.duration).seconds }.max() ?? 0
        buffered = end.isFinite ? end : 0
        if abs(seconds - lastSavedAt) >= 5 {
            lastSavedAt = seconds
            saveProgress()
        }
    }

    private func handleEnded() {
        guard phase == .playing || phase == .buffering else { return }
        lastSavedAt = -100
        saveProgress(force: true)
        if autoNext, hasNext {
            Task { await loadEpisode(index + 1, resumeMs: nil) }
        } else {
            phase = .ended
            controlsVisible = true
        }
    }

    private func handlePlaybackFailure(_ note: Notification) {
        guard phase == .playing || phase == .buffering else { return }
        let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
        phase = .failed(message ?? "播放中断，请重试")
        controlsVisible = true
    }

    // MARK: 播放控制

    func togglePlay() {
        if phase == .paused {
            resumePlayback()
        } else if phase == .playing || phase == .buffering {
            pause()
        } else if phase == .ended {
            seek(to: 0)
            resumePlayback()
        }
    }

    func pause() {
        hideTask?.cancel()
        player.pause()
        if phase == .playing || phase == .buffering {
            phase = .paused
        }
        saveProgress(force: true)
        controlsVisible = true
    }

    func seek(to seconds: Double) {
        guard duration > 0 else { return }
        let clamped = min(max(0, seconds), max(0, duration - 0.25))
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = self.player.currentTime().seconds
                self.saveProgress(force: true)
            }
        }
    }

    func skip(_ seconds: Double) {
        seek(to: currentTime + seconds)
    }

    func playNext() {
        guard hasNext else { return }
        saveProgress(force: true)
        Task { await loadEpisode(index + 1, resumeMs: nil) }
    }

    func playPrevious() {
        if currentTime > 3 {
            seek(to: 0)
        } else if hasPrevious {
            saveProgress(force: true)
            Task { await loadEpisode(index - 1, resumeMs: nil) }
        }
    }

    func retry() {
        Task { await loadEpisode(index, resumeMs: Int(currentTime * 1000)) }
    }

    /// 上下滑换集的入口：direction > 0 往下一集，< 0 往上一集
    func swipeSwitch(direction: Int) {
        if direction > 0 {
            playNext()
        } else {
            playPrevious()
        }
    }

    // MARK: 设置

    func setSpeed(_ value: Double) {
        speed = value
        UserDefaults.standard.set(value, forKey: Settings.speed)
        player.defaultRate = Float(value)
        if phase == .playing || phase == .buffering {
            player.rate = Float(value)
        }
    }

    func setQuality(_ quality: String) {
        guard quality != qualityCap else { return }
        qualityCap = quality
        UserDefaults.standard.set(quality, forKey: Settings.qualityCap)
        let position = currentTime
        Task { await loadEpisode(index, resumeMs: Int(position * 1000)) }
    }

    func setDanmakuEnabled(_ enabled: Bool) {
        danmakuEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Settings.danmakuEnabled)
    }

    func setDanmakuArea(_ area: DanmakuArea) {
        danmakuArea = area
        UserDefaults.standard.set(area.rawValue, forKey: Settings.danmakuArea)
    }

    func setDanmakuOpacity(_ value: Double) {
        danmakuOpacity = value
        UserDefaults.standard.set(value, forKey: Settings.danmakuOpacity)
    }

    func setDanmakuFontSize(_ value: Double) {
        danmakuFontSize = value
        UserDefaults.standard.set(value, forKey: Settings.danmakuSize)
    }

    func setAutoNext(_ enabled: Bool) {
        autoNext = enabled
        UserDefaults.standard.set(enabled, forKey: Settings.autoNext)
    }

    // MARK: 控件自动隐藏

    func showControls() {
        controlsVisible = true
        scheduleControlsHide()
    }

    func scheduleControlsHide() {
        hideTask?.cancel()
        guard phase == .playing else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            if phase == .playing, !scrubbing, !settingsVisible {
                withAnimation(.easeOut(duration: 0.18)) { controlsVisible = false }
            }
        }
    }

    // MARK: 进度

    private func saveProgress(force: Bool = false) {
        guard let episode = currentEpisode, !episode.vid.isEmpty else { return }
        let positionMs = Int(max(0, currentTime) * 1000)
        Task { try? await api.reportProgress(entry: HistoryEntry(
            seriesId: request.seriesId,
            title: detail?.title ?? request.title,
            cover: detail?.cover ?? request.cover,
            vid: episode.vid,
            episodeIndex: index + 1,
            episodeCount: episodeCount,
            positionMs: positionMs,
            time: Date().timeIntervalSince1970 * 1000
        )) }
    }
}
