import XCTest
@testable import AiDrama

/// 用打包进来的真实接口返回验证解析层：字段名、类型、缺省值都得对得上。
final class ModelDecodingTests: XCTestCase {
    private func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        try CoreCodec.decode(T.self, from: try FixtureCore.fixtureRaw(name), action: name)
    }

    private func decode<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: 内容

    func testHome() throws {
        let home = try load("home", as: HomeData.self)
        XCTAssertFalse(home.forYou.items.isEmpty)
        XCTAssertFalse(home.channels.isEmpty)
        XCTAssertEqual(home.channels.first?.id, "16")
        XCTAssertEqual(home.continueWatching.count, 1)
        XCTAssertFalse(home.cell.isEmpty)

        let first = try XCTUnwrap(home.forYou.items.first)
        XCTAssertEqual(first.id, "7709043707021904921")
        XCTAssertEqual(first.episodes, 81)
        XCTAssertEqual(first.plays, 8_518_980)
        XCTAssertTrue(first.cover.hasPrefix("https://"))
        XCTAssertFalse(first.tags.isEmpty)
        XCTAssertEqual(first.rank, 0)
    }

    func testAllRankBoardsDecodeWithSequentialRanks() throws {
        for board in RankBoards.fallback {
            let page = try load("rank_\(board.id)", as: Page.self)
            XCTAssertFalse(page.items.isEmpty, board.id)
            XCTAssertEqual(page.items.enumerated().map { $0.element.rank }, Array(1...page.items.count), board.id)
            XCTAssertTrue(page.more, board.id)
            XCTAssertFalse(page.session.isEmpty, board.id)
        }
    }

    func testRankSecondPage() throws {
        let page = try load("rank_more", as: Page.self)
        XCTAssertEqual(page.next, 20)
        XCTAssertEqual(page.items.first?.rank, 11)
    }

    func testCategoryOptions() throws {
        let options = try load("category.options", as: CategoryOptions.self)
        XCTAssertEqual(options.types.map(\.label), ["全部", "漫剧", "真人剧", "AI剧"])
        XCTAssertTrue(options.boards.contains { $0.id == "ranklist_hot_sc" })
        let hot = try XCTUnwrap(options.boards.first { $0.id == "ranklist_hot_sc" })
        XCTAssertTrue(hot.groups.contains { $0.name == "综合" })
        XCTAssertTrue(hot.groups.contains { $0.name == "角色设定" })
    }

    func testCategoryList() throws {
        let page = try load("category.list", as: Page.self)
        XCTAssertEqual(page.items.count, 20)
        XCTAssertEqual(page.next, 20)
        XCTAssertTrue(page.more)
    }

    func testSearchAndSuggest() throws {
        let result = try load("search", as: SearchResult.self)
        XCTAssertFalse(result.items.isEmpty)
        XCTAssertEqual(result.page, 1)
        let suggestions = try load("suggest", as: StringList.self)
        XCTAssertFalse(suggestions.items.isEmpty)
    }

    func testDetail() throws {
        let response = try load("detail", as: DetailResponse.self)
        let detail = response.detail
        XCTAssertEqual(detail.count, 81)
        XCTAssertEqual(detail.episodes.count, 81)
        XCTAssertEqual(detail.episodes.first?.index, 1)
        XCTAssertEqual(detail.episodes.last?.index, 81)
        XCTAssertTrue(detail.episodes.allSatisfy { !$0.vid.isEmpty && $0.duration > 0 })
        XCTAssertEqual(detail.heat, "5684万")
        XCTAssertTrue(detail.multiSeason)
        XCTAssertFalse(detail.relatedAlbumId.isEmpty)
        XCTAssertFalse(response.favorite)
        XCTAssertNil(response.progress)
    }

    func testPlay() throws {
        let play = try load("play", as: PlayInfo.self)
        XCTAssertEqual(play.definition, "720p")
        XCTAssertEqual(play.gears.map(\.definition), ["360p", "480p", "540p", "720p", "1080p"])
        XCTAssertEqual(play.width, 1280)
        XCTAssertEqual(play.height, 720)
        XCTAssertTrue(play.mediaUrl.hasPrefix("https://"))
    }

    func testDanmaku() throws {
        let page = try load("danmaku", as: DanmakuPage.self)
        XCTAssertFalse(page.items.isEmpty)
        XCTAssertTrue(page.items.allSatisfy { $0.offsetMs >= 0 && !$0.text.isEmpty })
        XCTAssertTrue(page.items.contains { $0.text.contains("[") })
    }

    func testHistory() throws {
        let history = try load("history", as: ItemsResponse<HistoryEntry>.self)
        let entry = try XCTUnwrap(history.items.first)
        XCTAssertEqual(entry.seriesId, "7709043707021904921")
        XCTAssertEqual(entry.episodeIndex, 3)
        XCTAssertEqual(entry.episodeCount, 81)
        XCTAssertEqual(entry.positionMs, 45_000)
        XCTAssertEqual(entry.vid, "7709043710503177240")
        XCTAssertEqual(entry.watchedRatio, 2.0 / 81.0)
    }

    func testEmptyAndOk() throws {
        let empty = try load("empty_items", as: ItemsResponse<Reservation>.self)
        XCTAssertTrue(empty.items.isEmpty)
        let ok = try load("ok", as: OkResult.self)
        XCTAssertTrue(ok.ok)
        let me = try load("me", as: MeInfo.self)
        XCTAssertFalse(me.loggedIn)
    }

    // MARK: 宽松解码

    func testMissingFieldsFallBackToDefaults() throws {
        let detail = try decode(#"{"id":"1","title":"t"}"#, as: Detail.self)
        XCTAssertEqual(detail.title, "t")
        XCTAssertEqual(detail.count, 0)
        XCTAssertTrue(detail.episodes.isEmpty)
        XCTAssertFalse(detail.multiSeason)

        let response = try decode(#"{"detail":{"id":"1","title":"t"},"favorite":null}"#, as: DetailResponse.self)
        XCTAssertFalse(response.favorite)
        XCTAssertNil(response.progress)
    }

    func testNumbersMayArriveAsStringsOrFloats() throws {
        let series = try decode(#"{"id":"1","title":"t","episodes":"12","plays":3.0,"rank":null}"#, as: Series.self)
        XCTAssertEqual(series.episodes, 12)
        XCTAssertEqual(series.plays, 3)
        XCTAssertEqual(series.rank, 0)
    }

    func testHistoryAcceptsLocalProgressFieldNames() throws {
        let entry = try decode(#"{"seriesId":"9","title":"x","index":4,"pos":2500}"#, as: HistoryEntry.self)
        XCTAssertEqual(entry.episodeIndex, 4)
        XCTAssertEqual(entry.positionMs, 2500)
    }

    // MARK: 信封

    func testEnvelopeSurfacesCoreErrorMessage() {
        XCTAssertEqual(CoreCodec.error(of: #"{"ok":false,"error":"弹幕接口拒绝请求"}"#), "弹幕接口拒绝请求")
        XCTAssertNil(CoreCodec.error(of: #"{"ok":true,"data":{}}"#))
        XCTAssertNil(CoreCodec.error(of: "not json"))
    }

    func testDecodeThrowsOnFailedEnvelope() {
        XCTAssertThrowsError(try CoreCodec.decode(Page.self, from: #"{"ok":false,"error":"搜索服务暂不可用"}"#, action: "search")) { error in
            XCTAssertEqual((error as? CoreError)?.errorDescription, "搜索服务暂不可用")
        }
        XCTAssertThrowsError(try CoreCodec.decode(Page.self, from: #"{"ok":true,"data":null}"#, action: "rank"))
        XCTAssertThrowsError(try CoreCodec.decode(Page.self, from: "{broken", action: "rank"))
    }

    func testParamsJSONIsStable() {
        XCTAssertEqual(CoreCodec.paramsJSON(["b": 1, "a": "x"]), #"{"a":"x","b":1}"#)
        XCTAssertEqual(CoreCodec.paramsJSON([:]), "{}")
    }

    // MARK: 样本回放覆盖全部类型化接口

    func testFixtureCoreServesEveryTypedCall() async throws {
        let core = FixtureCore(delayNanos: 0)
        let info = try await core.coreInfo()
        XCTAssertEqual(info.version, "1.1.1")

        _ = try await core.home()
        let feed = try await core.forYou(channel: "36", offset: 0, cell: "", session: "")
        XCTAssertFalse(feed.page.items.isEmpty)
        _ = try await core.rank(board: "ranklist_hot_sc")
        _ = try await core.categoryOptions(type: "all")
        _ = try await core.categoryList(type: "all", board: "ranklist_hot_sc", selected: ["综合": "gender_female"], offset: 0, session: "")
        _ = try await core.search("总裁", page: 1)
        _ = try await core.suggest("总裁")
        _ = try await core.detail(id: "1")
        _ = try await core.seasons(id: "1")
        _ = try await core.play(vid: "1", quality: "720p")
        _ = try await core.danmaku(seriesId: "1", vid: "1")
        _ = try await core.history()
        _ = try await core.deleteHistory(seriesId: "1")
        _ = try await core.reportProgress(entry: HistoryEntry(seriesId: "1", title: "t", vid: "v", episodeIndex: 1))
        _ = try await core.me()
        _ = try await core.logout()
        _ = try await core.favorites()
        _ = try await core.setFavorite(seriesId: "1", add: true)
        _ = try await core.reservations(online: false)
        _ = try await core.setReservation(seriesId: "1", add: true)
        _ = try await core.qrStart()
        _ = try await core.qrPoll(token: "fixture")
        _ = try await core.phoneSend(phone: "13800000000")
        _ = try await core.phoneLogin(sessionId: "fixture", code: "123456")
        _ = try await core.phoneVerify(sessionId: "fixture")
    }

    func testFixtureCoreRejectsUnknownAction() throws {
        // 没覆盖的动作回一个失败的信封（和真实核心一致），缺样本文件才抛错
        let raw = try FixtureCore.fixture("no.such.action", [:])
        XCTAssertEqual(CoreCodec.error(of: raw), "样本未覆盖：no.such.action")
        XCTAssertThrowsError(try FixtureCore.fixtureRaw("does-not-exist"))
    }

    // MARK: 工具函数

    func testClockFormatting() {
        XCTAssertEqual(Format.clock(0), "00:00")
        XCTAssertEqual(Format.clock(65.4), "01:05")
        XCTAssertEqual(Format.clock(3599.9), "59:59")
        XCTAssertEqual(Format.clock(3661), "1:01:01")
        XCTAssertEqual(Format.clock(-1), "00:00")
        XCTAssertEqual(Format.clock(.nan), "00:00")
    }

    func testPlayCountFormatting() {
        XCTAssertEqual(Format.plays(0), "")
        XCTAssertEqual(Format.plays(9999), "9999")
        XCTAssertEqual(Format.plays(10_000), "1万")
        // 851.898 万，过百之后取整显示
        XCTAssertEqual(Format.plays(8_518_980), "852万")
        XCTAssertEqual(Format.plays(120_000_000), "1.2亿")
    }

    func testSpeedFormatting() {
        XCTAssertEqual(Settings.formatSpeed(1.0), "1")
        XCTAssertEqual(Settings.formatSpeed(2.0), "2")
        XCTAssertEqual(Settings.formatSpeed(1.5), "1.5")
        XCTAssertEqual(Settings.formatSpeed(0.75), "0.75")
        XCTAssertEqual(Settings.formatSpeed(1.25), "1.25")
    }

    func testCoverThumbnailURL() throws {
        let original = "https://p3-novel.byteimg.com/img/novel-pic/abc~tplv-noop.jpeg"
        let small = try XCTUnwrap(CoverURL.thumbnail(original))
        XCTAssertEqual(small.absoluteString, "https://p3-novel.byteimg.com/img/novel-pic/abc~tplv-shrink:360:0.jpeg")
        let large = try XCTUnwrap(CoverURL.thumbnail(original, preset: .large))
        XCTAssertTrue(large.absoluteString.hasSuffix("~tplv-shrink:720:0.jpeg"))

        let untouched = try XCTUnwrap(CoverURL.thumbnail("https://example.com/a/b.jpg"))
        XCTAssertEqual(untouched.absoluteString, "https://example.com/a/b.jpg")
        XCTAssertNil(CoverURL.thumbnail(""))
        XCTAssertNil(CoverURL.thumbnail(nil))
    }

    func testBoardShortNames() {
        XCTAssertEqual(RankBoards.board("ranklist_hot_sc").short, "推荐")
        XCTAssertEqual(RankBoards.board("ranklist_followed").label, "收藏榜")
        XCTAssertEqual(RankBoards.board("unknown-board").label, "unknown-board")
        XCTAssertEqual(RankBoards.homeShelves.count, 3)
    }

    func testDanmakuEmojiSubstitution() {
        XCTAssertEqual(DanmakuText.display("无接触事故[捂脸]"), "无接触事故🤦")
        XCTAssertEqual(DanmakuText.display("[赞][赞]"), "👍👍")
        XCTAssertEqual(DanmakuText.display("保留[未知标签]"), "保留[未知标签]")
        XCTAssertEqual(DanmakuText.display("没有标签"), "没有标签")
    }

    func testDanmakuLanesAvoidOverlap() {
        let items = [
            DanmakuItem(id: "a", text: "第一条弹幕", offsetMs: 1000),
            DanmakuItem(id: "b", text: "第二条弹幕", offsetMs: 1200),
            DanmakuItem(id: "c", text: "第三条弹幕", offsetMs: 60_000),
        ]
        let layout = DanmakuLayout.build(items, viewWidth: 390, fontSize: 17, maxLanes: 4)
        XCTAssertEqual(layout.lines.count, 3)
        XCTAssertEqual(layout.lines[0].lane, 0)
        XCTAssertEqual(layout.lines[1].lane, 1, "同一时刻出现的两条要落到不同轨道")
        XCTAssertEqual(layout.lines[2].lane, 0, "很久以后的弹幕可以复用第一条轨道")
        XCTAssertGreaterThan(layout.lines[1].width, 50)
    }

    func testDanmakuLanesRespectLimit() {
        let items = (0..<10).map { DanmakuItem(id: "\($0)", text: "弹幕\($0)", offsetMs: $0 * 200) }
        let layout = DanmakuLayout.build(items, viewWidth: 390, fontSize: 17, maxLanes: 3)
        XCTAssertTrue(layout.lines.allSatisfy { $0.lane < 3 })
    }

    func testWatchedRatio() {
        XCTAssertNil(HistoryEntry(seriesId: "1", title: "t").watchedRatio)
        XCTAssertNil(HistoryEntry(seriesId: "1", title: "t", episodeIndex: 0, episodeCount: 10).watchedRatio)
        XCTAssertNil(HistoryEntry(seriesId: "1", title: "t", episodeIndex: 3).watchedRatio, "不知道总集数就算不出比例")
        XCTAssertEqual(HistoryEntry(seriesId: "1", title: "t", episodeIndex: 1, episodeCount: 10).watchedRatio, 0)
        XCTAssertEqual(HistoryEntry(seriesId: "1", title: "t", episodeIndex: 10, episodeCount: 10).watchedRatio, 1)
        XCTAssertEqual(HistoryEntry(seriesId: "1", title: "t", episodeIndex: 5, episodeCount: 10).watchedRatio, 0.4)
    }

    func testHistoryEntryBecomesSeries() {
        let entry = HistoryEntry(seriesId: "7", title: "剧", cover: "https://x/c.jpg", episodeIndex: 2, episodeCount: 20)
        XCTAssertEqual(entry.asSeries, Series(id: "7", title: "剧", cover: "https://x/c.jpg", episodes: 20))
    }
}
