import Foundation

// MARK: - 宽松解码
// 核心返回的字段可能缺失、为 null，偶尔数字和字符串互换，这里统一兜底，不让一条脏数据拖垮整页。

extension KeyedDecodingContainer {
    func lenientString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let n = try? decodeIfPresent(Int64.self, forKey: key) { return String(n) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) {
            return d == d.rounded() ? String(Int64(d)) : String(d)
        }
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return String(b) }
        return nil
    }

    func lenientInt(_ key: Key) -> Int? {
        if let n = try? decodeIfPresent(Int.self, forKey: key) { return n }
        if let n = try? decodeIfPresent(Int64.self, forKey: key) { return Int(exactly: n) }
        if let d = try? decodeIfPresent(Double.self, forKey: key), d.isFinite, abs(d) < 9e15 {
            return Int(d)
        }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            return Int(s.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    func lenientDouble(_ key: Key) -> Double? {
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return d }
        if let n = try? decodeIfPresent(Int64.self, forKey: key) { return Double(n) }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Double(s) }
        return nil
    }

    func lenientBool(_ key: Key) -> Bool? {
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        if let n = try? decodeIfPresent(Int.self, forKey: key) { return n != 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s == "1" || s.lowercased() == "true" }
        return nil
    }

    func lenientArray<T: Decodable>(_ key: Key, as type: T.Type) -> [T] {
        (try? decodeIfPresent([T].self, forKey: key)) ?? []
    }
}

// MARK: - 内容

/// 剧集条目（列表 / 榜单 / 搜索结果里的一条）
struct Series: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let cover: String
    /// 总集数
    let episodes: Int
    let plays: Int
    let intro: String
    /// 逗号分隔的标签，如 "爱情,都市爱情,总裁"
    let category: String
    let firstVid: String
    /// 榜单里的名次，从 1 开始；非榜单为 0
    let rank: Int

    init(id: String, title: String, cover: String = "", episodes: Int = 0, plays: Int = 0,
         intro: String = "", category: String = "", firstVid: String = "", rank: Int = 0) {
        self.id = id
        self.title = title
        self.cover = cover
        self.episodes = episodes
        self.plays = plays
        self.intro = intro
        self.category = category
        self.firstVid = firstVid
        self.rank = rank
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        title = c.lenientString(.title) ?? ""
        cover = c.lenientString(.cover) ?? ""
        episodes = c.lenientInt(.episodes) ?? 0
        plays = c.lenientInt(.plays) ?? 0
        intro = c.lenientString(.intro) ?? ""
        category = c.lenientString(.category) ?? ""
        firstVid = c.lenientString(.firstVid) ?? ""
        rank = c.lenientInt(.rank) ?? 0
    }

    /// 标签数组（去掉空白项）
    var tags: [String] {
        category.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

struct Episode: Codable, Identifiable, Hashable {
    /// 从 1 开始的集序号
    let index: Int
    /// 这一集的剧情简介
    let title: String
    let vid: String
    /// 时长，秒
    let duration: Int
    let cover: String

    var id: String { vid.isEmpty ? "ep-\(index)" : vid }

    init(index: Int, title: String = "", vid: String, duration: Int = 0, cover: String = "") {
        self.index = index
        self.title = title
        self.vid = vid
        self.duration = duration
        self.cover = cover
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = c.lenientInt(.index) ?? 0
        title = c.lenientString(.title) ?? ""
        vid = c.lenientString(.vid) ?? ""
        duration = c.lenientInt(.duration) ?? 0
        cover = c.lenientString(.cover) ?? ""
    }
}

struct Detail: Codable, Hashable {
    let id: String
    let title: String
    let cover: String
    let intro: String
    let count: Int
    let rating: String
    let heat: String
    let tag: String
    let plays: Int
    let actors: [String]
    let episodes: [Episode]
    let multiSeason: Bool
    let seasonIndex: Int
    let relatedAlbumId: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        title = c.lenientString(.title) ?? ""
        cover = c.lenientString(.cover) ?? ""
        intro = c.lenientString(.intro) ?? ""
        count = c.lenientInt(.count) ?? 0
        rating = c.lenientString(.rating) ?? ""
        heat = c.lenientString(.heat) ?? ""
        tag = c.lenientString(.tag) ?? ""
        plays = c.lenientInt(.plays) ?? 0
        actors = c.lenientArray(.actors, as: String.self)
        episodes = c.lenientArray(.episodes, as: Episode.self)
        multiSeason = c.lenientBool(.multiSeason) ?? false
        seasonIndex = c.lenientInt(.seasonIndex) ?? 0
        relatedAlbumId = c.lenientString(.relatedAlbumId) ?? ""
    }

    /// 全默认值构造器：解码失败时的兜底占位用
    init(id: String = "", title: String = "", cover: String = "", intro: String = "",
         count: Int = 0, rating: String = "", heat: String = "", tag: String = "",
         plays: Int = 0, actors: [String] = [], episodes: [Episode] = [],
         multiSeason: Bool = false, seasonIndex: Int = 0, relatedAlbumId: String = "") {
        self.id = id
        self.title = title
        self.cover = cover
        self.intro = intro
        self.count = count
        self.rating = rating
        self.heat = heat
        self.tag = tag
        self.plays = plays
        self.actors = actors
        self.episodes = episodes
        self.multiSeason = multiSeason
        self.seasonIndex = seasonIndex
        self.relatedAlbumId = relatedAlbumId
    }
}

