import SwiftUI

// 片库页（底部"我的"）：观看历史 / 收藏 / 预约。
// 数据来自核心的 history.list / favorites.list / reservations.list（见 CoreAPI 扩展）；
// 点任意剧集用 NavigationLink(value: Series) 推详情（外层 TabRoot 已注册 destination）。

@MainActor
final class LibraryModel: ObservableObject {
    enum Section: Int, CaseIterable {
        case history, favorites, reservations

        var title: String {
            switch self {
            case .history: return "历史"
            case .favorites: return "收藏"
            case .reservations: return "预约"
            }
        }
    }

    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var favorites: [HistoryEntry] = []
    @Published private(set) var reservations: [Reservation] = []
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String?

    private let api: CoreAPI
    private var loaded = false

    init(api: CoreAPI) {
        self.api = api
    }

    func loadIfNeeded() async {
        guard !loaded else { return }
        await reload()
    }

    func reload() async {
        loaded = true
        loading = true
        errorMessage = nil
        let api = self.api

        let historyTask = Task { try await api.history(limit: 100) }
        let favoriteTask = Task { try await api.favorites() }
        // reservations.list 的 online 参数语义核心侧没有写死：true/false 各拉一份按 seriesId 合并，稳妥不漏
        let onlineTask = Task { try await api.reservations(online: true) }
        let offlineTask = Task { try await api.reservations(online: false) }

        var failures = 0

        do { history = (try await historyTask.value).items } catch { failures += 1 }
        do { favorites = (try await favoriteTask.value).items } catch { failures += 1 }

        let online = try? await onlineTask.value
        let offline = try? await offlineTask.value
        if online == nil, offline == nil { failures += 1 }

        var seen = Set<String>()
        var merged: [Reservation] = []
        for item in (online?.items ?? []) + (offline?.items ?? []) where !seen.contains(item.seriesId) {
            seen.insert(item.seriesId)
            merged.append(item)
        }
        // 已上线的排前面，其余按时间倒序
        reservations = merged.sorted { ($0.online != $1.online) ? $0.online : ($0.time > $1.time) }

        // 三路全挂才报错（未登录时收藏为空属正常，不当失败）
        if failures >= 3 {
            errorMessage = "列表拉取失败，请检查网络后重试"
        }
        loading = false
    }

    func removeHistory(_ entry: HistoryEntry) async {
        history.removeAll { $0.seriesId == entry.seriesId }
        _ = try? await api.deleteHistory(seriesId: entry.seriesId)
    }
}

struct LibraryView: View {
    let api: CoreAPI

    @EnvironmentObject var app: AppState
    @StateObject private var model: LibraryModel
    @State private var section: LibraryModel.Section = .history

