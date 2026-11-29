import SwiftUI

@MainActor
final class HomeModel: ObservableObject {
    @Published private(set) var home: HomeData?
    /// 榜单剧架的首屏数据：榜单 id → 第一页
    @Published private(set) var shelves: [String: Page] = [:]
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String?

    @Published private(set) var channels: [FeedChannel] = []
    @Published private(set) var channel = "16"
    @Published private(set) var feed: [Series] = []
    @Published private(set) var feedLoading = false
    @Published private(set) var feedMore = false
    @Published private(set) var feedError: String?

    private let api: CoreAPI
    private var loadGeneration = 0
    private var feedGeneration = 0
    private var feedCell = ""
    private var feedSession = ""
    private var feedNext = 0

    init(api: CoreAPI) {
        self.api = api
    }

    var shelfBoards: [String] { RankBoards.homeShelves }

    // MARK: 首屏

    func loadIfNeeded() async {
        if home == nil {
            await load(useCache: true)
        }
    }

    func reload() async {
        await load(useCache: false)
    }

    private func load(useCache: Bool) async {
        loadGeneration += 1
        let generation = loadGeneration
        if useCache, home == nil, let cached = api.cached("home", [:], as: HomeData.self) {
            apply(cached)
        }
        loading = true
        errorMessage = nil

        let api = self.api
        let homeTask = Task { try await api.home() }
        let boardTasks = RankBoards.homeShelves.map { board in
            (board, Task { try await api.rank(board: board) })
        }
        do {
            let data = try await homeTask.value
            guard generation == loadGeneration else { return }
            apply(data)
        } catch {
            guard generation == loadGeneration else { return }
            if home == nil {
                errorMessage = error.localizedDescription
            }
        }
        for (board, task) in boardTasks {
            if let page = try? await task.value, generation == loadGeneration {
                shelves[board] = page
            }
        }
        if generation == loadGeneration {
            loading = false
        }
    }

    private func apply(_ data: HomeData) {
        home = data
        channels = data.channels
        if channel == "16" {
            applyFeed(data.forYou, cell: data.cell, session: data.session, append: false)
        }
    }

    // MARK: 推荐流

    func switchChannel(_ id: String) async {
        guard id != channel else { return }
        channel = id
        feedGeneration += 1
        feed = []
        feedMore = false
        feedError = nil
        feedCell = ""
        feedSession = ""
        feedNext = 0
        await loadFeed(reset: true, fromHome: true)
    }

    func loadMoreFeed() async {
        guard !feedLoading, feedMore else { return }
        // 偶尔会翻到一整页重复项，这时游标还在走，多翻几次把新内容接上
        for _ in 0..<3 {
            let before = feed.count
            await loadFeed(reset: false, fromHome: false)
            if feed.count > before || !feedMore || feedError != nil { break }
        }
    }

    func retryFeed() async {
        guard !feedLoading else { return }
        feedGeneration += 1
        await loadFeed(reset: true, fromHome: false)
    }

    private func loadFeed(reset: Bool, fromHome: Bool) async {
        let api = self.api
        let generation = feedGeneration
        let channel = self.channel
        let offset = feedNext
        let cell = feedCell
        let session = feedSession
        feedLoading = true
        feedError = nil
        defer { if generation == feedGeneration { feedLoading = false } }

        do {
            let result: ForYouPage
            if reset {
                if fromHome, channel == "16", let page = home?.forYou, !page.items.isEmpty {
                    applyFeed(page, cell: home?.cell ?? "", session: home?.session ?? "", append: false)
                    return
                }
                result = try await api.forYou(channel: channel, offset: 0, cell: "", session: "")
            } else {
                result = try await api.forYou(channel: channel, offset: offset, cell: cell, session: session)
            }
            guard generation == feedGeneration else { return }
            applyFeed(result.page, cell: result.cell, session: result.session, append: !reset)
        } catch {
            guard generation == feedGeneration else { return }
            feedError = error.localizedDescription
        }
    }

    private func applyFeed(_ page: Page, cell: String, session: String, append: Bool) {
        let previousNext = feedNext
        let known = Set(feed.map(\.id))
        let fresh = page.items.filter { !$0.id.isEmpty && !known.contains($0.id) }
        if append {
            feed.append(contentsOf: fresh)
        } else {
            feed = fresh
        }
        feedCell = cell
        feedSession = session
        feedNext = page.next
        feedMore = page.more && (!fresh.isEmpty || page.next > previousNext)
        feedError = nil
    }
}

