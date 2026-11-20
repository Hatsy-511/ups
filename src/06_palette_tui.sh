#!/usr/bin/env bash

CAT_ICON=()
CAT_TITLE=()
CAT_DESC=()
ITEM_CAT=()
ITEM_CMD=()
ITEM_LABEL=()
ITEM_DESC=()
CHOICE=-1
KEY=""
CUR_CAT=0
TIP=""
ST_RAM_PCT=0
ST_DISK_PCT=0
ST_HOST=""
ST_EXP=""
ST_WS=""

parse_menu(){
  local e a b c d n=-1
  CAT_ICON=()
  CAT_TITLE=()
  CAT_DESC=()
  ITEM_CAT=()
  ITEM_CMD=()
  ITEM_LABEL=()
  ITEM_DESC=()
  for e in "${MENU[@]}"; do
    IFS='|' read -r a b c d <<< "$e"
    if [[ "$a" == "cat" ]]; then
      n=$((n+1))
      CAT_ICON[n]="$b"
      CAT_TITLE[n]="$c"
      CAT_DESC[n]="$d"
    else
      ITEM_CAT+=("$n")
      ITEM_CMD+=("$a")
      ITEM_LABEL+=("$b")
      ITEM_DESC+=("$c")
    fi
  done
}

term_cols(){
  local c="${UPS_COLS:-}"
  [[ -n "$c" ]] || c=$(tput cols 2>/dev/null || echo 40)
  (( c >= 20 )) || c=40
  echo "$c"
}

term_rows(){
  local r="${UPS_ROWS:-}"
  [[ -n "$r" ]] || r=$(tput lines 2>/dev/null || echo 24)
  (( r >= 10 )) || r=14
  echo "$r"
}

wrap(){
  local w=$(( $(term_cols) - 4 ))
  (( w >= 16 )) || w=36
  fold -s -w "$w" | sed 's/^/  /'
}

logo_art(){
  cat <<'EOF'
 _   _  _ __   ___
| | | || '_ \ / __|
| |_| || |_) |\__ \
 \__,_|| .__/ |___/
       |_|
EOF
}

