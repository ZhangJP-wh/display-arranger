#!/bin/bash
# 在 MacBook Air 上编译「显示器排列」。需要已安装 Xcode。
# Mac mini 上的「点亮屏幕」用 ./build-helper.sh。
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "没有找到 Xcode。请先从 App Store 安装 Xcode，然后再运行这个脚本。"
  exit 1
fi

SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "先跑排列计算的检查…"
xcodebuild test \
  -project DisplayArranger.xcodeproj \
  -scheme DisplayArranger \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
  CODE_SIGNING_ALLOWED=YES

echo "再编译可以安装的版本…"
xcodebuild \
  -project DisplayArranger.xcodeproj \
  -scheme DisplayArranger \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
  CODE_SIGNING_ALLOWED=YES \
  ENABLE_HARDENED_RUNTIME=YES \
  build

APP="build/Build/Products/Release/DisplayArranger.app"
if [[ ! -d "$APP" ]]; then
  echo "没有找到编译好的应用。"
  exit 1
fi

rm -rf dist
mkdir -p dist
ditto "$APP" "dist/显示器排列.app"
codesign --force --sign "$SIGN_IDENTITY" --options runtime \
  --entitlements DisplayArranger/DisplayArranger.entitlements \
  "dist/显示器排列.app"
codesign --verify --verbose=2 "dist/显示器排列.app"
ditto -c -k --keepParent "dist/显示器排列.app" "dist/显示器排列.zip"

echo "完成。"
echo "应用：dist/显示器排列.app"
echo "压缩包：dist/显示器排列.zip"
echo "请把应用拖进「应用程序」文件夹再打开。"
