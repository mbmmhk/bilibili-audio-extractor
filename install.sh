#!/bin/bash
# Songline 一键安装 / 更新（Apple Silicon 的 Mac）：
#
#   curl -fsSL https://raw.githubusercontent.com/mbmmhk/bilibili-audio-extractor/master/install.sh | bash
#
# 下载最新的 Songline.app（master 每次更新都会自动打包），装进「应用程序」并打开。
# 再运行一次就是更新。识别记录在 ~/.songline，更新不会动它。不需要管理员密码。
set -euo pipefail

REPO="mbmmhk/bilibili-audio-extractor"
DMG_URL="${SONGLINE_DMG_URL:-https://github.com/$REPO/releases/download/mac-latest/Songline.dmg}"
BUNDLE_ID="app.songline.mac"

say() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m错误：\033[0m%s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] ||
  die "Songline 只支持 Apple Silicon（M 系列芯片）的 Mac。"
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || die "Songline 需要 macOS 14 或更新的系统。"

# 1. 下载 .dmg。有些网络连 GitHub 不稳定：多试几次，下载完整了才继续。
WORK="$(mktemp -d)"
MOUNT="$WORK/mnt"
cleanup() {
  hdiutil detach -quiet "$MOUNT" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
say "下载 Songline…"
curl -fL --progress-bar --retry 5 --retry-delay 2 --retry-all-errors -o "$WORK/Songline.dmg" "$DMG_URL" ||
  die "下载失败（多半是网络问题），请稍后重新运行。"
mkdir -p "$MOUNT"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$WORK/Songline.dmg" ||
  die "安装包不完整，请重新运行。"
[ -d "$MOUNT/Songline.app" ] || die "安装包里没有 Songline.app。"

# 2. 装进「应用程序」；没有权限就装到自己的「应用程序」文件夹。
DEST="${SONGLINE_APP_DIR:-/Applications}"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
RUNNING="$DEST/Songline.app/Contents/MacOS/Songline"
if pgrep -qf "$RUNNING"; then
  say "先退出正在运行的 Songline…"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do pgrep -qf "$RUNNING" || break; sleep 0.5; done
fi
say "安装到 $DEST…"
rm -rf "$DEST/Songline.app.new"
cp -R "$MOUNT/Songline.app" "$DEST/Songline.app.new"
rm -rf "$DEST/Songline.app"
mv "$DEST/Songline.app.new" "$DEST/Songline.app"

# 3. 以前装过网页版的话，清理掉（识别记录在 ~/.songline，会保留，App 里能直接看到）。
OLD_HOME="${SONGLINE_HOME:-$HOME/Songline}"
if [ -d "$OLD_HOME/app" ] || [ -f "$HOME/Desktop/Songline.command" ]; then
  say "清理旧的网页版…"
  rm -rf "$OLD_HOME/app" "$OLD_HOME/venv"
  rmdir "$OLD_HOME" 2>/dev/null || true
  rm -f "$HOME/Desktop/Songline.command"
fi

say "安装完成！以后在「启动台」或「应用程序」里打开 Songline。"
echo "    第一次打开会自动准备环境，并下载语音模型（约 1.6 GB），窗口里有进度。"
echo "    想更新到最新版，重新运行这条安装命令即可。"
if [ -z "${SONGLINE_NO_START:-}" ]; then
  open "$DEST/Songline.app"
fi