/// 通用分页：榜单 / 分类 / 推荐流都用它
struct Page: Codable, Hashable {
    let items: [Series]
    let next: Int
    let more: Bool
    let session: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lenientArray(.items, as: Series.self)
        next = c.lenientInt(.next) ?? 0
        more = c.lenientBool(.more) ?? false
        session = c.lenientString(.session) ?? ""
    }

    init(items: [Series], next: Int = 0, more: Bool = false, session: String = "") {
        self.items = items
        self.next = next
        self.more = more
        self.session = session
    }
}

struct FeedChannel: Codable, Hashable, Identifiable {
    let id: String
    let label: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        label = c.lenientString(.label) ?? ""
    }

    init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

struct HomeData: Codable {
    let continueWatching: [HistoryEntry]
    let forYou: Page
    let cell: String
    let session: String
    let channels: [FeedChannel]

    enum CodingKeys: String, CodingKey {
        case continueWatching = "continue"
        case forYou, cell, session, channels
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        continueWatching = c.lenientArray(.continueWatching, as: HistoryEntry.self)
        forYou = (try? c.decodeIfPresent(Page.self, forKey: .forYou)) ?? Page(items: [])
        cell = c.lenientString(.cell) ?? ""
        session = c.lenientString(.session) ?? ""
        channels = c.lenientArray(.channels, as: FeedChannel.self)
    }

    init(continueWatching: [HistoryEntry] = [], forYou: Page = Page(items: []), cell: String = "",
         session: String = "", channels: [FeedChannel] = []) {
        self.continueWatching = continueWatching
        self.forYou = forYou
        self.cell = cell
        self.session = session
        self.channels = channels
    }
}

/// foryou 动作的返回：page 之外还带着下一页要用的游标
struct ForYouPage: Codable {
    let page: Page
    let cell: String
    let session: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        page = (try? c.decodeIfPresent(Page.self, forKey: .page)) ?? Page(items: [])
        cell = c.lenientString(.cell) ?? ""
        session = c.lenientString(.session) ?? ""
    }
}

struct DetailResponse: Codable {
    let detail: Detail
    let favorite: Bool
    let progress: HistoryEntry?
    let reserved: Bool
    let reservation: Reservation?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        detail = (try? c.decodeIfPresent(Detail.self, forKey: .detail))
            ?? Detail(id: "", title: "", cover: "", intro: "")
        favorite = c.lenientBool(.favorite) ?? false
        progress = try? c.decodeIfPresent(HistoryEntry.self, forKey: .progress)
        reserved = c.lenientBool(.reserved) ?? false
        reservation = try? c.decodeIfPresent(Reservation.self, forKey: .reservation)
    }

    init(detail: Detail, favorite: Bool = false, progress: HistoryEntry? = nil) {
        self.detail = detail
        self.favorite = favorite
        self.progress = progress
        self.reserved = false
        self.reservation = nil
    }
}

