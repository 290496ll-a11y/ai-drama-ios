import AVFoundation
import SwiftUI

// MARK: - 导航

enum AppTab: Int, Hashable, CaseIterable {
    case home, category, rank, library

    var title: String {
        switch self {
        case .home: return "首页"
        case .category: return "分类"
        case .rank: return "榜单"
        case .library: return "我的"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .category: return "square.grid.2x2.fill"
        case .rank: return "chart.bar.fill"
        case .library: return "person.fill"
        }
    }
}

/// 用 NavigationLink(value:) 推入的二级页面
enum AppRoute: Hashable {
    case search
    case settings
    case diagnostics
}

// MARK: - 播放请求

struct PlaybackRequest: Identifiable, Hashable {
    let id = UUID()
    let seriesId: String
    var title: String = ""
    var cover: String = ""
    var detail: Detail?
    /// 从第几集开始（从 1 数）；nil 表示接着上次进度，没有进度就第 1 集
    var startEpisode: Int?
    /// 续播的起播位置（毫秒）
    var resumeMs: Int?

    init(seriesId: String, title: String = "", cover: String = "", detail: Detail? = nil,
         startEpisode: Int? = nil, resumeMs: Int? = nil) {
        self.seriesId = seriesId
        self.title = title
        self.cover = cover
        self.detail = detail
        self.startEpisode = startEpisode
        self.resumeMs = resumeMs
    }
}

extension HistoryEntry {
    var asSeries: Series {
        Series(id: seriesId, title: title, cover: cover, episodes: episodeCount)
    }
}

// MARK: - 榜单清单

enum RankBoards {
    struct Board: Hashable, Identifiable {
        let id: String
        let label: String
        /// 顶部芯片用两字短名：推荐榜 → 推荐
        var short: String {
            label.hasSuffix("榜") ? String(label.dropLast()) : label
        }
    }

    /// 上游榜单清单的顺序，取自 2026-11-29 抓到的 category.options
    static let fallback: [Board] = [
        Board(id: "ranklist_hot_sc", label: "推荐榜"),
        Board(id: "ranklist_hot_play_sc", label: "热播榜"),
        Board(id: "ranklist_prestige", label: "臻果榜"),
        Board(id: "ranklist_subscribe", label: "预约榜"),
        Board(id: "ranklist_new_rank_sc", label: "新剧榜"),
        Board(id: "ranklist_hot_search_sc", label: "热搜榜"),
        Board(id: "ranklist_chase_update", label: "追更榜"),
        Board(id: "ranklist_must_watch", label: "必看榜"),
        Board(id: "ranklist_followed", label: "收藏榜"),
    ]

    static let homeShelves = ["ranklist_hot_sc", "ranklist_hot_play_sc", "ranklist_new_rank_sc"]

    static func board(_ id: String) -> Board {
        fallback.first { $0.id == id } ?? Board(id: id, label: id)
    }
}

// MARK: - 本机收藏

enum FavoriteStore {
    private static var fileURL: URL {
        AppState.dataDirectory().appendingPathComponent("favorites.json")
    }

