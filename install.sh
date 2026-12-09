#!/usr/bin/env bash
# Dev Containers がコンテナを作るたびに実行する。Claude Code のステータスラインを設定する
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
if ! command -v jq >/dev/null; then
  if command -v apt-get >/dev/null; then sudo apt-get update && sudo apt-get install -y jq
  elif command -v apk >/dev/null; then sudo apk add jq
  fi
fi
cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
mkdir -p "$cfg"
ln -sf "$here/claude/statusline.sh" "$cfg/statusline.sh"
f="$cfg/settings.json"
[ -f "$f" ] || echo '{}' > "$f"
jq --arg c "bash $cfg/statusline.sh" '.statusLine = {type: "command", command: $c, padding: 0}' "$f" > "$f.tmp"
mv "$f.tmp" "$f"