extension Detail {
    /// 没有网络数据时用的空详情（解码兜底 / 预览用）
    init(id: String, title: String, cover: String, intro: String, count: Int = 0, rating: String = "",
         heat: String = "", tag: String = "", plays: Int = 0, actors: [String] = [], episodes: [Episode] = [],
         multiSeason: Bool = false, seasonIndex: Int = 0, relatedAlbumId: String = "") {
        self.id = id
        self.title = title
        self.cover = cover
        self.intro = intro
        self.count = count
        self.rating = rating
        self.heat = heat
        self.tag = tag
        self.plays = plays
        self.actors = actors
        self.episodes = episodes
        self.multiSeason = multiSeason
        self.seasonIndex = seasonIndex
        self.relatedAlbumId = relatedAlbumId
    }
}

struct Season: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let cover: String
    let number: Int
    let episodes: Int
    let current: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        title = c.lenientString(.title) ?? ""
        cover = c.lenientString(.cover) ?? ""
        number = c.lenientInt(.number) ?? 0
        episodes = c.lenientInt(.episodes) ?? 0
        current = c.lenientBool(.current) ?? false
    }
}

// MARK: - 分类

struct CatOption: Codable, Hashable, Identifiable {
    let id: String
    let label: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        label = c.lenientString(.label) ?? ""
    }
}

struct CatGroup: Codable, Hashable, Identifiable {
    let name: String
    let items: [CatOption]

    var id: String { name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenientString(.name) ?? ""
        items = c.lenientArray(.items, as: CatOption.self)
    }
}

struct CatBoard: Codable, Hashable, Identifiable {
    let id: String
    let label: String
    let groups: [CatGroup]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        label = c.lenientString(.label) ?? ""
        groups = c.lenientArray(.groups, as: CatGroup.self)
    }
}

struct CategoryOptions: Codable {
    let types: [CatOption]
    let boards: [CatBoard]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        types = c.lenientArray(.types, as: CatOption.self)
        boards = c.lenientArray(.boards, as: CatBoard.self)
    }

    init(types: [CatOption] = [], boards: [CatBoard] = []) {
        self.types = types
        self.boards = boards
    }
}

// MARK: - 搜索

struct SearchResult: Codable {
    let items: [Series]
    let total: Int
    let more: Bool
    let page: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lenientArray(.items, as: Series.self)
        total = c.lenientInt(.total) ?? 0
        more = c.lenientBool(.more) ?? false
        page = c.lenientInt(.page) ?? 1
    }
}

struct StringList: Codable {
    let items: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lenientArray(.items, as: String.self)
    }

    init(items: [String] = []) {
        self.items = items
    }
}

// MARK: - 播放

struct Gear: Codable, Hashable, Identifiable {
    let definition: String
    let codec: String
    let width: Int
    let height: Int
    let size: Int

    var id: String { definition }

    /// 画质档位的短边像素，用来排序；拿不到就当 0
    var shortSide: Int {
        if width == 0 { return height }
        if height == 0 { return width }
        return min(width, height)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        definition = c.lenientString(.definition) ?? ""
        codec = c.lenientString(.codec) ?? ""
        width = c.lenientInt(.width) ?? 0
        height = c.lenientInt(.height) ?? 0
        size = c.lenientInt(.size) ?? 0
    }
}

struct PlayInfo: Codable {
    let gears: [Gear]
    let definition: String
    let width: Int
    let height: Int
    let mediaUrl: String
    let localFile: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gears = c.lenientArray(.gears, as: Gear.self)
        definition = c.lenientString(.definition) ?? ""
        width = c.lenientInt(.width) ?? 0
        height = c.lenientInt(.height) ?? 0
        mediaUrl = c.lenientString(.mediaUrl) ?? ""
        localFile = c.lenientString(.localFile)
    }

    init(gears: [Gear] = [], definition: String = "", width: Int = 0, height: Int = 0, mediaUrl: String) {
        self.gears = gears
        self.definition = definition
        self.width = width
        self.height = height
        self.mediaUrl = mediaUrl
        self.localFile = nil
    }
}