    static func load() -> [Series] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([Series].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [Series]) {
        try? FileManager.default.createDirectory(at: AppState.dataDirectory(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - 全局状态

@MainActor
final class AppState: ObservableObject {
    enum Boot: Equatable {
        case idle, booting, ready
        case failed(String)
    }

    /// 核心数据目录名，沿用旧版本的名字以保留已注册的设备身份
    static let dataDirectoryName = "AiDrama"
    /// 核心初始化超过这个时间就当失败，让用户能重试
    private static let bootTimeoutNanos: UInt64 = 25_000_000_000

    @Published private(set) var boot: Boot = .idle
    @Published private(set) var coreInfo: CoreInfo?
    @Published private(set) var me: MeInfo = .anonymous
    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var cloudFavoriteIds: Set<String> = []
    @Published private(set) var localFavorites: [Series] = []
    @Published var selectedTab: AppTab = .home
    /// 首页剧架点"更多"时，指定榜单页要切到哪一榜
    @Published var pendingRankBoard: String?
    @Published var playback: PlaybackRequest?
    @Published var toast: String?

    let api: CoreAPI
    private var toastTask: Task<Void, Never>?
    private var audioSessionReady = false

    init(api: CoreAPI) {
        self.api = api
        localFavorites = FavoriteStore.load()
    }

    var isLoggedIn: Bool { me.loggedIn }

    var isFixture: Bool { !api.isLive }

    static func dataDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(dataDirectoryName, isDirectory: true)
    }

    // MARK: 启动

    func bootIfNeeded() async {
        guard boot == .idle else { return }
        if !api.isLive {
            boot = .ready
            return
        }
        boot = .booting
        let path = Self.dataDirectory().path
        let result: Result<CoreInfo, Error> = await withTaskGroup(of: Result<CoreInfo, Error>.self) { group in
            group.addTask {
                do { return .success(try await CoreBoot.boot(dataDir: path)) }
                catch { return .failure(error) }
            }
            group.addTask {
                do { try await Task.sleep(nanoseconds: AppState.bootTimeoutNanos) }
                catch { return .failure(CancellationError()) }
                return .failure(CoreError.callFailed("核心初始化超时，请检查网络后重试"))
            }
            let first = await group.next() ?? .failure(CoreError.callFailed("核心初始化失败"))
            group.cancelAll()
            return first
        }
        switch result {
        case .success(let info):
            coreInfo = info
            boot = .ready
            prepareAudioSession()
        case .failure(let error):
            boot = .failed(error.localizedDescription)
        }
    }

    func retryBoot() async {
        boot = .idle
        await bootIfNeeded()
    }

    /// 播放需要独占音频通道，这样锁屏后声音不断、静音键也不压不住它
    func prepareAudioSession() {
        guard !audioSessionReady else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        audioSessionReady = true
    }

    // MARK: 账号 / 历史 / 收藏

    func refreshAccount() async {
        guard api.isLive, boot == .ready else { return }
        if let info = try? await api.me() {
            me = info
        }
        if let list = try? await api.history(limit: 60) {
            history = list.items
        }
        if me.loggedIn, let favorites = try? await api.favorites() {
            cloudFavoriteIds = Set(favorites.items.map(\.seriesId))
        }
    }

    func reloadFavorites() async {
        guard api.isLive, isLoggedIn, let favorites = try? await api.favorites() else { return }
        cloudFavoriteIds = Set(favorites.items.map(\.seriesId))
    }

    func isFavorite(_ seriesId: String) -> Bool {
        isLoggedIn ? cloudFavoriteIds.contains(seriesId) : localFavorites.contains { $0.id == seriesId }
    }

    /// 切换收藏状态，返回切换之后是否已收藏
    @discardableResult
    func toggleFavorite(_ series: Series) async -> Bool {
        let adding = !isFavorite(series.id)
        if isLoggedIn {
            do {
                try await api.setFavorite(seriesId: series.id, add: adding)
                if adding {
                    cloudFavoriteIds.insert(series.id)
                } else {
                    cloudFavoriteIds.remove(series.id)
                }
            } catch {
                showToast(error.localizedDescription)
                return !adding
            }
        } else {
            localFavorites.removeAll { $0.id == series.id }
            if adding {
                localFavorites.insert(series, at: 0)
            }
            FavoriteStore.save(localFavorites)
        }
        showToast(adding ? "已收藏" : "已取消收藏")
        return adding
    }

    // MARK: 导航

    func openRank(board: String) {
        pendingRankBoard = board
        selectedTab = .rank
    }

    func play(_ detail: Detail, from episode: Int?, resumeMs: Int?) {
        playback = PlaybackRequest(seriesId: detail.id, title: detail.title, cover: detail.cover,
                                   detail: detail, startEpisode: episode, resumeMs: resumeMs)
    }

    func resume(_ entry: HistoryEntry) {
        playback = PlaybackRequest(seriesId: entry.seriesId, title: entry.title, cover: entry.cover,
                                   startEpisode: entry.episodeIndex > 0 ? entry.episodeIndex : nil,
                                   resumeMs: entry.positionMs > 0 ? entry.positionMs : nil)
    }

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }
}
