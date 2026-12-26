#!/bin/bash
# 构建 EZuninstall.app
#   ./build.sh                 运行测试并构建到 build/ 与 dist/
#   ./build.sh install         构建并安装到 ~/Applications 后启动
#   ./build.sh install <目录>  构建并安装到指定目录后启动
#   SKIP_TESTS=1 ./build.sh    跳过测试（仅限本地快速迭代）
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME=EZuninstall
BUILD_DIR=build
DIST_DIR=dist
APP="$BUILD_DIR/$APP_NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
ZIP="$DIST_DIR/$APP_NAME-$VERSION.zip"
mkdir -p "$BUILD_DIR" "$DIST_DIR"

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

echo "==> 打包 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/"
cp LICENSE "$APP/Contents/Resources/LICENSE"
cp NOTICE.md "$APP/Contents/Resources/NOTICE.md"
chmod -R u+rwX,go+rX "$APP"
# 某些文件提供程序会在清理后重新附加 FinderInfo；清理后立即签名，失败时重试。
for attempt in 1 2 3; do
  xattr -cr "$APP" 2>/dev/null || true
  if codesign --force --sign - "$APP" 2>"$BUILD_DIR/codesign.err"; then
    break
  fi
  if [[ "$attempt" == "3" ]]; then
    cat "$BUILD_DIR/codesign.err" >&2
    exit 1
  fi
  sleep 0.2
done
codesign --verify --deep --strict "$APP"

rm -f "$ZIP"
ditto --norsrc --noextattr -c -k --keepParent "$APP" "$ZIP"
echo "==> 完成: $APP"
echo "==> 压缩包: $ZIP"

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
