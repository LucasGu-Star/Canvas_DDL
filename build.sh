#!/bin/bash
# 构建 Canvas_DDL.app：单次编译 → 打包 → ad-hoc 签名
# 不下载任何依赖，不联网（除非 swiftc 需要）
set -e
cd "$(dirname "$0")"

APP=Canvas_DDL
BUILD="$PWD/.build"
APPDIR="$BUILD/$APP.app"
VERSION="1.0"

if [ -e "$APPDIR" ]; then
    /usr/bin/trash "$APPDIR" 2>/dev/null || rm -rf "$APPDIR"
fi
mkdir -p "$APPDIR/Contents/MacOS" "$APPDIR/Contents/Resources"

echo "编译…"
swiftc -O -swift-version 5 \
    Sources/ICSParser.swift \
    Sources/App.swift \
    Sources/Settings.swift \
    Sources/Tasks.swift \
    Sources/Reminders.swift \
    Sources/main.swift \
    -o "$APPDIR/Contents/MacOS/$APP"

if [ -f Assets/AppIcon.icns ]; then
    cp Assets/AppIcon.icns "$APPDIR/Contents/Resources/AppIcon.icns"
fi

# 菜单栏图标（日历模板图，@2x 由系统自动匹配）
cp Assets/MenuBarIcon.png "$APPDIR/Contents/Resources/" 2>/dev/null || true
cp Assets/MenuBarIcon@2x.png "$APPDIR/Contents/Resources/" 2>/dev/null || true

# 新手引导用的两张截图（Canvas → Calendar → Calendar Feed）
cp Assets/guide-calendar-feed.png "$APPDIR/Contents/Resources/" 2>/dev/null || true
cp Assets/guide-copy-link.png "$APPDIR/Contents/Resources/" 2>/dev/null || true

cat > "$APPDIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Canvas_DDL</string>
    <key>CFBundleIdentifier</key><string>local.canvas.ddl</string>
    <key>CFBundleName</key><string>Canvas_DDL</string>
    <key>CFBundleDisplayName</key><string>Canvas_DDL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>Canvas_DDL</string>
    <key>NSRemindersUsageDescription</key><string>用于把 DDL 导入到系统「提醒事项」，方便和系统提醒一起查看。</string>
    <key>NSRemindersFullAccessUsageDescription</key><string>用于把 DDL 导入到系统「提醒事项」，方便和系统提醒一起查看。</string>
</dict>
</plist>
PLIST

codesign --force -s - "$APPDIR"
codesign --verify --strict "$APPDIR"
echo "签名校验通过"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -u "$APPDIR" >/dev/null 2>&1 || true

echo "构建完成：$APPDIR"
