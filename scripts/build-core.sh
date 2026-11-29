#!/usr/bin/env bash
# 在 macOS 上编译 lvguo-core 的 iOS arm64 静态库，产出到 ios/LvguoCore/liblvguo_core.a
# 注意：本脚本必须在 macOS（Xcode 工具链存在）环境运行——ring 的构建脚本硬性依赖 xcrun
set -euo pipefail
cd "$(dirname "$0")/../native/lvguo-core"

rustup target add aarch64-apple-ios
cargo build --release --target aarch64-apple-ios

mkdir -p ../../ios/LvguoCore
cp target/aarch64-apple-ios/release/liblvguo_core.a ../../ios/LvguoCore/liblvguo_core.a
echo "=== liblvguo_core.a 产出完成 ==="
ls -la ../../ios/LvguoCore/liblvguo_core.a