// MARK: - 弹幕

struct DanmakuItem: Codable, Hashable, Identifiable {
    let id: String
    let text: String
    let offsetMs: Int
    let likes: Int
    let plusOnes: Int
    let liked: Bool
    let isMine: Bool
    let color: String
    let mode: String
    let createdAt: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        text = c.lenientString(.text) ?? ""
        offsetMs = c.lenientInt(.offsetMs) ?? 0
        likes = c.lenientInt(.likes) ?? 0
        plusOnes = c.lenientInt(.plusOnes) ?? 0
        liked = c.lenientBool(.liked) ?? false
        isMine = c.lenientBool(.isMine) ?? false
        color = c.lenientString(.color) ?? "#FFFFFF"
        mode = c.lenientString(.mode) ?? "scroll"
        createdAt = c.lenientInt(.createdAt) ?? 0
    }

    init(id: String, text: String, offsetMs: Int) {
        self.id = id
        self.text = text
        self.offsetMs = offsetMs
        likes = 0
        plusOnes = 0
        liked = false
        isMine = false
        color = "#FFFFFF"
        mode = "scroll"
        createdAt = 0
    }
}

struct DanmakuPage: Codable {
    let items: [DanmakuItem]
    let startMs: Int
    let endMs: Int
    let total: Int
    let hasMore: Bool
    let cursor: String
    let nextMs: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lenientArray(.items, as: DanmakuItem.self)
        startMs = c.lenientInt(.startMs) ?? 0
        endMs = c.lenientInt(.endMs) ?? 0
        total = c.lenientInt(.total) ?? 0
        hasMore = c.lenientBool(.hasMore) ?? false
        cursor = ""
        nextMs = c.lenientInt(.nextMs) ?? 0
    }
}

// MARK: - 账号 / 历史 / 收藏

/// 观看历史条目；详情里的 progress 也是这个结构
struct HistoryEntry: Codable, Hashable, Identifiable {
    let seriesId: String
    let title: String
    let cover: String
    let vid: String
    /// 从 1 开始；0 表示未知
    let episodeIndex: Int
    let episodeCount: Int
    let positionMs: Int
    /// 毫秒时间戳
    let time: Double

    var id: String { seriesId }

    /// 本地进度行用的是 index / pos，和云端的 episodeIndex / positionMs 不同名
    private enum AltKeys: String, CodingKey { case index, pos }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let alt = try decoder.container(keyedBy: AltKeys.self)
        seriesId = c.lenientString(.seriesId) ?? ""
        title = c.lenientString(.title) ?? ""
        cover = c.lenientString(.cover) ?? ""
        vid = c.lenientString(.vid) ?? ""
        episodeIndex = c.lenientInt(.episodeIndex) ?? alt.lenientInt(.index) ?? 0
        episodeCount = c.lenientInt(.episodeCount) ?? 0
        positionMs = c.lenientInt(.positionMs) ?? alt.lenientInt(.pos) ?? 0
        time = c.lenientDouble(.time) ?? 0
    }

    init(seriesId: String, title: String, cover: String = "", vid: String = "", episodeIndex: Int = 0,
         episodeCount: Int = 0, positionMs: Int = 0, time: Double = 0) {
        self.seriesId = seriesId
        self.title = title
        self.cover = cover
        self.vid = vid
        self.episodeIndex = episodeIndex
        self.episodeCount = episodeCount
        self.positionMs = positionMs
        self.time = time
    }

    /// 看过的比例 0...1；集数或时长未知时为 nil
    var watchedRatio: Double? {
        guard episodeCount > 0, episodeIndex > 0 else { return nil }
        if episodeIndex >= episodeCount { return 1 }
        return Double(episodeIndex - 1) / Double(episodeCount)
    }
}

struct Reservation: Codable, Hashable, Identifiable {
    let seriesId: String
    let title: String
    let cover: String
    let online: Bool
    let desc: String
    let episodeCount: Int
    let publishText: String
    let time: Double

