import Foundation
import LvguoCore

// MARK: - 错误

enum CoreError: LocalizedError {
    case notReady
    case callFailed(String)
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .notReady: return "核心尚未就绪"
        case .callFailed(let message): return message
        case .decodeFailed(let message): return "数据解析失败：\(message)"
        }
    }
}

// MARK: - 统一响应编解码

enum CoreCodec {
    struct Envelope<Payload: Decodable>: Decodable {
        let ok: Bool
        let data: Payload?
        let error: String?
    }

    struct AnyEnvelope: Decodable {
        let ok: Bool
        let error: String?
    }

    static func decode<T: Decodable>(_ type: T.Type, from raw: String, action: String) throws -> T {
        guard let data = raw.data(using: .utf8) else {
            throw CoreError.decodeFailed("\(action)：响应不是 UTF-8")
        }
        let decoder = JSONDecoder()
        let envelope: Envelope<T>
        do {
            envelope = try decoder.decode(Envelope<T>.self, from: data)
        } catch {
            throw CoreError.decodeFailed("\(action)：\(error.localizedDescription)")
        }
        return try unwrap(envelope.ok, envelope.data, envelope.error, action: action)
    }

    /// 把 {ok,data,error} 拆开；失败时带出核心给的错误文案
    static func unwrap<T>(_ ok: Bool, _ data: T?, _ error: String?, action: String) throws -> T {
        guard ok else {
            let message = error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw CoreError.callFailed(message.isEmpty ? "\(action) 调用失败" : message)
        }
        guard let data else { throw CoreError.decodeFailed("\(action)：返回缺少 data") }
        return data
    }

    static func error(of raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(AnyEnvelope.self, from: data), !envelope.ok else { return nil }
        let message = envelope.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return message.isEmpty ? "未知错误" : message
    }

