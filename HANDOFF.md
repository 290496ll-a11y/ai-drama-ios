# 交接说明

写于 2026-11-29 晚。给下一次接手的人（或 AI 会话）看，读完这一页就能接着干，不用重新摸索。

## 一句话现状

App 本体（全部页面 + 自绘播放器）已写完，在 CI 上**编译通过、能出未签名 ipa**；但**还没在真机上跑过**，CI 的测试环节也还差最后一步没收干净。

## 接下来怎么干

1. 拉代码：`git clone https://github.com/290496ll-a11y/ai-drama-ios`（只有 `main` 一个分支）
2. 每次 push 都会触发 CI（`.github/workflows/ios.yml`）：编两份核心 → XcodeGen → 模拟器里跑单元测试 + 逐页点击截图 → 真实核心冒烟诊断 → 出 ipa
3. 看结果：GitHub → Actions → 最新一次运行 → 页面底部 Artifacts
   - `AiDrama-unsigned-ipa`：装机用
   - `screenshots`：逐页截图 + `diag.json`（冒烟诊断报告）+ 完整日志
4. 装真机：Sideloadly 装未签名 ipa，步骤见 [README](./README.md)

## 现在卡在哪（按优先级）

1. **UI 测试 target 编译**。第三轮 CI 报 `ios/UITests/ScreenshotTour.swift:21: cannot find type 'XCUIQuery' in scope`——同一个文件里 `XCUIApplication` / `XCUIElement` 都找得到，原因没查明。这次提交已改成不显式写这个类型名，是否解决要看下一轮 CI。如果还报：
   - 先看 XcodeGen 生成的 UI 测试 target 配置全不全：`xcodegen -s ios/project.yml && grep -n "TEST_TARGET_NAME\|USES_XCTRUNNER" ios/AiDrama.xcodeproj/project.pbxproj`
   - 实在不行先在 `ios/project.yml` 的 scheme `test.targets` 里暂时摘掉 `AiDramaUITests`，让流水线先绿，再回头查
2. **界面走查截图一张都还没看过**。前三轮都卡在编译。拿到 `screenshots` 产物后逐张看排版（首页 / 详情 / 播放器 / 设置 / 我的 / 搜索），这是下一步的主要工作——界面好坏只能靠眼睛。
3. **真实核心在 CI 模拟器里的冒烟结果未知**。GitHub 的 Mac 在美国，红果接口放不放行不确定。看 `screenshots` 里的 `diag.json`，10 个步骤各自有 `ok` 和 `detail`。
4. **真机零验证**。播放链路（AVPlayer 播核心起的 `127.0.0.1` 解密流、h265 解码、上下滑换集）只在电脑上验证到"取流成功、解密出标准 MP4"，没在 iPhone 上跑过。装上后白屏或播不了：**我的 → 齿轮 → 运行诊断 → 复制结果**，报告里会写明是哪一步坏了。

## 明确还没做的功能

- 竖屏沉浸式"推荐"信息流（HGTV 手机端首屏那种上下刷着看）——现在是海报网格 + 三个榜单剧架
- 评论、预约上线提醒、局域网同步、多套材质主题、iPad / 横屏的布局细节
- 弹幕：未登录时平台只给极少几条，这是上游策略不是 bug，已按"有就显示"做

## 不要重新摸索的事实

- **HGTV 是闭源的**：仓库只有 README、文档和截图，README 明写"不附带项目源码"，历史提交里也从未有过源码。所以这里是照着它的公开截图自绘，没用它任何代码、素材、名字或图标。它公开的重构文档显示作者私仓里已经有一套 iOS 版（未发布）。
- **数据全部走 lvguo-core**（vendored 在 `native/lvguo-core`，C ABI：`lvguo_call(action, params_json)`，全 JSON 进出）。动作清单和参数看 `native/lvguo-core/src/runtime.rs` 里的 `dispatch` 表；返回结构看 `ios/Sources/Core/Models.swift`（按 2026-11-29 抓的真实返回写的，样本在 `ios/Resources/Fixtures/`）。
- **在 Windows 上就能跑核心探接口**：把 `native/lvguo-core` 拷出来，`Cargo.toml` 的 crate-type 临时改回 `["cdylib"]`，`cargo build` 出 dll，然后 `python -I scripts/probe/probe.py <dll> <数据目录> <输出目录>`，各接口的真实返回会落成 JSON。换接口、查字段都靠它。
- 封面原图 1400×2000、每张 400KB 起。列表用 `~tplv-shrink:360:0.jpeg`（54KB），详情页用 720 档。
- 取流：`play` 冷启动约 0.7 秒，返回 moov 前置的 MP4，档位 360p–1080p（目前全是 h265）。
- 榜单一共 9 个（`category.options` 会给全清单）：推荐 / 热播 / 臻果 / 预约 / 新剧 / 热搜 / 追更 / 必看 / 收藏。
- CI 环境：macOS 15.8.2 + Xcode 16.4，模拟器 iOS 18.5。两份核心静态库首次编约 3 分钟，之后走缓存。
- 在 Windows 上交叉编译 iOS 核心是死路（ring 的构建脚本硬依赖 xcrun），只能在 CI 或 Mac 上编。
- 没有验证过的东西不要当事实记：这份说明里标了"未知 / 未验证"的，都是真没验过。

## 协作注意

2026-11-29 晚上曾有两个会话同时往这个仓库写代码，互相把对方写到一半的文件提交了上去，还把编译不过的中间态推到了 `main`。**同一个工作目录，同一时间只让一个会话动这个仓库**；动手前先 `git log --oneline -5` 看看有没有别人刚提交的东西。

远端还留着 `ui/b-screens`、`ui/c-screens` 两条分支（提交号 `602e8fe` / `b22170b`），是另一个会话派子代理在本机的两个独立工作树（`C:\Data\Zcodeidrama-ws-b`、`aidrama-ws-c`）里写的**另一套同名页面**（CategoryView / RankView / LibraryView / SearchView / SettingsView / DetailView / PlayerView）。它们和 `main` 上这套文件同名、实现不同，**不能直接合并**；`main` 这套是完整且编译通过的，以它为准。这两条分支没有删，确认不要了可以 `git push origin --delete ui/b-screens ui/c-screens`，再 `git worktree remove` 掉那两个目录。
