#!/bin/bash
# 一键构建并在 iOS 模拟器运行 TypelessDemo
set -e
cd "$(dirname "$0")"

BUNDLE_ID="com.hugoguan.typelessdemo"
SCHEME="TypelessDemo"

echo "==> [1/4] 生成 Xcode 工程 (xcodegen)"
xcodegen generate

echo "==> [2/4] 选择已启动或可用的 iPhone 模拟器"
DEV=$(xcrun simctl list devices available | grep -Eo 'iPhone [0-9][^(]*\(([A-F0-9-]+)\)' | head -n1 | grep -Eo '[A-F0-9-]{36}')
if [ -z "$DEV" ]; then echo "未找到可用 iPhone 模拟器"; exit 1; fi
echo "    设备 UDID: $DEV"
xcrun simctl boot "$DEV" 2>/dev/null || true
open -a Simulator

echo "==> [3/4] 编译 (Debug, iphonesimulator)"
xcodebuild -project TypelessDemo.xcodeproj -scheme "$SCHEME" \
  -sdk iphonesimulator -destination "id=$DEV" -configuration Debug build \
  -quiet

APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData/TypelessDemo-*/Build/Products/Debug-iphonesimulator -maxdepth 1 -name "$SCHEME.app" | head -n1)
echo "    产物: $APP_PATH"

echo "==> [4/4] 安装并启动"
xcrun simctl install "$DEV" "$APP_PATH"
xcrun simctl launch "$DEV" "$BUNDLE_ID"
echo "完成。若要测试真实语音，请在真机运行（模拟器麦克风输入受限）。"
