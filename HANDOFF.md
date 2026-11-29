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

1. **UI 测试 target 编译**（已修两处，待确认）。第三轮 CI 报 `ios/UITests/ScreenshotTour.swift: cannot find type 'XCUIQuery' in scope`，改成不显式写这个类型名后该错误消失；第四轮露出下一处 `pngRepresentation?.write` 多了一个 `?`（这个 SDK 里它不是可选类型），已去掉。再报错就按同样的办法逐个修——这个 target 的报错是一次只露一个。如果卡在 `XCUIQuery` 上：先看 XcodeGen 生成的 UI 测试 target 配置全不全（`xcodegen -s ios/project.yml && grep -n "TEST_TARGET_NAME\|USES_XCTRUNNER" ios/AiDrama.xcodeproj/project.pbxproj`），或先在 `ios/project.yml` 的 scheme `test.targets` 里暂时摘掉 `AiDramaUITests` 让流水线先绿。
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

## 协作注意（这里出过事，务必看）

2026-11-29 晚上有两个会话同时往这个仓库写代码。经过如下：

1. 另一个会话在旧骨架上做了一版界面，中途把本仓库当时写到一半的文件一起提交并推上了 `main`（提交 `5b14f9c` ~ `23e7d39`，那个状态的 `main` 编译不过）。
2. 它随后在本机两个独立工作树里派子代理写了**另一套同名页面**，推成 `ui/b-screens`、`ui/c-screens` 两条分支（提交 `602e8fe` / `b22170b`）。
3. 19:44 它把这两条分支合并进了当时的工作分支。合并时**删掉了本仓库的播放器三件（PlayerModel / PlayerView / DanmakuView）、登录页、设置页、诊断页**，并把分类 / 榜单 / 详情 / 搜索 / 我的换成了它的版本。
4. 那套合并结果**从未编译过**；本仓库这套（提交 `bcc3b16` 的 `ios/Sources`）当晚经 CI 验证 **App 本体编译通过**。所以随后用两个反向提交（`f501c4b`、`3261100`）恢复了这套，没有改写任何历史。

想对比或换用另一套：它完整保留在那两条分支上，也能直接看合并后的样子，例如
`git show c35fc3c:ios/Sources/App/PlayerView.swift`，或整套取出来 `git checkout c35fc3c -- ios/Sources`。
两条分支和本机的两个工作树目录（`C:\Data\Zcode\aidrama-ws-b`、`aidrama-ws-c`）都没有动。

教训：**同一个工作目录，同一时间只让一个会话动这个仓库**；动手前先 `git log --oneline -8` 看看有没有别人刚提交的东西。
