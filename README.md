# AiDrama — 漫剧 iOS 自用客户端

SwiftUI 壳 + [lvguo-core](https://github.com/Amor5207/lvguo-core)（GPL-3.0）Rust 静态库的 iPhone 短剧 / 漫剧客户端。
界面的交互和视觉参照 [HGTV](https://github.com/pan8664716/HGTV) 手机端**自绘**——HGTV 闭源、只发布 APK，本仓库没有使用它的任何代码或素材，也没有沿用它的名字和图标。
仅供个人学习研究，不对外分发。

> 接手先读 [HANDOFF.md](./HANDOFF.md)：当前进度、卡点、下一步、不要重新摸索的事实。

## 功能

- **首页**：继续观看、推荐榜 / 热播榜 / 新剧榜剧架、为你推荐（推荐 / 漫剧频道，滚到底自动翻页）
- **分类**：全部 / 漫剧 / 真人剧 / AI剧 × 九个榜单 × 多维筛选
- **榜单**：推荐 / 热播 / 臻果 / 预约 / 新剧 / 热搜 / 追更 / 必看 / 收藏，前三名金银铜角标
- **搜索**：联想词、搜索历史、热搜榜
- **详情**：选集网格、系列剧集、收藏、断点续播
- **播放器**：上下滑换集、拖动进度、倍速 0.5–2×、清晰度 360p–1080p、弹幕（表情标签转系统表情）、自动连播、锁屏后继续出声
- **我的**：观看历史（筛选 / 批量删除）、收藏、预约；扫码或手机号登录后同步云端
- **设置 / 运行诊断**：逐环节检测"核心 → 首页 → 详情 → 取流 → 播放器首帧"，结果一键复制

## 架构

```
native/lvguo-core/     vendored 的 Rust 核心（协议签名、CENC 流式解密、本机流媒体服务），C ABI 静态库接入
ios/Sources/
  Core/                模型（按真实接口返回写的 Codable）+ C ABI 桥接 + 样本回放
  App/                 入口、全局状态、主题（新拟态）、通用组件、图片加载
  Features/            Home / Category / Rank / Search / Detail / Player / Library / Settings
ios/Resources/
  Assets.xcassets      图标、强调色、启动底色
  Fixtures/            2026-11-29 从真实接口抓取并脱敏的返回，供样本模式和单元测试使用
ios/Tests/             单元测试：用样本逐个验证解析层和工具函数
ios/UITests/           界面走查：样本模式逐页点击并截图；真实核心冒烟诊断
scripts/build-core.sh  编译真机 + 模拟器两份核心静态库
```

数据流只有一条：`View → ViewModel → CoreAPI`。`CoreAPI` 有两个实现：`LiveCore` 走 Rust 核心，`FixtureCore` 回放内置样本，界面层不关心用的是哪个。

播放链路：`play` 动作返回核心内嵌服务上的 `127.0.0.1` 解密流地址（moov 前置的 MP4），AVPlayer 直接播。

封面走字节的 `~tplv-shrink:短边:0` 缩略图（原图 1400×2000、每张 400KB 起，360 档只有 54KB），内存 + 磁盘两级缓存。

## 构建

只能用 macOS 或 CI（ring 的构建脚本在 Apple 目标上硬依赖 xcrun，Windows 交叉编译走不通）。

```bash
./scripts/build-core.sh          # → ios/LvguoCore/liblvguo_core.a（真机）+ liblvguo_core_sim.a（模拟器）
brew install xcodegen
xcodegen -s ios/project.yml      # 生成 ios/AiDrama.xcodeproj
xcodebuild -project ios/AiDrama.xcodeproj -scheme AiDrama test \
  -destination 'platform=iOS Simulator,name=iPhone 16'   # 单元测试 + 界面走查
```

依赖版本由 `native/lvguo-core/Cargo.lock` 冻结，构建脚本带 `--locked`。

### 启动参数（自检用）

| 参数 / 环境变量 | 作用 |
| --- | --- |
| `-FixtureMode` | 不碰核心，回放内置样本，离线也能把界面跑起来 |
| `-AutoDiagnose` + `DIAG_OUT=<路径>` | 启动后自动跑一遍诊断，把 JSON 报告写到该路径 |
| `SHOTS_DIR=<路径>`（测试进程） | 界面走查的截图输出目录 |

## CI

每次推送：编译两份核心 → XcodeGen → 模拟器里跑单元测试和界面走查 → 真实核心冒烟诊断 → 未签名 archive → 产物：

- `AiDrama-unsigned-ipa`：装机用
- `screenshots`：逐页截图 + 诊断报告 + 完整日志

界面走查用样本模式，不依赖网络；冒烟诊断走真实核心，受网络和平台风控影响，只记录不断言。

## 装机（Windows 无 Mac 路线）

1. 从 Actions 页面下载 `AiDrama-unsigned-ipa`
2. Windows 装 [Sideloadly](https://sideloadly.io/)（需要 iTunes / Apple 驱动）
3. iPhone 连电脑，Sideloadly 拖入 ipa，用 Apple ID 签名（7 天有效，到期重签）
4. 手机上：设置 → 通用 → VPN 与设备管理 → 信任开发者证书

打不开或播不了时，进 **我的 → 齿轮 → 运行诊断**，点"复制结果"发过来就能定位是哪一步坏了。

## 已知限制

- 全部内容接口都是红果的非官方实现，平台一改就可能整体失效
- 未登录时平台只下发极少量弹幕，属于上游策略
- 装了新版本覆盖安装即可，本机收藏、搜索历史和设置都在沙盒里，不会丢

## 许可

本仓库链接了 GPL-3.0 的 lvguo-core，依许可证义务**整体以 GPL-3.0 开源**，见 [LICENSE](./LICENSE) 与 [NOTICE.md](./NOTICE.md)。
