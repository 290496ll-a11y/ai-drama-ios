import SwiftUI

@MainActor
final class RankModel: ObservableObject {
    @Published private(set) var boardId = RankBoards.fallback[0].id
    @Published private(set) var items: [Series] = []
    @Published private(set) var loading = false
    @Published private(set) var more = false
    @Published private(set) var errorMessage: String?

    private let api: CoreAPI
    private var next = 0
    private var session = ""
    private var generation = 0
    private var loadedOnce = false
    /// 看过的榜单留一份，切回来直接出
    private var cache: [String: (items: [Series], next: Int, session: String, more: Bool)] = [:]

    init(api: CoreAPI) {
        self.api = api
    }

    func loadIfNeeded() async {
        guard !loadedOnce else { return }
        loadedOnce = true
        await fetch(reset: true)
    }

    func select(_ board: String) async {
        loadedOnce = true
        guard board != boardId else { return }
        boardId = board
        generation += 1
        if let cached = cache[board] {
            items = cached.items
            next = cached.next
            session = cached.session
            more = cached.more
            errorMessage = nil
            loading = false
            return
        }
        await fetch(reset: true)
    }

    func reload() async {
        await fetch(reset: true)
    }

    func loadMore() async {
        guard !loading, more else { return }
        await fetch(reset: false)
    }

    private func fetch(reset: Bool) async {
        let api = self.api
        generation += 1
        let gen = generation
        let board = boardId
        let offset = reset ? 0 : next
        let session = reset ? "" : self.session
        let known = reset ? Set<String>() : Set(items.map(\.id))
        loading = true
        errorMessage = nil
        do {
            let page = try await api.rank(board: board, offset: offset, session: session)
            guard gen == generation else { return }
            let fresh = page.items.filter { !known.contains($0.id) }
            items = reset ? fresh : items + fresh
            next = page.next
            self.session = page.session
            more = page.more && page.next > offset
            if reset {
                cache[board] = (items, next, self.session, more)
            }
        } catch {
            guard gen == generation else { return }
            errorMessage = error.localizedDescription
        }
        if gen == generation {
            loading = false
        }
    }
}

@MainActor
struct RankView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var model: RankModel

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: RankModel(api: api))
    }

    var body: some View {
        VStack(spacing: 0) {
            ChipRow {
                ForEach(RankBoards.fallback) { board in
                    Chip(label: board.short, selected: model.boardId == board.id) {
                        Task { await model.select(board.id) }
                    }
                }
            }
            GeometryReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 20) {
                        if model.items.isEmpty {
                            if model.loading {
                                LoadingView(text: "正在加载榜单…")
                            } else if let message = model.errorMessage {
                                ErrorRetryView(message: message) {
                                    Task { await model.reload() }
                                }
                            } else {
                                EmptyHint(text: "这个榜单暂时没有内容", systemImage: "chart.bar")
                            }
                        } else {
                            if model.items.count >= 3 {
                                podium(Array(model.items.prefix(3)))
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.cardSpacing),
                                                     count: Metrics.posterColumns(for: proxy.size.width)),
                                      spacing: 18) {
                                ForEach(Array(model.items.dropFirst(model.items.count >= 3 ? 3 : 0))) { series in
                                    NavigationLink(value: series) {
                                        SeriesCard(series: series, showsRank: true)
                                    }
                                    .buttonStyle(PressStyle())
                                    .accessibilityIdentifier("card.\(series.id)")
                                    .onAppear {
                                        if series.id == model.items.last?.id {
                                            Task { await model.loadMore() }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, Metrics.pagePadding)
                            if model.loading {
                                LoadingView()
                            }
                        }
                    }
                    .padding(.vertical, 12)
                }
                .refreshable { await model.reload() }
            }
        }
        .background(Palette.background)
        .navigationTitle("榜单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            // 首页剧架点"更多"跳过来时，直接切到指定的榜单
            if let board = app.pendingRankBoard {
                app.pendingRankBoard = nil
                await model.select(board)
            } else {
                await model.loadIfNeeded()
            }
        }
        .accessibilityIdentifier("screen.rank")
    }

    /// 前三名用大一点的卡，金银铜角标更醒目
    private func podium(_ top: [Series]) -> some View {
        HStack(alignment: .top, spacing: Metrics.cardSpacing) {
            ForEach(top) { series in
                NavigationLink(value: series) {
                    SeriesCard(series: series, showsRank: true)
                }
                .buttonStyle(PressStyle())
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("card.\(series.id)")
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
    }
}
