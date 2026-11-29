import SwiftUI

private enum LibrarySection: String, CaseIterable {
    case history, favorites, reservations
}

private enum HistoryFilter: String, CaseIterable {
    case all, unfinished, finished

    var label: String {
        switch self {
        case .all: return "全部"
        case .unfinished: return "未看完"
        case .finished: return "已看完"
        }
    }

    func matches(_ entry: HistoryEntry) -> Bool {
        let done = entry.episodeCount > 0 && entry.episodeIndex >= entry.episodeCount
        switch self {
        case .all: return true
        case .unfinished: return !done
        case .finished: return done
        }
    }
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var cloudFavorites: [HistoryEntry] = []
    @Published private(set) var favoritesLoading = false
    @Published private(set) var reservations: [Reservation] = []
    @Published private(set) var reservationsLoading = false
    @Published private(set) var errorMessage: String?

    private let api: CoreAPI

    init(api: CoreAPI) {
        self.api = api
    }

    func loadIfNeeded(loggedIn: Bool) async {
        guard loggedIn, cloudFavorites.isEmpty else { return }
        await reload()
    }

    func reload() async {
        favoritesLoading = true
        reservationsLoading = true
        errorMessage = nil
        do {
            let favorites = try await api.favorites()
            let reserved = try await api.reservations(online: false)
            cloudFavorites = favorites.items
            reservations = reserved.items
        } catch {
            errorMessage = error.localizedDescription
        }
        favoritesLoading = false
        reservationsLoading = false
    }

    func loadReservations(online: Bool) async {
        reservationsLoading = true
        if let result = try? await api.reservations(online: online) {
            reservations = result.items
        }
        reservationsLoading = false
    }
}