    var id: String { seriesId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seriesId = c.lenientString(.seriesId) ?? ""
        title = c.lenientString(.title) ?? ""
        cover = c.lenientString(.cover) ?? ""
        online = c.lenientBool(.online) ?? false
        desc = c.lenientString(.desc) ?? ""
        episodeCount = c.lenientInt(.episodeCount) ?? 0
        publishText = c.lenientString(.publishText) ?? ""
        time = c.lenientDouble(.time) ?? 0
    }
}

struct Profile: Codable, Hashable {
    let uid: String
    let name: String
    let avatar: String
    let cover: String
    let signature: String
    let vip: Bool
    let watchMs: Int
    let activeDays: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = c.lenientString(.uid) ?? ""
        name = c.lenientString(.name) ?? ""
        avatar = c.lenientString(.avatar) ?? ""
        cover = c.lenientString(.cover) ?? ""
        signature = c.lenientString(.signature) ?? ""
        vip = c.lenientBool(.vip) ?? false
        watchMs = c.lenientInt(.watchMs) ?? 0
        activeDays = c.lenientInt(.activeDays) ?? 0
    }
}

struct MeInfo: Codable {
    let loggedIn: Bool
    let profile: Profile?
    let daysLeft: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        loggedIn = c.lenientBool(.loggedIn) ?? false
        profile = try? c.decodeIfPresent(Profile.self, forKey: .profile)
        daysLeft = c.lenientInt(.daysLeft)
    }

    static let anonymous = MeInfo(loggedIn: false, profile: nil, daysLeft: nil)

    init(loggedIn: Bool, profile: Profile?, daysLeft: Int?) {
        self.loggedIn = loggedIn
        self.profile = profile
        self.daysLeft = daysLeft
    }
}

// MARK: - 登录

struct QrStart: Codable {
    let token: String
    /// data URL 形式的 PNG
    let qr: String
    let expiresAt: Double
    let open: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = c.lenientString(.token) ?? ""
        qr = c.lenientString(.qr) ?? ""
        expiresAt = c.lenientDouble(.expiresAt) ?? 0
        open = c.lenientString(.open) ?? ""
    }
}

struct QrPoll: Codable {
    /// waiting / scanned / confirmed / expired / canceled
    let state: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = c.lenientString(.state) ?? "expired"
    }
}

struct PhoneSendResult: Codable {
    let sessionId: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = c.lenientString(.sessionId) ?? ""
    }
}

struct PhoneLoginResult: Codable {
    /// ok / mfa / pending
    let status: String
    let number: String?
    let content: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.lenientString(.status) ?? ""
        number = c.lenientString(.number)
        content = c.lenientString(.content)
    }
}

struct OkResult: Codable {
    let ok: Bool
    let localOnly: Bool?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.lenientBool(.ok) ?? true
        localOnly = c.lenientBool(.localOnly)
    }
}

struct ItemsResponse<Item: Codable & Hashable>: Codable, Hashable {
    let items: [Item]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lenientArray(.items, as: Item.self)
    }

    init(items: [Item] = []) {
        self.items = items
    }
}

// MARK: - 核心信息

/// 任意 JSON，诊断页展示原始返回用
enum JSONValue: Codable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else if let o = try? c.decode([String: JSONValue].self) {
            self = .object(o)
        } else {
            self = .null
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

struct CoreInfo: Codable {
    let version: String
    let abiVersion: Int
    let target: String
    let appVersion: String
    let mediaBaseUrl: String
    let dataDir: String
    let capabilities: [String: JSONValue]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.lenientString(.version) ?? "?"
        abiVersion = c.lenientInt(.abiVersion) ?? 0
        target = c.lenientString(.target) ?? ""
        appVersion = c.lenientString(.appVersion) ?? ""
        mediaBaseUrl = c.lenientString(.mediaBaseUrl) ?? ""
        dataDir = c.lenientString(.dataDir) ?? ""
        capabilities = try? c.decodeIfPresent([String: JSONValue].self, forKey: .capabilities)
    }
}