intro(){
  [[ -t 1 && -z "${UPS_NOANIM:-}" && -z "${NO_COLOR:-}" ]] || return 0
  local -a logo
  local -a cols=(51 45 39 33 27)
  local i tag="ur personal shell · mobile vps toolkit"
  mapfile -t logo < <(logo_art)
  tput civis 2>/dev/null || true
  printf '\033[H\033[J\n'
  for i in "${!logo[@]}"; do
    printf '  \033[1;38;5;%sm%s\033[0m\n' "${cols[i]}" "${logo[i]}"
    sleep 0.05
  done
  printf '\n  '
  for ((i=0; i<${#tag}; i++)); do
    printf '%s' "${tag:i:1}"
    sleep 0.015
  done
  printf ' \033[2mv%s\033[0m\n\n  ' "$UPS_VERSION"
  for ((i=0; i<20; i++)); do
    printf '\033[38;5;%sm▰\033[0m' "$((39 + i/4))"
    sleep 0.02
  done
  printf ' \033[2mready\033[0m\n'
  sleep 0.15
  tput cnorm 2>/dev/null || true
}

expiry_countdown_str(){
  [[ -n "${UPS_EXPIRY_DATE:-}" ]] || return 0
  local exp_ts now_ts diff_days
  exp_ts=$(date -d "$UPS_EXPIRY_DATE" +%s 2>/dev/null || echo 0)
  (( exp_ts > 0 )) || return 0
  now_ts=$(date +%s)
  diff_days=$(( (exp_ts - now_ts + 86399) / 86400 ))
  if (( diff_days <= 2 )); then
    echo "exp ${diff_days}d (!backup+wipe)"
  else
    echo "exp ${diff_days}d"
  fi
}

refresh_status(){
  local ip ram disk up exp
  ip=$(hostname -I 2>/dev/null | awk '{print $1}')
  ram=$(free -m 2>/dev/null | awk '/^Mem:/{if ($2>0) printf "%d", $3*100/$2}')
  disk=$(df -P / 2>/dev/null | awk 'NR==2{gsub("%","",$5); print $5}')
  exp="$(expiry_countdown_str)"
  ST_RAM_PCT="${ram:-0}"
  ST_DISK_PCT="${disk:-0}"
  ST_HOST="$(hostname)${ip:+ · $ip}"
  ST_EXP="$exp"
  ST_WS="$(ws_summary_line 2>/dev/null || echo "ws 0")"
  TIP="${TIPS[RANDOM % ${#TIPS[@]}]}"
}

header_main(){
  local rows bw maxr line tipline
  rows=$(term_rows)
  ui_metrics
  bw=6
  (( UI_CW < 34 )) && bw=4
  UI_TABS=0
  UI_TITLE="${CYAN}ups${NC}${BOLD} v${UPS_VERSION}${NC}"
  maxr=$(( UI_PW - ${#UPS_VERSION} - 14 ))
  ui_trunc "$ST_HOST" "$maxr"
  UI_RIGHT="${DIM}${_TR}${NC}"
  UI_HDR=("ram $(ui_bar "$ST_RAM_PCT" "$bw") ${ST_RAM_PCT}%  disk $(ui_bar "$ST_DISK_PCT" "$bw") ${ST_DISK_PCT}%")
  if (( rows > 14 )); then
    line="${ST_WS}${ST_EXP:+ · $ST_EXP}"
    ui_trunc "$line" "$UI_CW"
    UI_HDR+=("${DIM}${_TR}${NC}")
  fi
  UI_TAIL=()
  if (( rows > 16 )); then
    UI_TAIL+=("")
    while IFS= read -r tipline; do
      UI_TAIL+=("${YELLOW}${tipline}${NC}")
    done < <(echo "tip: $TIP" | wrap)
  fi
}

header_cat(){
  local c n=${#CAT_TITLE[@]} tabs=""
  ui_metrics
  UI_TABS=1
  ui_trunc "${CAT_ICON[CUR_CAT]} ${CAT_TITLE[CUR_CAT]}" $(( UI_PW - 13 ))
  UI_TITLE="$_TR"
  UI_RIGHT="${DIM}$((CUR_CAT+1))/${n}${NC}"
  for ((c=0; c<n; c++)); do
    if (( c == CUR_CAT )); then
      tabs+="${BOLD}${CYAN}[${CAT_ICON[c]}]${NC}"
    else
      tabs+=" ${DIM}${CAT_ICON[c]}${NC} "
    fi
  done
  UI_HDR=("$tabs")
  UI_TAIL=()
}

read_key(){
  local k rest=""
  KEY=""
  IFS= read -rsn1 k || return 1
  if [[ "$k" == $'\e' ]]; then
    IFS= read -rsn2 -t 0.05 rest || true
    case "$rest" in
      '[A'|'OA') KEY=up ;;
      '[B'|'OB') KEY=down ;;
      '[C'|'OC') KEY=right ;;
      '[D'|'OD') KEY=left ;;
      *) KEY=esc ;;
    esac
  elif [[ -z "$k" ]]; then
    KEY=enter
  else
    KEY="$k"
  fi
}

show_shortcuts_help(){
  printf '\033[H\033[J'
  echo -e "${BOLD}▸ ups Quick Shortcuts (No Ctrl/Alt Needed)${NC}"
  echo
  echo "  1-9     Select numbered menu item immediately"
  echo "  ↑/↓ j/k Move selection up or down"
  echo "  ←/→ h/l Switch category tab"
  echo "  Enter   Open selected category or run action"
  echo "  /       Open fuzzy command & workspace palette"
  echo "  g       Resume last active workspace (ups go)"
  echo "  n       Create a new workspace (ups new)"
  echo "  ?       Show this keyboard shortcut guide"
  echo "  0 q b   Go back or exit ups"
  pause
}

palette_collect_entries(){
  parse_menu
  local i n f
  for i in "${!ITEM_CMD[@]}"; do
    printf 'cmd:%s | %-28s — %s\n' "${ITEM_CMD[i]}" "${ITEM_LABEL[i]}" "${ITEM_DESC[i]}"
  done
  while IFS= read -r n; do
    [[ -n "$n" ]] && printf 'ws:%s  | Workspace: %s\n' "$n" "$n"
  done < <(ws_list_names)
  for f in "$(real_home)/.gemini/antigravity-cli/skills"/*/SKILL.md "$(real_home)/.claude/skills"/*/SKILL.md; do
    [[ -f "$f" ]] || continue
    n="$(basename "$(dirname "$f")")"
    printf 'skill:%s | Skill: %s\n' "$n" "$n"
  done
}

cmd_palette(){
  local query="${1:-}"
  local -a entries=() matches=()
  mapfile -t entries < <(palette_collect_entries)
  if [[ -z "$query" && -t 0 ]]; then
    if command -v fzf >/dev/null 2>&1 && [[ -z "${UPS_NO_FZF:-}" ]]; then
      local picked
      picked=$(printf '%s\n' "${entries[@]}" | fzf --height=12 --reverse --prompt="ups / > " || true)
      [[ -n "$picked" ]] && palette_execute_line "$picked"
      return 0
    fi
    printf '\033[H\033[J'
    echo -e "${BOLD}▸ Fuzzy Command & Workspace Palette${NC}"
    read -r -p "Search (/): " query || return 0
  fi
  [[ -n "$query" ]] || return 0
  local line pat
  pat=$(printf '%s' "$query" | sed 's/[^A-Za-z0-9_.-]/\\&/g; s/./&.*/g')
  for line in "${entries[@]}"; do
    local key="${line%%|*}"
    if [[ "${key,,}" =~ ${pat,,} ]]; then
      matches+=("$line")
    fi
  done
  if (( ${#matches[@]} == 0 )); then
    for line in "${entries[@]}"; do
      local head="${line%%—*}"
      if [[ "${head,,}" =~ ${pat,,} ]]; then
        matches+=("$line")
      fi
    done
  fi
  if (( ${#matches[@]} == 0 )); then
    for line in "${entries[@]}"; do
      if [[ "${line,,}" =~ ${pat,,} ]]; then
        matches+=("$line")
      fi
    done
  fi
  if (( ${#matches[@]} == 0 )); then
    warn "No matching action or workspace for '$query'."
    pause
    return 1
  fi
  if (( ${#matches[@]} == 1 )) || [[ -n "${1:-}" ]]; then
    palette_execute_line "${matches[0]}"
    return $?
  fi
  echo "Matches for '$query':"
  local idx max_show=8
  (( ${#matches[@]} < max_show )) && max_show=${#matches[@]}
  for ((idx=0; idx<max_show; idx++)); do
    printf ' %2d) %s\n' "$((idx+1))" "${matches[idx]}"
  done
  local sel
  ask "Select match number (or ENTER for 1)" sel "1"
  if [[ "$sel" =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= max_show )); then
    palette_execute_line "${matches[$((sel-1))]}"
  fi
}

palette_execute_line(){
  local line="$1" key target
  key="${line%%|*}"
  key="${key//[[:space:]]/}"
  target="${key#*:}"
  case "$key" in
    cmd:*)
      printf '\033[H\033[J'
      echo -e "${BOLD}▸ Running: $target${NC}\n"
      "cmd_$target"
      pause
      ;;
    ws:*)
      cmd_go "$target"
      ;;
    skill:*)
      echo "Skill: $target"
      pause
      ;;
  esac
}

choose(){
  local header="$1" count="$2" back="${5:-Back}" sel="${6:-0}" i hint line
  local -n _lab="$3"
  local -n _des="$4"
  CHOICE=-1
  NAV=""
  (( sel >= count )) && sel=0
  [[ -n "$G_H" ]] || ui_glyphs
  tput civis 2>/dev/null || true
  while true; do
    local rows tall win avail start_idx end_idx nhdr desc_n tail_n info frame d num
    UI_TITLE=""
    UI_RIGHT=""
    UI_HDR=()
    UI_TAIL=()
    UI_TABS=0
    "$header"
    ui_metrics
    rows=$(term_rows)
    (( rows < 13 )) && UI_HDR=()
    tall=0
    (( rows > 16 )) && tall=1
    nhdr=${#UI_HDR[@]}
    tail_n=${#UI_TAIL[@]}
    desc_n=1
    (( tall )) && desc_n=2
    avail=$(( rows - 1 - 2 - desc_n - 1 - tail_n - 1 ))
    (( nhdr > 0 )) && avail=$(( avail - nhdr - 1 ))
    win=$avail
    (( win > count )) && win=$count
    (( win < 3 )) && win=$(( count < 3 ? count : 3 ))
    start_idx=0
    if (( count > win )); then
      start_idx=$(( sel - win / 2 ))
      (( start_idx < 0 )) && start_idx=0
      (( start_idx + win > count )) && start_idx=$(( count - win ))
    fi
    end_idx=$(( start_idx + win ))
    (( end_idx > count )) && end_idx=$count

    UI_OUT=()
    ui_top "$UI_TITLE" "$UI_RIGHT"
    for line in "${UI_HDR[@]}"; do
      ui_row "$line"
    done
    (( nhdr > 0 )) && ui_sep
    for ((i=start_idx; i<end_idx; i++)); do
      printf -v num '%*d' "${#count}" "$((i+1))"
      if (( i == sel )); then
        ui_item 1 "$num" "${_lab[i]}"
      else
        ui_item 0 "$num" "${_lab[i]}"
      fi
    done
    printf -v num '%*d' "${#count}" 0
    ui_item 0 "$num" "$back"
    info=""
    (( start_idx > 0 )) && info="▲ ${start_idx}"
    if (( end_idx < count )); then
      info="${info:+$info }▼ $(( count - end_idx ))"
    fi
    ui_bottom "$info"
    for line in "${UI_TAIL[@]}"; do
      ui_add "$line"
    done
    if (( tall )); then
      while IFS= read -r d; do
        ui_add "${DIM}${d}${NC}"
      done < <(echo "${_des[sel]}" | wrap | head -n 2)
    else
      ui_trunc "${_des[sel]}" $(( UI_PW - 2 ))
      ui_add "${DIM} ${_TR}${NC}"
    fi
    if (( UI_TABS )); then
      hint="↑↓ move · ←→ tab · Enter select · / search · ? help"
      ui_vlen "$hint"
      (( _VL > UI_PW - 1 )) && hint="↑↓ · ←→ tab · Enter · / find · ?"
      ui_vlen "$hint"
      (( _VL > UI_PW - 1 )) && hint="↑↓ ←→ Enter / ?"
    else
      hint="↑↓ move · Enter select · 1-9 jump · / search · ? help"
      ui_vlen "$hint"
      (( _VL > UI_PW - 1 )) && hint="↑↓ · Enter · 1-9 · / find · ? help"
      ui_vlen "$hint"
      (( _VL > UI_PW - 1 )) && hint="↑↓ · Enter · / · ?"
    fi
    ui_add "${DIM}${hint}${NC}"
    printf -v frame '%s\n' "${UI_OUT[@]}"
    printf '\033[H\033[J%s' "${frame%$'\n'}"
    read_key || break
    case "$KEY" in
      up|k) sel=$(( (sel - 1 + count) % count )) ;;
      down|j) sel=$(( (sel + 1) % count )) ;;
      enter) CHOICE=$sel; break ;;
      0|q|b|esc) CHOICE=-1; break ;;
      left|h)
        if (( UI_TABS )); then
          CHOICE=-2
          NAV=left
          break
        fi
        ;;
      right|l)
        if (( UI_TABS )); then
          CHOICE=-2
          NAV=right
          break
        fi
        ;;
      /)
        tput cnorm 2>/dev/null || true
        cmd_palette
        tput civis 2>/dev/null || true
        ;;
      \?)
        tput cnorm 2>/dev/null || true
        show_shortcuts_help
        tput civis 2>/dev/null || true
        ;;
      g)
        tput cnorm 2>/dev/null || true
        cmd_go "${UPS_LAST_WORKSPACE:-}"
        tput civis 2>/dev/null || true
        ;;
      n)
        tput cnorm 2>/dev/null || true
        cmd_new
        tput civis 2>/dev/null || true
        ;;
      [1-9])
        if (( KEY <= count )); then
          CHOICE=$((KEY-1))
          break
        fi
        ;;
    esac
  done
  tput cnorm 2>/dev/null || true
}

submenu(){
  local i pos=0 ncat=${#CAT_TITLE[@]}
  local -a labs descs idxs
  while true; do
    labs=()
    descs=()
    idxs=()
    for i in "${!ITEM_CMD[@]}"; do
      [[ "${ITEM_CAT[i]}" == "$CUR_CAT" ]] || continue
      idxs+=("$i")
      labs+=("${ITEM_LABEL[i]}")
      descs+=("${ITEM_DESC[i]}")
    done
    choose header_cat "${#labs[@]}" labs descs "Back" "$pos"
    if (( CHOICE == -2 )); then
      if [[ "$NAV" == left ]]; then
        CUR_CAT=$(( (CUR_CAT - 1 + ncat) % ncat ))
      else
        CUR_CAT=$(( (CUR_CAT + 1) % ncat ))
      fi
      pos=0
      continue
    fi
    (( CHOICE < 0 )) && return 0
    pos=$CHOICE
    i="${idxs[CHOICE]}"
    printf '\033[H\033[J'
    echo -e "${BOLD}▸ ${ITEM_LABEL[i]}${NC}"
    echo
    "cmd_${ITEM_CMD[i]}"
    pause
  done
}

menu(){
  parse_menu
  intro
  local c
  local -a labs descs
  while true; do
    refresh_status
    labs=()
    descs=()
    for ((c=0; c<${#CAT_TITLE[@]}; c++)); do
      labs+=("${CAT_ICON[c]}  ${CAT_TITLE[c]}")
      descs+=("${CAT_DESC[c]}")
    done
    choose header_main "${#labs[@]}" labs descs "Exit" "$CUR_CAT"
    if (( CHOICE < 0 )); then
      printf '\033[H\033[J'
      echo -e "${MSG_GOODBYE}"
      exit 0
    fi
    CUR_CAT=$CHOICE
    submenu
  done
}
