import SwiftUI

@MainActor
final class CategoryModel: ObservableObject {
    @Published private(set) var options: CategoryOptions?
    @Published private(set) var typeId = "all"
    @Published private(set) var boardId = RankBoards.fallback[0].id
    /// 分组名 → 选中的选项 id，每组最多选一个
    @Published private(set) var selected: [String: String] = [:]
    @Published private(set) var items: [Series] = []
    @Published private(set) var loading = false
    @Published private(set) var more = false
    @Published private(set) var errorMessage: String?

    private let api: CoreAPI
    private var next = 0
    private var session = ""
    private var generation = 0

    init(api: CoreAPI) {
        self.api = api
    }

    var types: [CatOption] { options?.types ?? [] }

    var boards: [CatBoard] {
        if let list = options?.boards, !list.isEmpty { return list }
        return RankBoards.fallback.map { CatBoard(id: $0.id, label: $0.label, groups: []) }
    }

    var groups: [CatGroup] {
        boards.first { $0.id == boardId }?.groups ?? []
    }

    var hasFilters: Bool { !groups.isEmpty }

    func loadIfNeeded() async {
        if options == nil {
            await reload(useCache: true)
        }
    }

    func reload(useCache: Bool = false) async {
        let api = self.api
        let type = typeId
        if useCache, options == nil,
           let cached = api.cached("category.options", ["type": type], as: CategoryOptions.self) {
            options = cached
        }
        let board = boardId
        let filters = selected
        generation += 1
        let gen = generation
        loading = true
        errorMessage = nil

        let optionsTask = Task { try await api.categoryOptions(type: type) }
        let listTask = Task { try await api.categoryList(type: type, board: board, selected: filters, offset: 0, session: "") }
        if let fresh = try? await optionsTask.value, gen == generation {
            options = fresh
        }
        do {
            let page = try await listTask.value
            guard gen == generation else { return }
            apply(page, append: false)
        } catch {
            guard gen == generation else { return }
            errorMessage = error.localizedDescription
        }
        if gen == generation {
            loading = false
        }
    }

    func selectType(_ id: String) async {
        guard id != typeId else { return }
        typeId = id
        boardId = boards.first?.id ?? RankBoards.fallback[0].id
        selected = [:]
        items = []
        await reload()
    }

    func selectBoard(_ id: String) async {
        guard id != boardId else { return }
        boardId = id
        selected = [:]
        items = []
        await reload()
    }

    func toggle(_ option: CatOption, in group: String) async {
        if selected[group] == option.id {
            selected.removeValue(forKey: group)
        } else {
            selected[group] = option.id
        }
        items = []
        await reload()
    }

    func clearFilters() async {
        guard !selected.isEmpty else { return }
        selected = [:]
        items = []
        await reload()
    }

    func loadMore() async {
        guard !loading, more else { return }
        let api = self.api
        generation += 1
        let gen = generation
        let offset = next
        let known = Set(items.map(\.id))
        loading = true
        do {
            let page = try await api.categoryList(type: typeId, board: boardId, selected: selected,
                                                  offset: offset, session: session)
            guard gen == generation else { return }
            apply(page, append: true, known: known, previousNext: offset)
        } catch {
            // 翻页失败不打扰，下次滚到底再试
        }
        if gen == generation {
            loading = false
        }
    }

    private func apply(_ page: Page, append: Bool, known: Set<String> = [], previousNext: Int = 0) {
        let fresh = page.items.filter { !$0.id.isEmpty && !known.contains($0.id) }
        items = append ? items + fresh : fresh
        next = page.next
        session = page.session
        more = page.more && page.next > previousNext
    }
}

@MainActor
struct CategoryView: View {
    @StateObject private var model: CategoryModel

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: CategoryModel(api: api))
    }

    var body: some View {
        VStack(spacing: 0) {
            ChipRow {
                ForEach(model.types) { type in
                    Chip(label: type.label, selected: model.typeId == type.id) {
                        Task { await model.selectType(type.id) }
                    }
                }
            }
            ChipRow {
                ForEach(model.boards) { board in
                    Chip(label: RankBoards.board(board.id).short, selected: model.boardId == board.id) {
                        Task { await model.selectBoard(board.id) }
                    }
                }
            }
            .padding(.top, -8)
            if model.hasFilters {
                filterRows
            }
            results
        }
        .background(Palette.background)
        .navigationTitle("分类")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await model.loadIfNeeded() }
        .accessibilityIdentifier("screen.category")
    }

    private var filterRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.groups) { group in
                HStack(spacing: 10) {
                    Text(group.name)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textTertiary)
                        .frame(width: 56, alignment: .leading)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(group.items) { option in
                                Chip(label: option.label, selected: model.selected[group.name] == option.id) {
                                    Task { await model.toggle(option, in: group.name) }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(.leading, Metrics.pagePadding)
        .padding(.top, 8)
    }

    /// 选了筛选条件时给个提示和一键清除
    private var filterSummary: some View {
        HStack {
            Text("已选 \(model.selected.count) 项筛选")
                .font(.system(size: 12))
                .foregroundColor(Palette.textTertiary)
            Spacer()
            Button("清除筛选") {
                Task { await model.clearFilters() }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Palette.text)
            .buttonStyle(.plain)
            .accessibilityIdentifier("button.clearFilters")
        }
        .padding(.horizontal, Metrics.pagePadding + 2)
    }

    private var results: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    if model.items.isEmpty {
                        if model.loading {
                            LoadingView(text: "正在筛选…")
                        } else if let message = model.errorMessage {
                            ErrorRetryView(message: message) {
                                Task { await model.reload() }
                            }
                        } else {
                            EmptyHint(text: "没有符合筛选的剧集", systemImage: "square.grid.2x2")
                        }
                    } else {
                        if !model.selected.isEmpty {
                            filterSummary
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.cardSpacing),
                                                 count: Metrics.posterColumns(for: proxy.size.width)),
                                  spacing: 18) {
                            ForEach(model.items) { series in
                                NavigationLink(value: series) {
                                    SeriesCard(series: series, subtitle: series.tags.prefix(3).joined(separator: " · "))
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
}
