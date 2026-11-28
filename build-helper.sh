#!/bin/bash
# 在 Mac mini 上编译「点亮屏幕」。需要已安装 Xcode。
# 「显示器排列」仍用 ./build.sh，装在 MacBook Air 上。
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "没有找到 Xcode。请先从 App Store 安装 Xcode，然后再运行这个脚本。"
  exit 1
fi

SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "编译 Mac mini 上的「点亮屏幕」…"
xcodebuild \
  -project DisplayArranger.xcodeproj \
  -scheme ScreenLightHelper \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
  CODE_SIGNING_ALLOWED=YES \
  ENABLE_HARDENED_RUNTIME=YES \
  build

APP="build/Build/Products/Release/ScreenLightHelper.app"
if [[ ! -d "$APP" ]]; then
  echo "没有找到编译好的「点亮屏幕」。"
  exit 1
fi

mkdir -p dist
rm -rf "dist/点亮屏幕.app"
ditto "$APP" "dist/点亮屏幕.app"
codesign --force --sign "$SIGN_IDENTITY" --options runtime "dist/点亮屏幕.app"
codesign --verify --verbose=2 "dist/点亮屏幕.app"

echo "完成。"
echo "应用：dist/点亮屏幕.app"
echo "请把这个应用拷到 Mac mini 的「应用程序」，打开一次。"
echo "系统如果问要不要允许接受传入连接，请允许。"
