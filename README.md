# AiDrama — AI 漫剧 iOS 自用客户端

SwiftUI 壳 + [lvguo-core](https://github.com/Amor5207/lvguo-core)（GPL-3.0）Rust 静态库的自用 iPhone 漫剧客户端。
仅供个人学习研究，不对外分发。

## 架构

- **native/lvguo-core** — vendored 的 Rust 核心（协议签名、CENC 流式解密、内嵌 HTTP 服务），以 C ABI 静态库形式接入
- **ios/Sources** — SwiftUI 三屏壳（首页 / 详情 / 播放），AVPlayer 播核心内嵌服务的 `127.0.0.1` 解密流
- **CI** — GitHub Actions macOS runner：编译核心静态库 → XcodeGen 生成工程 → xcodebuild 出**未签名** ipa → Actions Artifact

本仓库链接了 GPL-3.0 的 lvguo-core，依许可证义务**整体以 GPL-3.0 开源**。

## 构建（需 macOS / CI）

```bash
./scripts/build-core.sh        # 核心 → ios/LvguoCore/liblvguo_core.a
brew install xcodegen
xcodegen -s ios/project.yml    # 生成 AiDrama.xcodeproj
# Xcode 打开或 xcodebuild archive（CI 用未签名 archive）
```

## 装机（Windows 无 Mac 路线）

1. 从 Actions 页面下载 `AiDrama-unsigned-ipa` 产物
2. Windows 装 [Sideloadly](https://sideloadly.io/)（需 iTunes/Apple 驱动）
3. iPhone 连电脑，Sideloadly 拖入 ipa，用 Apple ID 签名（7 天有效，到期重签）
4. 手机上：设置 → 通用 → VPN 与设备管理 → 信任开发者证书

## 记录

- ring 的构建脚本在 Apple 目标上硬依赖 xcrun，Windows 本地交叉编译不可行 → 核心编译放 CI
- `hostKind` 用 `"phone"`；播放依赖 Info.plist 的 `NSAllowsLocalNetworking`
