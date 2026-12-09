#!/usr/bin/env bash
# Claude Code statusLine: stdin に渡されるセッション JSON + git / worktree / fvm / 利用枠を表示する
input=$(cat)

j() { jq -r "$1 // empty" <<<"$input" 2>/dev/null; }

# 色
R=$'\e[0m'; DIM=$'\e[2m'; B=$'\e[1m'
C=$'\e[36m'; G=$'\e[32m'; Y=$'\e[33m'; M=$'\e[35m'; RED=$'\e[31m'; BL=$'\e[34m'
SEP=" ${DIM}│${R} "

# --- セッション情報 ---
model=$(j '.model.display_name'); [ -z "$model" ] && model=$(j '.model.id')
version=$(j '.version')
style=$(j '.output_style.name')
session=$(j '.session_id'); session=${session:0:8}
cur=$(j '.workspace.current_dir'); [ -z "$cur" ] && cur=$(j '.cwd')
proj=$(j '.workspace.project_dir')

cost=$(j '.cost.total_cost_usd')
dur_ms=$(j '.cost.total_duration_ms')
api_ms=$(j '.cost.total_api_duration_ms')
added=$(j '.cost.total_lines_added')
removed=$(j '.cost.total_lines_removed')
exceeds=$(j '.exceeds_200k_tokens')

fmt_dur() { # ms -> 1h02m / 12m30s / 45s
  local s=$(( ${1:-0} / 1000 ))
  if (( s >= 3600 )); then printf '%dh%02dm' $((s/3600)) $((s%3600/60))
  elif (( s >= 60 )); then printf '%dm%02ds' $((s/60)) $((s%60))
  else printf '%ds' "$s"; fi
}

# --- コンテキスト使用率 ---
ctx_pct=$(j '.context_window.used_percentage')
if [ -z "$ctx_pct" ]; then
  size=$(j '.context_window.context_window_size')
  used=$(jq -r '.context_window.current_usage // empty
    | ((.input_tokens//0)+(.cache_read_input_tokens//0)+(.cache_creation_input_tokens//0))' <<<"$input" 2>/dev/null)
  [ -z "$size" ] && size=200000
  [ -n "$used" ] && [ "$used" -gt 0 ] 2>/dev/null && ctx_pct=$(( used * 100 / size ))
fi
ctx_pct=${ctx_pct%.*}

# --- 利用枠（rate_limits）: 残量 % と、枠切れ時は再開までの時間 ---
now_s=$(date +%s)
rl_part() { # $1=キー(five_hour/seven_day) $2=ラベル $3=時刻の date 書式
  local used resets left rc
  used=$(j ".rate_limits.$1.used_percentage"); used=${used%.*}
  [ -z "$used" ] && return
  resets=$(j ".rate_limits.$1.resets_at"); resets=${resets%.*}
  left=$(( 100 - used )); (( left < 0 )) && left=0
  if (( left == 0 )); then
    if [ -n "$resets" ] && (( resets > now_s )); then
      printf '%s' "$2 ${RED}${B}枠切れ${R}${RED} 再開まで $(fmt_dur $(( (resets - now_s) * 1000 ))) ($(date -r "$resets" "$3" 2>/dev/null || date -d "@$resets" "$3"))${R}"
    else
      printf '%s' "$2 ${RED}${B}枠切れ${R}"
    fi
    return
  fi
  if (( left <= 20 )); then rc=$RED; elif (( left <= 50 )); then rc=$Y; else rc=$G; fi
  printf '%s' "$2 残${rc}${left}%${R}"
  if [ -n "$resets" ] && (( resets > now_s )); then
    printf '%s' " ${DIM}⏳$(date -r "$resets" "$3" 2>/dev/null || date -d "@$resets" "$3")${R}"
  fi
}
rl5=$(rl_part five_hour 5h '+%H:%M')
rl7=$(rl_part seven_day 7d '+%m/%d %H:%M')

# --- git / worktree ---
git_part=""
if [ -n "$cur" ] && git -C "$cur" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git -C "$cur" symbolic-ref --short HEAD 2>/dev/null || git -C "$cur" rev-parse --short HEAD 2>/dev/null)
  ab=""
  if counts=$(git -C "$cur" rev-list --left-right --count '@{upstream}...HEAD' 2>/dev/null); then
    behind=${counts%%[[:space:]]*}; ahead=${counts##*[[:space:]]}
    (( ahead > 0 )) && ab+=" ${G}↑${ahead}${R}"
    (( behind > 0 )) && ab+=" ${RED}↓${behind}${R}"
  fi
  git_part=" ${M}${branch}${R}${ab}"
fi
wt=""
case "$cur" in
  */.claude/worktrees/*) wt=${cur#*/.claude/worktrees/}; wt=${wt%%/*} ;;
esac

# --- fvm Flutter バージョン ---
flutter_v=""
root=${proj:-$cur}
if [ -f "$root/.fvmrc" ]; then
  flutter_v=$(jq -r '.flutter // empty' "$root/.fvmrc" 2>/dev/null)
elif [ -f "$root/.fvm/fvm_config.json" ]; then
  flutter_v=$(jq -r '.flutterSdkVersion // .flutter // empty' "$root/.fvm/fvm_config.json" 2>/dev/null)
fi

# --- 1 行目: モデル / 場所 / git ---
line1="${B}${C}${model:-?}${R}"
[ -n "$style" ] && [ "$style" != "default" ] && line1+=" ${DIM}(${style})${R}"
line1+="${SEP}${BL}${cur/#$HOME/~}${R}${git_part}"
[ -n "$wt" ] && line1+="${SEP}${Y}wt:${wt}${R}"
[ -n "$flutter_v" ] && line1+="${SEP}${C}Flutter ${flutter_v}${R}"

# --- 2 行目: コスト / 時間 / 変更量 / コンテキスト / メタ ---
line2=""
if [ -n "$ctx_pct" ]; then
  (( ctx_pct > 100 )) && ctx_pct=100
  if (( ctx_pct >= 80 )); then cc=$RED; elif (( ctx_pct >= 50 )); then cc=$Y; else cc=$G; fi
  width=20; filled=$(( (ctx_pct * width + 50) / 100 ))
  bar=""; for ((i=0; i<width; i++)); do (( i < filled )) && bar+="█" || bar+="░"; done
  line2+="ctx ${cc}${bar} ${ctx_pct}%${R}"
fi
[ -n "$rl5" ] && line2+="${SEP}${rl5}"
[ -n "$rl7" ] && line2+="${SEP}${rl7}"
[ -n "$dur_ms" ] && line2+="${SEP}⏱ $(fmt_dur "$dur_ms")"
[ -n "$api_ms" ] && line2+=" ${DIM}(api $(fmt_dur "$api_ms"))${R}"
[ -n "$version" ] && line2+="${SEP}${DIM}v${version}${R}"
[ -n "$session" ] && line2+=" ${DIM}#${session}${R}"
line2=${line2#"$SEP"}

printf '%s\n' "$line1"
[ -n "$line2" ] && printf '%s\n' "$line2"
