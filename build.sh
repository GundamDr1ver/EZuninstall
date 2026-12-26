#!/bin/bash
# 构建 clafteruninstall.app
#   ./build.sh                 构建到 build/
#   ./build.sh install         构建并安装到 ~/Applications 后启动
#   ./build.sh install <目录>  构建并安装到指定目录后启动
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME=clafteruninstall
BUILD_DIR=build
APP="$BUILD_DIR/$APP_NAME.app"
mkdir -p "$BUILD_DIR"

echo "==> swift build"
swift build -c release ${SWIFT_BUILD_FLAGS:-}
BIN_DIR=$(swift build -c release ${SWIFT_BUILD_FLAGS:-} --show-bin-path)

if [ ! -f "$BUILD_DIR/AppIcon.icns" ]; then
  echo "==> 生成图标"
  swiftc -O scripts/make_icon.swift -o "$BUILD_DIR/make_icon"
  "$BUILD_DIR/make_icon" "$BUILD_DIR/icon_1024.png" "$BUILD_DIR/AppIcon.icns"
fi

echo "==> 打包 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/"
chmod -R u+rwX,go+rX "$APP"
xattr -cr "$APP" 2>/dev/null || true
codesign --force --sign - "$APP"
echo "==> 完成: $APP"

if [[ "${1:-}" == "install" ]]; then
  INSTALL_DIR="${2:-$HOME/Applications}"
  mkdir -p "$INSTALL_DIR"
  pkill -x "$APP_NAME" 2>/dev/null || true
  pkill -x CleanB4Uninstall 2>/dev/null || true
  rm -rf "$INSTALL_DIR/$APP_NAME.app"
  cp -R "$APP" "$INSTALL_DIR/"
  chmod -R u+rwX,go+rX "$INSTALL_DIR/$APP_NAME.app"
  xattr -cr "$INSTALL_DIR/$APP_NAME.app" 2>/dev/null || true
  open "$INSTALL_DIR/$APP_NAME.app"
  echo "==> 已安装到 $INSTALL_DIR/$APP_NAME.app"
fi
