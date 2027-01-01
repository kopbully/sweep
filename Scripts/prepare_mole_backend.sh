#!/bin/zsh
# 把 tw93/Mole（GPL-3.0）准备成 Sweep 的随包资源。
#
# Mole 保持「独立程序」形态：Sweep 只 exec 这里的 mole 主脚本并读取 stdout JSON，
# 不链接、不内联其代码。为满足 GPL-3.0 的对应源码提供义务，本脚本连同可编译的
# 完整源码（cmd/ internal/ go.mod go.sum）一起放进 Resources/Mole。
#
# 用法：MOLE_SRC=/path/to/Mole Scripts/prepare_mole_backend.sh
set -euo pipefail
cd "$(dirname "$0")/.."

MOLE_SRC="${MOLE_SRC:-/Users/focus/WorkBuddy/2026-11-12-01-27-57/Mole}"
DEST="Sources/Sweep/Resources/Mole"

if [[ ! -x "$MOLE_SRC/mole" || ! -f "$MOLE_SRC/lib/core/common.sh" ]]; then
    print -u2 "找不到 Mole 源码：$MOLE_SRC"
    print -u2 "请用 MOLE_SRC=/path/to/Mole 指定 clone 目录。"
    exit 1
fi

# 1) 编译两个只读 Go 二进制（status / analyze 提供官方 --json 契约）
print "→ 编译 Mole 只读二进制…"
(
    cd "$MOLE_SRC"
    go build -ldflags="-s -w" -o bin/status-go ./cmd/status
    go build -ldflags="-s -w" -o bin/analyze-go ./cmd/analyze
)

# 2) 组装随包资源目录（固定路径，仅清理本脚本自己生成的构建产物）
print "→ 组装 $DEST …"
if [[ -d "$DEST" ]]; then rm -rf "$DEST"; fi
mkdir -p "$DEST/bin"

cp "$MOLE_SRC/mole" "$DEST/mole"
chmod +x "$DEST/mole"
cp "$MOLE_SRC"/bin/*.sh "$DEST/bin/"
cp "$MOLE_SRC/bin/status-go" "$MOLE_SRC/bin/analyze-go" "$DEST/bin/"
chmod +x "$DEST"/bin/*

ditto "$MOLE_SRC/lib" "$DEST/lib"
ditto "$MOLE_SRC/cmd" "$DEST/cmd"
if [[ -d "$MOLE_SRC/internal" ]]; then
    ditto "$MOLE_SRC/internal" "$DEST/internal"
fi
cp "$MOLE_SRC/go.mod" "$MOLE_SRC/go.sum" "$DEST/"
cp "$MOLE_SRC/LICENSE" "$DEST/LICENSE"

# 3) 记录精确版本与对应源码说明
REV="$(git -C "$MOLE_SRC" rev-parse HEAD 2>/dev/null || print unknown)"
VER="$("$MOLE_SRC/mole" --version 2>/dev/null | grep -m1 'Mole version' | awk '{print $3}' || print unknown)"
GOV="$(go version | awk '{print $3}')"
STAMP="$(date '+%Y-%m-%d %H:%M:%S %z')"

cat > "$DEST/SOURCE.txt" <<EOF
Mole — bundled third-party program
==================================

Project      : https://github.com/tw93/Mole
License      : GPL-3.0 (full text in LICENSE)
Version      : ${VER}
Source commit: ${REV}
Prepared     : ${STAMP}
Toolchain    : ${GOV}, CGO_ENABLED=0, arm64

This directory contains the COMPLETE CORRESPONDING SOURCE for the two
binaries shipped here (bin/status-go, bin/analyze-go), plus the shell
entrypoint and libraries that Sweep invokes:

    mole, bin/*.sh, lib/            — shell sources
    cmd/, internal/, go.mod, go.sum — Go sources and dependency manifest
    LICENSE                         — GPL-3.0 full text

The binaries were built from these sources WITHOUT MODIFICATION:

    go build -ldflags="-s -w" -o bin/status-go  ./cmd/status
    go build -ldflags="-s -w" -o bin/analyze-go ./cmd/analyze

To rebuild: install Go (see go.mod for the required toolchain), then run
the two commands above from this directory. Upstream source for the exact
commit is also available at:
    https://github.com/tw93/Mole/tree/${REV}

Integration boundary
--------------------
Sweep is MIT-licensed and does NOT link against, inline, or modify Mole.
It launches the independent "mole" program via Process and reads JSON from
stdout. Only these read-only commands are registered (see
Sources/Sweep/MoleBridge.swift in the Sweep source tree):

    mole --version
    mole status --json
    mole analyze --json <directory>
    mole uninstall --list

No cleaning, uninstalling, purging, or optimization command is exposed.
EOF

print "✅ Mole ${VER} (${REV:0:12}) 已就绪：$(du -sh "$DEST" | awk '{print $1}') → $DEST"
