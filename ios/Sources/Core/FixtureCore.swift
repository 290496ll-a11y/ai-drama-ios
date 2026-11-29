import Foundation

/// 样本模式：不碰 Rust 核心，按协议回放打包进来的真实返回。
/// 给 CI 截图自检和单元测试用，保证不依赖网络也能把界面跑起来。
final class FixtureCore: CoreAPI {
    let isLive = false
    private let delayNanos: UInt64

    init(delayNanos: UInt64 = 120_000_000) {
        self.delayNanos = delayNanos
    }

    func raw(_ action: String, _ params: [String: Any]) async throws -> String {
        if delayNanos > 0 {
            try await Task.sleep(nanoseconds: delayNanos)
        }
        return try Self.fixture(action, params)
    }

    func cachedRaw(_ action: String, _ params: [String: Any]) -> String? { nil }

    // MARK: 回放规则

    static func fixture(_ action: String, _ params: [String: Any]) throws -> String {
        let offset = params["offset"] as? Int ?? 0
        switch action {
        case "core.info": return try fixtureRaw("core.info")
        case "home": return try fixtureRaw("home")
        case "foryou":
            return try offset > 2 ? fixtureRaw("empty_page") : fixtureRaw("foryou")
        case "rank":
            let board = params["board"] as? String ?? "ranklist_hot_sc"
            if offset >= 30 { return try fixtureRaw("empty_page") }
            return try fixtureRaw(offset > 0 ? "rank_more" : "rank_\(board)")
        case "category.options": return try fixtureRaw("category.options")
        case "category.list":
            return try fixtureRaw(offset > 0 ? "category.list_more" : "category.list")
        case "search": return try fixtureRaw((params["page"] as? Int ?? 1) > 1 ? "search_more" : "search")
        case "suggest": return try fixtureRaw("suggest")
        case "detail": return try fixtureRaw("detail")
        case "seasons": return try fixtureRaw("empty_items")
        case "play": return try fixtureRaw("play")
        case "danmaku": return try fixtureRaw("danmaku")
        case "history.list": return try fixtureRaw("history")
        case "history.delete", "progress.report", "favorite.set", "reservation.set", "logout":
            return try fixtureRaw("ok")
        case "me": return try fixtureRaw("me")
        case "favorites.list", "reservations.list": return try fixtureRaw("empty_items")
        case "login.qr.start":
            return try fixtureRaw("qr_start")
        case "login.qr.poll":
            return "{\"ok\":true,\"data\":{\"state\":\"waiting\"}}"
        case "login.phone.send":
            return "{\"ok\":true,\"data\":{\"sessionId\":\"fixture\"}}"
        case "login.phone.login", "login.phone.verify":
            return "{\"ok\":true,\"data\":{\"status\":\"ok\"}}"
        default:
            return "{\"ok\":false,\"error\":\"样本未覆盖：\(action)\"}"
        }
    }

    static func fixtureRaw(_ name: String) throws -> String {
        guard let url = fixtureURL(name),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw CoreError.callFailed("样本缺失：\(name).json")
        }
        return text
    }

    static func fixtureURL(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
    }
}