    init(api: CoreAPI) {
        self.api = api
        _model = StateObject(wrappedValue: LibraryModel(api: api))
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sectionPicker
                    content(width: proxy.size.width)
                }
                .padding(.vertical, 12)
            }
            .refreshable { await model.reload() }
        }
        .background(Palette.background)
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await model.loadIfNeeded() }
        .accessibilityIdentifier("screen.library")
    }

    private var sectionPicker: some View {
        ChipRow {
            ForEach(LibraryModel.Section.allCases, id: \.rawValue) { item in
                Chip(label: item.title, selected: section == item) {
                    section = item
                }
            }
        }
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        if model.loading, model.history.isEmpty, model.favorites.isEmpty, model.reservations.isEmpty {
            LoadingView("正在加载…")
        } else if let message = model.errorMessage {
            ErrorRetryView(message: message) {
                Task { await model.reload() }
            }
        } else {
            switch section {
            case .history:
                historySection
            case .favorites:
                favoritesSection(columns: Metrics.posterColumns(for: width))
            case .reservations:
                reservationsSection
            }
        }
    }

    // MARK: 历史

    private var historySection: some View {
        VStack(spacing: 12) {
            if model.history.isEmpty {
                EmptyHint(text: "还没有观看记录", systemImage: "clock")
            } else {
                ForEach(model.history) { entry in
                    HistoryRow(entry: entry) {
                        Task { await model.removeHistory(entry) }
                    }
                    .padding(.horizontal, Metrics.pagePadding)
                }
            }
        }
    }

    // MARK: 收藏

    /// 已登录走云端收藏；未登录退回本机收藏（FavoriteStore）
    private var favoriteSeries: [Series] {
        app.isLoggedIn ? model.favorites.map(\.asSeries) : app.localFavorites
    }

    private func favoritesSection(columns: Int) -> some View {
        let list = favoriteSeries
        return VStack(alignment: .leading, spacing: 12) {
            if !app.isLoggedIn {
                Text("未登录，展示的是本机收藏")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
                    .padding(.horizontal, Metrics.pagePadding)
            }
            if list.isEmpty {
                EmptyHint(text: "还没有收藏的剧集", systemImage: "heart")
            } else {
                posterGrid(columns: columns) {
                    ForEach(list) { series in
                        NavigationLink(value: series) {
                            SeriesCard(series: series)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("card.\(series.id)")
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
        }
    }

    // MARK: 预约

    private var reservationsSection: some View {
        VStack(spacing: 12) {
            if model.reservations.isEmpty {
                EmptyHint(text: "还没有预约的剧集", systemImage: "bell")
            } else {
                ForEach(model.reservations) { item in
                    ReservationRow(item: item)
                        .padding(.horizontal, Metrics.pagePadding)
                }
            }
        }
    }
}

// MARK: - 行视图

private enum LibraryTime {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    static func text(_ ms: Double) -> String {
        guard ms > 0 else { return "" }
        return formatter.string(from: Date(timeIntervalSince1970: ms / 1000))
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            NavigationLink(value: entry.asSeries) {
                RemoteImage(urlString: entry.cover)
                    .frame(width: 64, height: 64 * Metrics.posterRatio)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.posterRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 5, x: 2, y: 4)
            }
            .buttonStyle(PressStyle())

            NavigationLink(value: entry.asSeries) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.title.isEmpty ? "未知剧集" : entry.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                    Text(progressText)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                    ProgressLine(ratio: entry.watchedRatio ?? 0.02)
                    if !dateText.isEmpty {
                        Text(dateText)
                            .font(.system(size: 11))
                            .foregroundColor(Palette.textTertiary)
                    }
                }
            }
            .buttonStyle(PressStyle())

            Spacer(minLength: 0)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundColor(Palette.textTertiary)
                    .frame(width: 36, height: 36)
                    .neuRaised(shape: Circle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("button.deleteHistory.\(entry.seriesId)")
        }
        .padding(12)
        .neuRaised(shape: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
    }

    private var progressText: String {
        if entry.episodeIndex > 0 {
            return "看到 \(Format.episode(entry.episodeIndex)) · \(Format.clock(Double(entry.positionMs) / 1000))"
        }
        return "看过一点"
    }

    private var dateText: String { LibraryTime.text(entry.time) }
}

private struct ReservationRow: View {
    let item: Reservation

    var body: some View {
        NavigationLink(value: Series(id: item.seriesId, title: item.title, cover: item.cover, episodes: item.episodeCount)) {
            HStack(alignment: .top, spacing: 12) {
                RemoteImage(urlString: item.cover)
                    .frame(width: 64, height: 64 * Metrics.posterRatio)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.posterRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 5, x: 2, y: 4)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(item.title.isEmpty ? "未知剧集" : item.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(Palette.text)
                            .lineLimit(1)
                        onlineTag
                    }
                    if !item.publishText.isEmpty {
                        Text(item.publishText)
                            .font(.system(size: 12))
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                    }
                    if !item.desc.isEmpty {
                        Text(item.desc)
                            .font(.system(size: 12))
                            .foregroundColor(Palette.textTertiary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
            }
            .padding(12)
            .neuRaised(shape: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("reservation.\(item.seriesId)")
    }

    private var onlineTag: some View {
        Text(item.online ? "已上线" : "未上线")
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(item.online ? Palette.ink : Palette.textSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(item.online ? Palette.cream : Palette.raised))
    }
}
