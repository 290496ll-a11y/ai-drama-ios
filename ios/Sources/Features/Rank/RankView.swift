import SwiftUI

// MARK: - 数据

@MainActor
final class RankModel: ObservableObject {
    @Published private(set) var board = ""
    @Published private(set) var items: [Series] = []
    @Published private(set) var loading = false
    @Published private(set) var loadingMore = false
    @Published private(set) var more = false
    @Published private(set) var errorMessage: String?

    private let api: CoreAPI
    private var session = ""
    private var next = 0
    private var generation = 0
    private var startedOnce = false

    init(api: CoreAPI) {
        self.api = api
    }

    func loadIfNeeded() async {
        guard !startedOnce else { return }
        startedOnce = true
        if board.isEmpty {
            board = RankBoards.fallback.first?.id ?? "ranklist_hot_sc"
        }
        await loadFirstPage()
    }

    func reload() async {
        await loadFirstPage()
    }

    func switchBoard(_ id: String) async {
        board = id
        await loadFirstPage()
    }

    func loadMore() async {
        guard more, !loadingMore, !loading else { return }
        generation += 1
        let gen = generation
        loadingMore = true
        defer { if gen == generation { loadingMore = false } }

        do {
            let page = try await api.rank(board: board, offset: next, session: session)
            guard gen == generation else { return }
            apply(page, append: true)
        } catch {
            // 翻页失败不打断已有内容，滚到底时会再试
        }
    }

    // MARK: 内部

    private func loadFirstPage() async {
        generation += 1
        let gen = generation
        loading = true
        errorMessage = nil
        items = []
        more = false
        next = 0
        session = ""
        defer { if gen == generation { loading = false } }

        // 榜单首页有缓存，先画一版再拿新的，避免白屏
        if let cached: Page = api.cached("rank", ["board": board, "offset": 0, "session": ""]),
           !cached.items.isEmpty {
            apply(cached, append: false)
        }
        do {
            let page = try await api.rank(board: board, offset: 0, session: "")
            guard gen == generation else { return }
            apply(page, append: false)
        } catch {
            guard gen == generation else { return }
            if items.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func apply(_ page: Page, append: Bool) {
        let previousNext = next
        let known = Set(items.map(\.id))
        let fresh = page.items.filter { !$0.id.isEmpty && !known.contains($0.id) }
        if append {
            items.append(contentsOf: fresh)
        } else {
            items = fresh
        }
        session = page.session
        next = page.next
        more = page.more && (!fresh.isEmpty || page.next > previousNext)
    }
}

// MARK: - 界面

struct RankView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var model: RankModel

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: RankModel(api: api))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ChipRow {
                    ForEach(RankBoards.fallback) { item in
                        Chip(label: item.short, selected: model.board == item.id) {
                            Task { await model.switchBoard(item.id) }
                        }
                    }
                }
                list
            }
            .padding(.vertical, 12)
        }
        .background(Palette.background)
        .navigationTitle("榜单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .refreshable { await model.reload() }
        .task {
            // 首页剧架点"更多"带过来的榜单要优先于默认榜
            if let pending = app.pendingRankBoard {
                app.pendingRankBoard = nil
                await model.switchBoard(pending)
            } else {
                await model.loadIfNeeded()
            }
        }
        .onChange(of: app.pendingRankBoard) { pending in
            guard let pending else { return }
            app.pendingRankBoard = nil
            Task { await model.switchBoard(pending) }
        }
        .accessibilityIdentifier("screen.rank")
    }

    @ViewBuilder
    private var list: some View {
        if model.items.isEmpty {
            if let message = model.errorMessage {
                ErrorRetryView(message: message) {
                    Task { await model.reload() }
                }
            } else if model.loading {
                LoadingView(text: "正在加载…")
            } else {
                EmptyHint(text: "这个榜单暂时没有内容", systemImage: "chart.bar")
            }
        } else {
            ForEach(model.items) { series in
                NavigationLink(value: series) {
                    RankRow(series: series)
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("card.\(series.id)")
                .onAppear {
                    // 滑到最后一条时自动接下一页
                    if series.id == model.items.last?.id {
                        Task { await model.loadMore() }
                    }
                }
            }
            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.loadingMore {
            LoadingView()
        } else if model.more {
            Button {
                Task { await model.loadMore() }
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

/// 榜单行：名次角标 + 海报 + 标题信息
struct RankRow: View {
    let series: Series

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack(alignment: .topLeading) {
                RemoteImage(urlString: series.cover)
                    .frame(width: 86, height: 86 * Metrics.posterRatio)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.posterRadius, style: .continuous))
                if series.rank > 0 {
                    RankBadge(rank: series.rank)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(series.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Palette.text)
                    .lineLimit(2)
                if !tags.isEmpty {
                    Text(tags)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textTertiary)
                        .lineLimit(1)
                }
                if !footnote.isEmpty {
                    Text(footnote)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .neuRaised(shape: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .padding(.horizontal, Metrics.pagePadding)
    }

    private var tags: String {
        series.tags.prefix(3).joined(separator: " · ")
    }

    private var footnote: String {
        var parts: [String] = []
        if series.episodes > 0 { parts.append("全\(series.episodes)集") }
        let plays = Format.plays(series.plays)
        if !plays.isEmpty { parts.append("\(plays)播放") }
        return parts.joined(separator: " · ")
    }
}
