import SwiftUI

// MARK: - 数据

@MainActor
final class CategoryModel: ObservableObject {
    @Published private(set) var options = CategoryOptions()
    /// 顶层维度：all / comic_series_rank / human / ai_playlet
    @Published private(set) var type = "all"
    /// 板块 id；空字符串让核心落到该维度第一个板块
    @Published private(set) var board = ""
    /// 筛选组名 → 选中项 id；空字典 = 不筛
    @Published private(set) var selected: [String: String] = [:]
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

    var boards: [CatBoard] { options.boards }

    var currentBoard: CatBoard? {
        options.boards.first { $0.id == board }
    }

    // MARK: 加载

    func loadIfNeeded() async {
        guard !startedOnce else { return }
        startedOnce = true
        await reload()
    }

    /// 首屏 / 下拉刷新 / 换维度：筛选项和列表都重来
    func reload() async {
        generation += 1
        let gen = generation
        loading = true
        errorMessage = nil
        defer { if gen == generation { loading = false } }

        // 首屏先用缓存画一版，再去拿新的，避免白屏
        if items.isEmpty, let cached: CategoryOptions = api.cached("category.options", ["type": type]),
           !cached.types.isEmpty {
            adoptOptions(cached)
        }

        do {
            let opts = try await api.categoryOptions(type: type)
            guard gen == generation else { return }
            adoptOptions(opts)
        } catch {
            guard gen == generation else { return }
            // 筛选项拿不到：还没有可用的维度就只能报错
            if options.types.isEmpty {
                errorMessage = error.localizedDescription
                return
            }
        }
        await loadFirstPage()
    }

    func switchType(_ id: String) async {
        guard id != type else { return }
        type = id
        board = ""
        selected = [:]
        items = []
        more = false
        errorMessage = nil
        await reload()
    }

    func switchBoard(_ id: String) async {
        board = id
        selected = [:]
        await loadFirstPage()
    }

    /// 再点一次已选中的筛选项 = 取消这个维度的筛选
    func toggleOption(group: String, id: String) async {
        if selected[group] == id {
            selected[group] = nil
        } else {
            selected[group] = id
        }
        await loadFirstPage()
    }

    func loadMore() async {
        guard more, !loadingMore, !loading else { return }
        generation += 1
        let gen = generation
        loadingMore = true
        defer { if gen == generation { loadingMore = false } }

        do {
            let page = try await api.categoryList(type: type, board: board, selected: selected,
                                                  offset: next, session: session)
            guard gen == generation else { return }
            apply(page, append: true)
        } catch {
            // 翻页失败不打断已有内容，滚到底时会再试
        }
    }

    // MARK: 内部

    /// 板块列表跟着维度走；当前板块不在新维度里就落回第一个板块并清掉筛选
    private func adoptOptions(_ opts: CategoryOptions) {
        options = opts
        if !opts.boards.contains(where: { $0.id == board }) {
            selected = [:]
            board = opts.boards.first?.id ?? ""
        }
    }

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

        if let cached: Page = api.cached("category.list", listParams(offset: 0, session: "")),
           !cached.items.isEmpty {
            apply(cached, append: false)
        }
        do {
            let page = try await api.categoryList(type: type, board: board, selected: selected,
                                                  offset: 0, session: "")
            guard gen == generation else { return }
            apply(page, append: false)
        } catch {
            guard gen == generation else { return }
            if items.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// 和 CoreAPI.categoryList 内部构造的参数保持完全一致，缓存键才能对上
    private func listParams(offset: Int, session: String) -> [String: Any] {
        ["type": type, "board": board, "selected": selected, "offset": offset, "session": session]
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

struct CategoryView: View {
    @StateObject private var model: CategoryModel

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: CategoryModel(api: api))
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    filterHeader
                    grid(columns: Metrics.posterColumns(for: proxy.size.width))
                }
                .padding(.vertical, 12)
            }
            .refreshable { await model.reload() }
        }
        .background(Palette.background)
        .navigationTitle("分类")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await model.loadIfNeeded() }
        .accessibilityIdentifier("screen.category")
    }

    /// 维度一行、板块一行、再跟当前板块的各组筛选
    @ViewBuilder
    private var filterHeader: some View {
        if !model.options.types.isEmpty {
            ChipRow {
                ForEach(model.options.types) { option in
                    Chip(label: option.label, selected: model.type == option.id) {
                        Task { await model.switchType(option.id) }
                    }
                }
            }
        }
        if !model.boards.isEmpty {
            ChipRow {
                ForEach(model.boards) { item in
                    Chip(label: item.label, selected: model.board == item.id) {
                        Task { await model.switchBoard(item.id) }
                    }
                }
            }
        }
        ForEach(model.currentBoard?.groups ?? []) { group in
            groupRow(group)
        }
    }

    private func groupRow(_ group: CatGroup) -> some View {
        ChipRow {
            Text(group.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Palette.textTertiary)
            ForEach(group.items) { option in
                Chip(label: option.label, selected: model.selected[group.name] == option.id) {
                    Task { await model.toggleOption(group: group.name, id: option.id) }
                }
            }
        }
    }

    @ViewBuilder
    private func grid(columns: Int) -> some View {
        if model.items.isEmpty {
            if let message = model.errorMessage {
                ErrorRetryView(message: message) {
                    Task { await model.reload() }
                }
            } else if model.loading {
                LoadingView(text: "正在加载…")
            } else {
                EmptyHint(text: "没有符合条件的剧集", systemImage: "film")
            }
        } else {
            posterGrid(columns: columns) {
                ForEach(model.items) { series in
                    NavigationLink(value: series) {
                        SeriesCard(series: series)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("card.\(series.id)")
                    .onAppear {
                        // 滑到最后一张时自动接下一页
                        if series.id == model.items.last?.id {
                            Task { await model.loadMore() }
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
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
