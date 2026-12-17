#!/bin/bash
# 构建 FinderCut.app
# 用法：./build.sh [安装目录，默认 ~/Applications]
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SRC_DIR/build"
APP_NAME="FinderCut"
APP="$BUILD_DIR/$APP_NAME.app"
INSTALL_DIR="${1:-$HOME/Applications}"

echo "==> 清理旧产物"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 Swift"
swiftc -O "$SRC_DIR/main.swift" "$SRC_DIR/Engine.swift" "$SRC_DIR/UnitTests.swift" "$SRC_DIR/E2ETests.swift" \
  -o "$APP/Contents/MacOS/$APP_NAME" \
  -framework Cocoa -framework ApplicationServices

echo "==> 写入 Info.plist"
cp "$SRC_DIR/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 拷贝图标资源"
cp "$SRC_DIR/assets/FinderCut.icns" "$APP/Contents/Resources/FinderCut.icns"
cp "$SRC_DIR/assets/MenuBarIconTemplate.png" "$APP/Contents/Resources/MenuBarIconTemplate.png"
cp "$SRC_DIR/assets/MenuBarIconTemplate@2x.png" "$APP/Contents/Resources/MenuBarIconTemplate@2x.png"

echo "==> 临时签名（ad-hoc）"
codesign --force --sign - --timestamp=none "$APP"

echo "==> 安装到 $INSTALL_DIR"
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$APP" "$INSTALL_DIR/$APP_NAME.app"

echo "完成：$INSTALL_DIR/$APP_NAME.app"