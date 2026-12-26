#!/bin/bash
# 构建 EZuninstall.app
#   ./build.sh                 运行测试并构建 dist/EZuninstall-<版本>.zip
#   ./build.sh install         构建并安装到 ~/Applications 后启动
#   ./build.sh install <目录>  构建并安装到指定目录后启动
#   SKIP_TESTS=1 ./build.sh    跳过测试（仅限本地快速迭代）
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME=EZuninstall
BUILD_DIR=build
DIST_DIR=dist
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
ZIP="$DIST_DIR/$APP_NAME-$VERSION.zip"
mkdir -p "$BUILD_DIR" "$DIST_DIR"

# 在系统临时目录中组装并签名，避免云同步服务在 .app 上重新附加 FinderInfo。
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/ezuninstall-package.XXXXXX")"
APP="$STAGE/$APP_NAME.app"
trap 'rm -rf "$STAGE"' EXIT

if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  echo "==> swift test"
  swift test
fi

echo "==> swift build"
swift build -c release ${SWIFT_BUILD_FLAGS:-}
BIN_DIR=$(swift build -c release ${SWIFT_BUILD_FLAGS:-} --show-bin-path)

echo "==> 生成图标"
swiftc -O scripts/make_icon.swift -o "$BUILD_DIR/make_icon"
"$BUILD_DIR/make_icon" "$BUILD_DIR/icon_1024.png" "$BUILD_DIR/AppIcon.icns"

echo "==> 组装 $APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/"
cp LICENSE "$APP/Contents/Resources/LICENSE"
chmod -R u+rwX,go+rX "$APP"
xattr -cr "$APP" 2>/dev/null || true
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

rm -f "$ZIP"
ditto --norsrc --noextattr -c -k --keepParent "$APP" "$ZIP"
echo "==> 压缩包: $ZIP"

# 不在仓库目录里保留已经签名的 .app：部分同步目录会破坏其代码签名。
rm -rf "$BUILD_DIR/$APP_NAME.app"

if [[ "${1:-}" == "install" ]]; then
  INSTALL_DIR="${2:-$HOME/Applications}"
  mkdir -p "$INSTALL_DIR"
  # 旧版两个项目可能仍在后台运行；安装新版时先让它们退出，避免重复弹窗。
  pkill -x "$APP_NAME" 2>/dev/null || true
  pkill -x clafteruninstall 2>/dev/null || true
  pkill -x SpotlightUninstall 2>/dev/null || true
  rm -rf "$INSTALL_DIR/$APP_NAME.app"
  cp -R "$APP" "$INSTALL_DIR/"
  chmod -R u+rwX,go+rX "$INSTALL_DIR/$APP_NAME.app"
  xattr -cr "$INSTALL_DIR/$APP_NAME.app" 2>/dev/null || true
  open "$INSTALL_DIR/$APP_NAME.app"
  echo "==> 已安装到 $INSTALL_DIR/$APP_NAME.app"
fi