@MainActor
struct HomeView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var model: HomeModel

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: HomeModel(api: api))
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    searchEntry
                    if model.home == nil {
                        if let message = model.errorMessage {
                            ErrorRetryView(message: message) {
                                Task { await model.reload() }
                            }
                        } else {
                            LoadingView(text: "正在加载…")
                        }
                    } else {
                        if !app.history.isEmpty {
                            ContinueShelf(entries: Array(app.history.prefix(12)))
                        }
                        ForEach(model.shelfBoards, id: \.self) { board in
                            if let page = model.shelves[board], !page.items.isEmpty {
                                Shelf(title: RankBoards.board(board).label,
                                      items: page.items,
                                      showsRank: true,
                                      cardWidth: Metrics.shelfCardWidth(for: proxy.size.width),
                                      actionTitle: "更多") {
                                    app.openRank(board: board)
                                }
                            }
                        }
                        feedSection(columns: Metrics.posterColumns(for: proxy.size.width))
                    }
                }
                .padding(.vertical, 12)
            }
            .refreshable { await model.reload() }
        }
        .background(Palette.background)
        .navigationTitle("漫剧")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await model.loadIfNeeded() }
        .accessibilityIdentifier("screen.home")
    }

    private var searchEntry: some View {
        NavigationLink(value: AppRoute.search) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                Text("搜索剧名")
                    .font(.system(size: 14))
                Spacer()
            }
            .foregroundColor(Palette.textTertiary)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .neuInset(shape: Capsule())
            .padding(.horizontal, Metrics.pagePadding)
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("button.search")
    }

    private func feedSection(columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "为你推荐")
            if model.channels.count > 1 {
                ChipRow {
                    ForEach(model.channels) { item in
                        Chip(label: item.label, selected: model.channel == item.id) {
                            Task { await model.switchChannel(item.id) }
                        }
                    }
                }
            }
            if model.feed.isEmpty {
                if let message = model.feedError {
                    ErrorRetryView(message: message) {
                        Task { await model.retryFeed() }
                    }
                } else {
                    LoadingView()
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.cardSpacing), count: columns),
                          spacing: 18) {
                    ForEach(model.feed) { series in
                        NavigationLink(value: series) {
                            SeriesCard(series: series)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("card.\(series.id)")
                        .onAppear {
                            // 快滑到底时自动接下一页
                            if series.id == model.feed.last?.id {
                                Task { await model.loadMoreFeed() }
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
                feedFooter
            }
        }
    }

    @ViewBuilder
    private var feedFooter: some View {
        if model.feedLoading {
            LoadingView()
        } else if model.feedMore {
            Button {
                Task { await model.loadMoreFeed() }
            } label: {
                Text("加载更多")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Palette.textSecondary)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Palette.raised))
            }
            .buttonStyle(PressStyle())
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
    }
}

/// 继续观看：一排带进度线和断点的海报，点了直接接着上次的位置播
struct ContinueShelf: View {
    let entries: [HistoryEntry]
    @EnvironmentObject var app: AppState

    private let cardWidth: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "继续观看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Metrics.cardSpacing) {
                    ForEach(entries) { entry in
                        Button {
                            app.resume(entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                RemoteImage(urlString: entry.cover)
                                    .frame(width: cardWidth, height: cardWidth * Metrics.posterRatio)
                                    .clipShape(RoundedRectangle(cornerRadius: Metrics.posterRadius, style: .continuous))
                                    .overlay(alignment: .bottom) {
                                        ProgressLine(ratio: entry.watchedRatio ?? 0.04)
                                    }
                                    .shadow(color: .black.opacity(0.28), radius: 6, x: 3, y: 5)
                                Text(entry.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(Palette.text)
                                    .lineLimit(1)
                                Text("\(Format.episode(entry.episodeIndex)) · \(Format.clock(Double(entry.positionMs) / 1000))")
                                    .font(.system(size: 11))
                                    .foregroundColor(Palette.textTertiary)
                                    .lineLimit(1)
                            }
                            .frame(width: cardWidth)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("continue.\(entry.seriesId)")
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
        }
    }
}
