#!/bin/zsh
# Build Sweep.app bundle（默认用本地固定证书签名，见 Scripts/setup_signing.sh）
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/clang-cache"
BUILD_LOG="$(mktemp)"
# 通用二进制：arm64 + x86_64，一个包同时支持 Apple Silicon 与 Intel。
# 优先走 SwiftPM 多架构构建；仅有命令行工具（缺 XCBuild）时，
# 回退为「原生 arm64 构建 + swiftc 交叉编译 x86_64 + lipo 合并」。
SWIFT_FLAGS=(-O)
[ "$CONFIG" != "release" ] && SWIFT_FLAGS=(-Onone -g)
if swift build --disable-sandbox --cache-path .build/cache -c "$CONFIG" \
    --arch arm64 --arch x86_64 >"$BUILD_LOG" 2>&1; then
    BINARY=".build/apple/Products/${CONFIG}/Sweep"
else
    tail -3 "$BUILD_LOG" | sed 's/^/  swift build 多架构: /'
    if ! swift build --disable-sandbox --cache-path .build/cache -c "$CONFIG" >>"$BUILD_LOG" 2>&1; then
        tail -40 "$BUILD_LOG" >&2
        exit 1
    fi
    mkdir -p .build/x86_64 .build/universal
    SDK="$(xcrun -sdk macosx --show-sdk-path)"
    if ! swiftc "${SWIFT_FLAGS[@]}" -parse-as-library \
        -target "x86_64-apple-macosx13.0" -sdk "$SDK" \
        -module-cache-path .build/clang-cache-x86 \
        Sources/Sweep/*.swift -o .build/x86_64/Sweep 2>"$BUILD_LOG"; then
        tail -40 "$BUILD_LOG" >&2
        exit 1
    fi
    lipo -create ".build/${CONFIG}/Sweep" .build/x86_64/Sweep -output .build/universal/Sweep
    BINARY=".build/universal/Sweep"
fi
tail -5 "$BUILD_LOG" | grep -v "warning" || true
rm -f "$BUILD_LOG"

if ! lipo -archs "$BINARY" 2>/dev/null | grep -q x86_64; then
    echo "❌ 构建产物缺少 x86_64（Intel）切片：$BINARY" >&2
    exit 1
fi
if ! lipo -archs "$BINARY" 2>/dev/null | grep -q arm64; then
    echo "❌ 构建产物缺少 arm64（Apple Silicon）切片：$BINARY" >&2
    exit 1
fi
# 全机只保留一个 Sweep.app：直接产出到安装位置。
# 源码树 / .build 里再出现同 Bundle ID 的副本，会让「打开方式」列出两个图标。
APP="/Applications/Sweep.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# 历史遗留副本：先注销系统注册，再移入废纸篓（可恢复，不永久删除）
for stale in "$PWD/Sweep.app" "$PWD/.build/diag/Sweep.app" "$PWD/.build/release-fresh/Sweep.app" "$HOME/.Trash/Sweep.app"; do
    if [ -d "$stale" ]; then
        "$LSREGISTER" -u "$stale" >/dev/null 2>&1 || true
        dest="$HOME/.Trash/Sweep-stale-$(basename "$(dirname "$stale")")-$(date +%Y%m%d-%H%M%S).app"
        mv "$stale" "$dest"
        echo "🧹 旧副本移入废纸篓：$stale → $dest"
    fi
done

# 版本号跟随 README 最新变更条目，避免每次发版忘记同步 Info.plist
VERSION="$(grep -m1 -oE '^## [0-9]+\.[0-9]+\.[0-9]+' README.md 2>/dev/null | awk '{print $2}' || true)"
VERSION="${VERSION:-0.7.5}"

# Mole 独立后端必须在打包前准备好；缺失时直接失败，不出功能不全的包。
if [ ! -x "Sources/Sweep/Resources/Mole/mole" ]; then
    echo "❌ 缺少 Mole 后端，请先运行：Scripts/prepare_mole_backend.sh" >&2
    exit 1
fi

# 旧安装版先注销注册再移入废纸篓并改名，避免它继续以 Sweep.app 出现在「打开方式」。
# 这里不能用 rm -rf：本机 rm 被沙盒代理成「移入废纸篓」，会留下同名 .app 的注册项。
if [ -d "$APP" ]; then
    "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
    PREV="$HOME/.Trash/Sweep-previous-$(date +%Y%m%d-%H%M%S).app"
    mv "$APP" "$PREV"
    "$LSREGISTER" -u "$PREV" >/dev/null 2>&1 || true
    echo "🗑 上一版移入废纸篓：$PREV"
fi
mkdir -p "$APP/Contents/MacOS"
cp "$BINARY" "$APP/Contents/MacOS/Sweep"
mkdir -p "$APP/Contents/Resources"
ditto "Sources/Sweep/Resources/BlackHole" "$APP/Contents/Resources/BlackHole"
ditto "Sources/Sweep/Resources/ThirdParty" "$APP/Contents/Resources/ThirdParty"
# GPL-3.0 独立程序：整目录随包（含可执行入口、完整对应源码与许可证）
ditto "Sources/Sweep/Resources/Mole" "$APP/Contents/Resources/Mole"
chmod +x "$APP/Contents/Resources/Mole/mole" "$APP/Contents/Resources/Mole/bin/"*
[ -f "Sources/Sweep/Resources/AppIcon.icns" ] && cp "Sources/Sweep/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Sweep</string>
    <key>CFBundleDisplayName</key>
    <string>Sweep</string>
    <key>CFBundleIdentifier</key>
    <string>com.sweep.macos</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>Sweep</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Sweep: MIT. Bundled Mole: GPL-3.0, an independent program — see Resources/Mole/LICENSE and SOURCE.txt.</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Sweep 需要读取桌面以统计大文件与重复文件；只在你打开的模块里使用，不上传任何内容。</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Sweep 需要读取文稿以统计大文件与重复文件；只在你打开的模块里使用，不上传任何内容。</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Sweep 需要读取下载目录以找出安装包与重复文件；只在你打开的模块里使用，不上传任何内容。</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>Sweep 仅在你选择外接磁盘做空间分析时读取该磁盘。</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>少数维护动作（刷新 DNS、修剪系统日志）需要提权执行一条命令；点击后系统会请求一次密码。</string>
</dict>
</plist>
PLIST

# 稳定签名：固定证书让 TCC 授权可跨重打包复用；没有证书时退回 ad-hoc。
if security find-identity -p codesigning -v 2>/dev/null | grep -q "Sweep Local Signing"; then
    codesign --force --sign "Sweep Local Signing" --identifier com.sweep.macos "$APP"
    echo "🔏 签名身份：Sweep Local Signing"
else
    codesign --force --sign - "$APP"
    echo "🔏 签名身份：ad-hoc（运行 Scripts/setup_signing.sh 可改用固定证书）"
fi

# 交付前自检：版本号、二进制哈希、系统里唯一的应用路径
BUILT_VERSION="$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || true)"
if [ "$BUILT_VERSION" != "$VERSION" ]; then
    echo "❌ 版本号不一致：期望 $VERSION，实际 $BUILT_VERSION" >&2
    exit 1
fi
"$LSREGISTER" -R "$APP" >/dev/null 2>&1 || true
REGISTERED="$("$LSREGISTER" -dump 2>/dev/null | grep 'path:.*/Sweep.app' | sed 's/.*path: *//; s/ (0x[0-9a-f]*)$//' | sort -u)"
echo "🧾 版本：$BUILT_VERSION"
echo "🧠 架构：$(lipo -archs "$APP/Contents/MacOS/Sweep")"
echo "🔐 SHA256: $(shasum -a 256 "$APP/Contents/MacOS/Sweep" | awk '{print $1}')"
echo "📍 系统注册路径：$(echo "$REGISTERED" | tr '\n' ' ')"
echo "✅ Built $APP — 双击运行，或: open $APP"