struct LibraryView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var model: LibraryModel
    @State private var section: LibrarySection = .history
    @State private var historyFilter: HistoryFilter = .all
    @State private var editing = false
    @State private var selection: Set<String> = []
    @State private var loginPresented = false
    @State private var logoutConfirm = false
    @State private var showOnlineReservations = false

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: LibraryModel(api: api))
    }

    private var filteredHistory: [HistoryEntry] {
        app.history.filter { historyFilter.matches($0) }
    }

    private var favoriteSeries: [Series] {
        app.isLoggedIn ? model.cloudFavorites.map(\.asSeries) : app.localFavorites
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                profileCard
                sectionPicker
                content
            }
            .padding(.vertical, 12)
            .padding(.bottom, 24)
        }
        .refreshable {
            await app.refreshAccount()
            if app.isLoggedIn { await model.reload() }
        }
        .background(Palette.background)
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                NavigationLink(value: AppRoute.settings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .semibold))
                }
                .accessibilityIdentifier("button.settings")
            }
        }
        .sheet(isPresented: $loginPresented) {
            LoginView(api: app.api)
        }
        .confirmationDialog("退出当前账号？", isPresented: $logoutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task {
                    try? await app.api.logout()
                    await app.refreshAccount()
                }
            }
        }
        .task { await model.loadIfNeeded(loggedIn: app.isLoggedIn) }
        .onChange(of: app.isLoggedIn) { loggedIn in
            Task { await model.loadIfNeeded(loggedIn: loggedIn) }
        }
        .accessibilityIdentifier("screen.library")
    }

    // MARK: 账号卡片

    private var profileCard: some View {
        Button {
            if app.isLoggedIn {
                logoutConfirm = true
            } else {
                loginPresented = true
            }
        } label: {
            HStack(spacing: 14) {
                Group {
                    if let avatar = app.me.profile?.avatar, !avatar.isEmpty {
                        RemoteImage(urlString: avatar)
                    } else {
                        Palette.raised
                        Image(systemName: "person.fill")
                            .font(.system(size: 24))
                            .foregroundColor(Palette.textSecondary)
                    }
                }
                .frame(width: 58, height: 58)
                .clipShape(Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(app.me.profile?.name.isEmpty == false ? app.me.profile?.name ?? "已登录" : (app.isLoggedIn ? "已登录" : "未登录"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(Palette.text)
                    Text(app.isLoggedIn ? "收藏、历史与预约会云端同步" : "登录后可同步云端收藏、历史与预约")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: app.isLoggedIn ? "chevron.right" : "arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
            }
            .padding(14)
            .neuRaised(shape: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, Metrics.pagePadding)
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("button.account")
    }

    private var sectionPicker: some View {
        HStack(spacing: 8) {
            ForEach(LibrarySection.allCases, id: \.self) { item in
                Chip(label: title(for: item), selected: section == item) {
                    section = item
                    editing = false
                    selection.removeAll()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metrics.pagePadding)
    }

    private func title(for item: LibrarySection) -> String {
        switch item {
        case .history: return "历史"
        case .favorites: return "收藏"
        case .reservations: return "预约"
        }
    }

    // MARK: 分区内容

    @ViewBuilder
    private var content: some View {
        switch section {
        case .history: historySection
        case .favorites: favoritesSection
        case .reservations: reservationsSection
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if app.history.isEmpty {
                EmptyHint(text: "还没有观看记录，去首页找部剧看看吧", systemImage: "clock")
            } else {
                HStack(spacing: 10) {
                    ForEach(HistoryFilter.allCases, id: \.self) { filter in
                        Chip(label: filter.label, selected: historyFilter == filter) {
                            historyFilter = filter
                        }
                    }
                    Spacer(minLength: 0)
                    Button(editing ? "完成" : "编辑") {
                        editing.toggle()
                        selection.removeAll()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.text)
                    .buttonStyle(.plain)
                    .padding(.trailing, Metrics.pagePadding)
                    .accessibilityIdentifier("button.editHistory")
                }
                ForEach(filteredHistory) { entry in
                    HistoryRow(entry: entry,
                               selected: selection.contains(entry.seriesId),
                               editing: editing) {
                        if editing {
                            if selection.contains(entry.seriesId) {
                                selection.remove(entry.seriesId)
                            } else {
                                selection.insert(entry.seriesId)
                            }
                        } else {
                            app.resume(entry)
                        }
                    }
                    .accessibilityIdentifier("history.\(entry.seriesId)")
                }
                if editing {
                    deleteBar
                }
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
    }

    private var deleteBar: some View {
        HStack {
            Text(selection.isEmpty ? "勾选要删除的记录" : "已选 \(selection.count) 项")
                .font(.system(size: 13))
                .foregroundColor(Palette.textSecondary)
            Spacer()
            Button("删除所选") {
                Task { await deleteSelected() }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(selection.isEmpty ? Palette.textTertiary : Palette.danger)
            .disabled(selection.isEmpty)
            .buttonStyle(.plain)
            .accessibilityIdentifier("button.deleteHistory")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .neuInset(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.top, 4)
    }

    private func deleteSelected() async {
        let ids = selection
        for id in ids {
            try? await app.api.deleteHistory(seriesId: id)
        }
        selection.removeAll()
        editing = false
        await app.refreshAccount()
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let items = favoriteSeries
            if items.isEmpty {
                EmptyHint(text: app.isLoggedIn ? "还没有收藏" : "还没有收藏。未登录时收藏只保存在本机，登录后会同步到云端",
                          systemImage: "star")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: Metrics.cardSpacing)], spacing: 18) {
                    ForEach(items) { series in
                        NavigationLink(value: series) {
                            SeriesCard(series: series)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("card.\(series.id)")
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
    }

    private var reservationsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !app.isLoggedIn {
                EmptyHint(text: "登录后可以预约想看的剧，上线时提醒你", systemImage: "bell")
                PillButton(title: "去登录", systemImage: "arrow.right.circle") { loginPresented = true }
                    .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 8) {
                    Chip(label: "待上线", selected: !showOnlineReservations) {
                        showOnlineReservations = false
                        Task { await model.loadReservations(online: false) }
                    }
                    Chip(label: "已上线", selected: showOnlineReservations) {
                        showOnlineReservations = true
                        Task { await model.loadReservations(online: true) }
                    }
                }
                if model.reservations.isEmpty {
                    EmptyHint(text: model.reservationsLoading ? "正在加载…" : "这里还没有预约的剧", systemImage: "bell")
                } else {
                    ForEach(model.reservations) { item in
                        NavigationLink(value: Series(id: item.seriesId, title: item.title, cover: item.cover, episodes: item.episodeCount)) {
                            HStack(spacing: 12) {
                                RemoteImage(urlString: item.cover)
                                    .frame(width: 54, height: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(Palette.text)
                                        .lineLimit(1)
                                    Text(item.publishText.isEmpty ? (item.desc.isEmpty ? "全\(item.episodeCount)集" : item.desc) : item.publishText)
                                        .font(.system(size: 12))
                                        .foregroundColor(Palette.textTertiary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .neuRaised(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    let selected: Bool
    let editing: Bool
    let action: () -> Void

    private let posterWidth: CGFloat = 64

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RemoteImage(urlString: entry.cover)
                    .frame(width: posterWidth, height: posterWidth * Metrics.posterRatio)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .bottom) {
                        ProgressLine(ratio: entry.watchedRatio ?? 0.04)
                    }
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(Palette.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("\(Format.episode(entry.episodeIndex)) · \(Format.clock(Double(entry.positionMs) / 1000))\(entry.episodeCount > 0 ? " · 全\(entry.episodeCount)集" : "")")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if editing {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(selected ? Palette.cream : Palette.textTertiary)
                }
            }
            .padding(10)
            .neuRaised(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}
