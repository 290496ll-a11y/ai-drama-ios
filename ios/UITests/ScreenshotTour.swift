import XCTest

/// 界面走查：用内置样本把每个页面点一遍并截图。
/// 截图写到环境变量 SHOTS_DIR 指定的宿主机目录；没传就落到 /tmp/aidrama-shots（模拟器进程能直接写宿主机路径），
/// CI 从那里收集。
final class ScreenshotTour: XCTestCase {
    private static let fallbackShotDirectory = "/tmp/aidrama-shots"

    private var app: XCUIApplication!
    private var shotDir: URL!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        let directory = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? Self.fallbackShotDirectory
        shotDir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// 所有带 card. 前缀标识的卡片（不显式标注类型名，交给编译器推断）
    private var firstCard: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "card.")).firstMatch
    }

    private func settle(_ seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func snap(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        try? screenshot.pngRepresentation.write(to: shotDir.appendingPathComponent(name + ".png"))
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tap(_ target: XCUIElement, timeout: TimeInterval = 12, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "找不到元素 \(target)", file: file, line: line)
        guard target.exists else { return }
        // 不用 element.tap()：它先判 isHittable，SwiftUI 的复合按钮常被判成"点不到"而实际能点，
        // 而且这种交互失败会直接终止整条走查。改成按坐标点元素中心，绕开这个判定。
        // 稍等一下让转场动画走完，元素位置稳定下来。
        settle(0.5)
        let frame = target.frame
        let screen = app.frame
        let onScreen = frame.maxX > screen.minX && frame.minX < screen.maxX
            && frame.maxY > screen.minY && frame.minY < screen.maxY
        guard onScreen else {
            XCTContext.runActivity(named: "元素不在屏幕内，跳过点击：\(target)") { _ in }
            return
        }
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// 只等元素出现、不点击：容器类标识只用来说明"页面到了"
    private func waitFor(_ identifier: String, timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element(identifier).waitForExistence(timeout: timeout), "等不到页面 \(identifier)", file: file, line: line)
    }

    /// 播放器控件播放 4 秒后自动隐藏：要点控件之前先把它唤出来
    private func showPlayerControls() {
        if !element("button.closePlayer").exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            settle(1.0)
        }
    }

    private func waitGone(_ identifier: String, timeout: TimeInterval) {
        let target = element(identifier)
        let start = Date()
        while Date().timeIntervalSince(start) < timeout, target.exists {
            settle(0.5)
        }
    }

    private func tapTab(_ title: String) {
        tap(app.tabBars.buttons[title])
        settle(0.8)
    }

    // MARK: 样本模式走查

    func testFixtureTour() throws {
        app.launchArguments = ["-FixtureMode", "-UITest"]
        app.launch()

        // 首页
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "card."))
        expectation(for: NSPredicate(format: "count >= %d", 6), evaluatedWith: cards)
        waitForExpectations(timeout: 25)
        settle(2)
        snap("01-home")

        // 先在首页顶部把详情和播放器走完，滚动留到最后：
        // 滚动回弹没停下来的时候点下去，只会把滚动停住，点击本身被吃掉。
        // 详情
        tap(firstCard)
        waitFor("screen.detail", timeout: 10)
        settle(1.5)
        snap("03-detail")
        app.swipeUp()
        settle(1.5)
        snap("04-detail-episodes")
        app.swipeDown()
        settle(1.5)

        // 播放器
        tap(element("button.play"))
        waitFor("screen.player", timeout: 10)
        settle(2.5)
        snap("05-player")
        showPlayerControls()
        tap(element("button.playerSettings"))
        settle(1.2)
        snap("06-player-settings")
        tap(element("chip.1.5×"))
        settle(0.6)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        settle(1.0)

        // 上下滑换集
        showPlayerControls()
        app.swipeUp()
        settle(0.5)
        snap("07-player-swipe-next")
        waitGone("view.playerLoading", timeout: 15)
        settle(2)
        snap("08-player-episode2")

        // 退出播放器
        showPlayerControls()
        tap(element("button.closePlayer"), timeout: 5)
        settle(1.2)
        // 回到首页根，后面还要从首页进搜索（按坐标点，element.tap() 的 AX 滚动动作在这种嵌套层级下会失败并终止走查）
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        if backButton.waitForExistence(timeout: 6) {
            settle(0.6)
            backButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            settle(1.5)
        }

        // 分类
        tapTab("分类")
        waitFor("screen.category", timeout: 8)
        settle(1.5)
        snap("09-category")
        tap(element("chip.逆袭"))
        settle(2.0)
        snap("10-category-filtered")

        // 榜单
        tapTab("榜单")
        waitFor("screen.rank", timeout: 8)
        settle(1.5)
        snap("11-rank")
        tap(element("chip.热播"))
        settle(1.5)
        snap("12-rank-hot")

        // 我的 / 设置 / 诊断
        tapTab("我的")
        waitFor("screen.library", timeout: 8)
        settle(1.0)
        snap("13-library")
        tap(element("chip.收藏"))
        settle(0.6)
        snap("14-library-favorites")
        tap(element("button.account"))
        settle(1.5)
        snap("15-login")
        tap(element("button.closeLogin"))
        settle(0.6)
        tap(element("button.settings"))
        waitFor("screen.settings", timeout: 8)
        settle(1.0)
        snap("16-settings")
        app.swipeUp()
        settle(0.8)
        tap(element("button.diagnostics"))
        settle(2.0)
        snap("17-diagnostics")

        // 搜索（先回首页往下滚一屏看推荐流，再回到顶部进搜索）
        tapTab("首页")
        settle(1.0)
        app.swipeUp()
        settle(1.5)
        snap("02-home-feed")
        app.swipeDown()
        settle(2.0)
        tap(element("button.search"))
        waitFor("screen.search", timeout: 8)
        settle(1.5)
        snap("18-search-start")
        let field = app.textFields["field.search"]
        if field.waitForExistence(timeout: 6) {
            field.tap()
            settle(1.0)
            field.typeText("总裁")
            settle(1.2)
            snap("19-search-suggest")
            if element("button.submitSearch").exists {
                element("button.submitSearch").tap()
            }
            settle(2.0)
            snap("20-search-results")
        }
    }

    // MARK: 真实核心冒烟（不卡流程，只记录结果）

    /// 启动后让应用自己跑一遍诊断并落盘，再把当时的界面拍下来。
    /// 网络、地区、平台风控都可能让它失败，所以只记录不断言。
    func testLiveSmoke() throws {
        let report = shotDir.appendingPathComponent("diag.json")
        app.launchArguments = ["-AutoDiagnose"]
        app.launchEnvironment["DIAG_OUT"] = report.path
        app.launch()

        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline, !FileManager.default.fileExists(atPath: report.path) {
            settle(2)
        }
        settle(1.0)
        snap("live-01-home")
        XCTAssertTrue(FileManager.default.fileExists(atPath: report.path), "诊断报告没有落盘")

        if firstCard.waitForExistence(timeout: 15) {
            tap(firstCard)
            waitFor("screen.detail", timeout: 10)
            settle(1.5)
            snap("live-02-detail")
            tap(element("button.play"))
            waitFor("screen.player", timeout: 8)
            waitGone("view.playerLoading", timeout: 40)
            settle(6)
            snap("live-03-player")
        }
    }
}