    /// 参数字典转成稳定的 JSON 字符串（键排序），核心只认字符串形式的参数
    static func paramsJSON(_ params: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(params),
              let data = try? JSONSerialization.data(withJSONObject: params, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}

// MARK: - 接口协议
// 真机走 Rust 核心（LiveCore），截图自检走内置样本（FixtureCore），界面层只认这个协议。

protocol CoreAPI: AnyObject {
    var isLive: Bool { get }

    /// 原始调用，返回核心给的完整 JSON（含 ok/data/error）
    func raw(_ action: String, _ params: [String: Any]) async throws -> String
    /// 上次成功返回的缓存（仅首页 / 榜单首页 / 分类首页这类首屏数据），没有或过期返回 nil
    func cachedRaw(_ action: String, _ params: [String: Any]) -> String?
}

extension CoreAPI {
    func call<T: Decodable>(_ action: String, _ params: [String: Any] = [:]) async throws -> T {
        try CoreCodec.decode(T.self, from: try await raw(action, params), action: action)
    }

    func cached<T: Decodable>(_ action: String, _ params: [String: Any] = [:], as type: T.Type) -> T? {
        guard let raw = cachedRaw(action, params) else { return nil }
        return try? CoreCodec.decode(type, from: raw, action: action)
    }

    // MARK: 内容

    func coreInfo() async throws -> CoreInfo { try await call("core.info") }

    func home() async throws -> HomeData { try await call("home") }

    func forYou(channel: String, offset: Int, cell: String, session: String) async throws -> ForYouPage {
        try await call("foryou", ["channel": channel, "offset": offset, "cell": cell, "session": session])
    }

    func rank(board: String, offset: Int = 0, session: String = "") async throws -> Page {
        try await call("rank", ["board": board, "offset": offset, "session": session])
    }

    func categoryOptions(type: String) async throws -> CategoryOptions {
        try await call("category.options", ["type": type])
    }

    func categoryList(type: String, board: String, selected: [String: String], offset: Int, session: String) async throws -> Page {
        try await call("category.list", ["type": type, "board": board, "selected": selected, "offset": offset, "session": session])
    }

    func search(_ query: String, page: Int) async throws -> SearchResult {
        try await call("search", ["q": query, "page": page])
    }

    func suggest(_ query: String) async throws -> StringList {
        try await call("suggest", ["q": query])
    }

    func detail(id: String, lite: Bool = false) async throws -> DetailResponse {
        try await call("detail", ["id": id, "lite": lite])
    }

    func seasons(id: String) async throws -> ItemsResponse<Season> {
        try await call("seasons", ["id": id, "quick": false])
    }

    func play(vid: String, quality: String, fresh: Bool = false, prefetch: Bool = false) async throws -> PlayInfo {
        try await call("play", ["vid": vid, "q": quality, "fresh": fresh, "prefetch": prefetch])
    }

    func danmaku(seriesId: String, vid: String) async throws -> DanmakuPage {
        try await call("danmaku", ["id": seriesId, "vid": vid, "all": true])
    }

    // MARK: 历史 / 收藏 / 进度

    func history(limit: Int = 100) async throws -> ItemsResponse<HistoryEntry> {
        try await call("history.list", ["limit": limit])
    }

    func deleteHistory(seriesId: String) async throws -> OkResult {
        try await call("history.delete", ["seriesId": seriesId])
    }

    func reportProgress(entry: HistoryEntry) async throws -> OkResult {
        try await call("progress.report", [
            "seriesId": entry.seriesId,
            "vid": entry.vid,
            "index": entry.episodeIndex,
            "positionMs": entry.positionMs,
            "title": entry.title,
            "cover": entry.cover,
            "episodeCount": entry.episodeCount,
        ])
    }

    // MARK: 账号

    func me() async throws -> MeInfo { try await call("me") }

    func logout() async throws -> OkResult { try await call("logout") }

    func favorites() async throws -> ItemsResponse<HistoryEntry> { try await call("favorites.list") }

    func setFavorite(seriesId: String, add: Bool) async throws -> OkResult {
        try await call("favorite.set", ["seriesId": seriesId, "add": add])
    }

    func reservations(online: Bool) async throws -> ItemsResponse<Reservation> {
        try await call("reservations.list", ["online": online])
    }

    func setReservation(seriesId: String, add: Bool) async throws -> OkResult {
        try await call("reservation.set", ["seriesId": seriesId, "add": add])
    }

    func qrStart() async throws -> QrStart { try await call("login.qr.start") }

    func qrPoll(token: String) async throws -> QrPoll { try await call("login.qr.poll", ["token": token]) }

    func phoneSend(phone: String, sessionId: String = "") async throws -> PhoneSendResult {
        try await call("login.phone.send", ["phone": phone, "sessionId": sessionId])
    }

    func phoneLogin(sessionId: String, code: String) async throws -> PhoneLoginResult {
        try await call("login.phone.login", ["sessionId": sessionId, "code": code])
    }

    func phoneVerify(sessionId: String) async throws -> PhoneLoginResult {
        try await call("login.phone.verify", ["sessionId": sessionId])
    }
}

// MARK: - 启动（同步 C 调用，只允许在后台线程跑）

enum CoreBoot {
    private static let queue = DispatchQueue(label: "com.aidrama.core.boot")

    static func boot(dataDir: String) async throws -> CoreInfo {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try bootSync(dataDir: dataDir)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private static func bootSync(dataDir: String) throws -> CoreInfo {
        let directory = URL(fileURLWithPath: dataDir, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let config = CoreCodec.paramsJSON(["dataDir": dataDir, "hostKind": "phone"])
        guard let initPointer = lvguo_init(config) else {
            throw CoreError.callFailed("lvguo_init 返回空指针")
        }
        let initRaw = String(cString: initPointer)
        lvguo_free(initPointer)
        if let message = CoreCodec.error(of: initRaw) {
            throw CoreError.callFailed("核心初始化失败：\(message)")
        }

        // 核心自带 /api 与 /media 的本地 HTTP 服务；重复调用只会复用已有端口
        let caps = "{\"desktop\":false,\"download\":false,\"nativePlayer\":false,\"gpuShaders\":false,\"coreUpdate\":false}"
        if let httpPointer = lvguo_start_http("127.0.0.1:0", nil, caps) {
            lvguo_free(httpPointer)
        }

        guard let infoPointer = lvguo_call("core.info", "{}") else {
            throw CoreError.callFailed("core.info 返回空指针")
        }
        let infoRaw = String(cString: infoPointer)
        lvguo_free(infoPointer)
        return try CoreCodec.decode(CoreInfo.self, from: infoRaw, action: "core.info")
    }
}

// MARK: - 首屏缓存

final class ResponseCache {
    static let shared = ResponseCache()

    private struct Entry {
        let savedAt: Date
        let raw: String
    }

    private let directory: URL
    private let ttl: TimeInterval
    private let queue = DispatchQueue(label: "com.aidrama.core.cache")
    private var memory: [String: Entry] = [:]
    private static let cacheable: Set<String> = ["home", "rank", "category.options", "category.list", "foryou"]

    init(ttl: TimeInterval = 15 * 60) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = caches.appendingPathComponent("ApiCache", isDirectory: true)
        self.ttl = ttl
    }

    func key(for action: String, _ params: [String: Any]) -> String? {
        guard Self.cacheable.contains(action), (params["offset"] as? Int ?? 0) == 0 else { return nil }
        let canonical = CoreCodec.paramsJSON(params)
        let safe = canonical.map { $0.isLetter || $0.isNumber ? $0 : "_" }.reduce(into: "") { $0.append($1) }
        return "\(action)_\(safe.prefix(140))"
    }

    func store(_ raw: String, for action: String, _ params: [String: Any]) {
        guard let key = key(for: action, params), CoreCodec.error(of: raw) == nil else { return }
        let entry = Entry(savedAt: Date(), raw: raw)
        queue.sync {
            memory[key] = entry
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? raw.data(using: .utf8)?.write(to: directory.appendingPathComponent(key + ".json"), options: .atomic)
        }
    }

    func load(_ action: String, _ params: [String: Any]) -> String? {
        guard let key = key(for: action, params) else { return nil }
        return queue.sync { read(key) }
    }

    func removeAll() {
        queue.sync {
            memory.removeAll()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func read(_ key: String) -> String? {
        let now = Date()
        if let entry = memory[key] {
            return now.timeIntervalSince(entry.savedAt) <= ttl ? entry.raw : nil
        }
        let url = directory.appendingPathComponent(key + ".json")
        guard let data = try? Data(contentsOf: url),
              let raw = String(data: data, encoding: .utf8),
              let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              now.timeIntervalSince(date) <= ttl else { return nil }
        memory[key] = Entry(savedAt: date, raw: raw)
        return raw
    }
}

// MARK: - 真实核心

final class LiveCore: CoreAPI {
    let isLive = true
    private let queue = DispatchQueue(label: "com.aidrama.core.call", qos: .userInitiated, attributes: .concurrent)
    private let cache: ResponseCache

    init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    func raw(_ action: String, _ params: [String: Any]) async throws -> String {
        let json = CoreCodec.paramsJSON(params)
        // lvguo_call 内部是阻塞等待，必须离开 Swift 协作线程池
        let raw: String = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let pointer = lvguo_call(action, json) else {
                    continuation.resume(throwing: CoreError.callFailed("\(action)：核心返回空指针"))
                    return
                }
                let text = String(cString: pointer)
                lvguo_free(pointer)
                continuation.resume(returning: text)
            }
        }
        cache.store(raw, for: action, params)
        return raw
    }

    func cachedRaw(_ action: String, _ params: [String: Any]) -> String? {
        cache.load(action, params)
    }
}
