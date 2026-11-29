#!/usr/bin/env bash
# 在 macOS 上编译 lvguo-core 的 iOS 静态库，产出到 ios/LvguoCore/：
#   liblvguo_core.a      真机（aarch64-apple-ios）
#   liblvguo_core_sim.a  模拟器（Apple Silicon 用 aarch64-apple-ios-sim，Intel 用 x86_64-apple-ios）
# 只能在 macOS 上跑：ring 的构建脚本硬性依赖 xcrun。
set -euo pipefail
cd "$(dirname "$0")/../native/lvguo-core"

device_target="aarch64-apple-ios"
if [ "$(uname -m)" = "arm64" ]; then
  sim_target="aarch64-apple-ios-sim"
else
  sim_target="x86_64-apple-ios"
fi

rustup target add "$device_target" "$sim_target"

# Cargo.lock 冻结了依赖版本，--locked 保证每次构建都是同一套
cargo build --release --locked --target "$device_target"
cargo build --release --locked --target "$sim_target"

mkdir -p ../../ios/LvguoCore
cp "target/$device_target/release/liblvguo_core.a" ../../ios/LvguoCore/liblvguo_core.a
cp "target/$sim_target/release/liblvguo_core.a" ../../ios/LvguoCore/liblvguo_core_sim.a
echo "=== 静态库产出完成 ==="
ls -la ../../ios/LvguoCore/*.a
