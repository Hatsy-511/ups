#!/usr/bin/env bash

MUSER_SEL=""
MUSER_NAMES=()

muser_mark(){
  case "$1" in
    active) printf '%b●%b' "$GREEN" "$NC" ;;
    expiring) printf '%b▲%b' "$YELLOW" "$NC" ;;
    *) printf '%b○%b' "$RED" "$NC" ;;
  esac
}

muser_state_color(){
  case "$1" in
    active) printf '%b' "$GREEN" ;;
    expiring) printf '%b' "$YELLOW" ;;
    *) printf '%b' "$RED" ;;
  esac
}

muser_card(){
  local user="$1" state left rp pp dp over=""
  muser_load "$user" || return 1
  muser_probe "$user"
  state=$(muser_state)
  left=$(muser_left_str)
  rp=$(muser_pct "$FP_RAM" "$MUSER_RAM_MB")
  pp=$(muser_pct "$FP_PROCS" "$MUSER_PROCS")
  dp=$(muser_pct "$FP_DISK" "$MUSER_DISK_MB")
  (( dp >= 100 )) && over="!"
  printf ' %s %b%-12s%b %b%s%b %b· %s%b\n' \
    "$(muser_mark "$state")" "$BOLD" "${user:0:12}" "$NC" \
    "$(muser_state_color "$state")" "$state" "$NC" "$DIM" "$left" "$NC"
  printf '   ram %s %3s%%  procs %s/%s\n' \
    "$(ui_bar "$rp" 6)" "$rp" "$FP_PROCS" "$MUSER_PROCS"
  printf '   disk %s%s/%sM · %s online\n' "$over" "$FP_DISK" "$MUSER_DISK_MB" "$FP_SESS"
}

muser_tally(){
  local n a=0 s=0 o=0 st
  for n in "$@"; do
    muser_load "$n" >/dev/null 2>&1 || continue
    st=$(muser_state)
    case "$st" in
      active) a=$((a+1)) ;;
      expiring) s=$((s+1)) ;;
      *) o=$((o+1)) ;;
    esac
  done
  printf '● %s active · ▲ %s soon · ○ %s off' "$a" "$s" "$o"
}

muser_list(){
  ensure_state_dirs
  local -a names=()
  local n
  mapfile -t names < <(muser_names)
  echo -e "${BOLD}◉ users${NC} ${DIM}· ${#names[@]} registered${NC}"
  if (( ${#names[@]} == 0 )); then
    echo "No managed users yet."
    echo "Create one with: ups user add <name>"
    return 0
  fi
  echo
  for n in "${names[@]}"; do
    muser_card "$n" || continue
    echo
  done
  echo -e "${DIM}$(muser_tally "${names[@]}")${NC}"
}

header_muser(){
  local noun="users"
  (( ${#MUSER_NAMES[@]} == 1 )) && noun="user"
  ui_metrics
  UI_TITLE="users"
  UI_RIGHT="${DIM}${#MUSER_NAMES[@]} ${noun}${NC}"
  if (( ${#MUSER_NAMES[@]} > 0 )); then
    UI_HDR=("$(muser_tally "${MUSER_NAMES[@]}")")
  else
    UI_HDR=("${DIM}no users yet, pick 1 to add one${NC}")
  fi
}

header_muser_detail(){
  local rows st left rp pp bw=6
  rows=$(term_rows)
  ui_metrics
  (( UI_CW < 34 )) && bw=4
  muser_load "$MUSER_SEL" >/dev/null 2>&1
  muser_probe "$MUSER_SEL"
  st=$(muser_state)
  left=$(muser_left_str)
  rp=$(muser_pct "$FP_RAM" "$MUSER_RAM_MB")
  pp=$(muser_pct "$FP_PROCS" "$MUSER_PROCS")
  ui_trunc "$MUSER_SEL" $(( UI_PW - 24 ))
  UI_TITLE="$_TR"
  UI_RIGHT="$(muser_mark "$st") ${st}"
  UI_HDR=("${DIM}${left} · login ${MUSER_AUTH}${NC}" "ram $(ui_bar "$rp" "$bw") ${rp}%  procs ${FP_PROCS}/${MUSER_PROCS}")
  if (( rows > 15 )); then
    UI_HDR+=("disk ${FP_DISK}/${MUSER_DISK_MB}M · cpu ${MUSER_CPU}% · ${FP_SESS} online")
  fi
}

muser_menu_label(){
  local n="$1" st
  muser_load "$n" >/dev/null 2>&1 || { printf '%s' "$n"; return 0; }
  st=$(muser_state)
  printf '%-11s %s %s' "${n:0:11}" "$(muser_mark "$st")" "$(muser_left_str)"
}

muser_menu_desc(){
  local n="$1"
  muser_load "$n" >/dev/null 2>&1 || return 0
  muser_probe "$n"
  printf 'ram %s%% · procs %s/%s · disk %sM · %s online' \
    "$(muser_pct "$FP_RAM" "$MUSER_RAM_MB")" "$FP_PROCS" "$MUSER_PROCS" "$FP_DISK" "$FP_SESS"
}

muser_action(){
  printf '\033[H\033[J'
  "$@"
  pause
}

muser_detail_menu(){
  local user="$1"
  local -a labs descs acts
  MUSER_SEL="$user"
  while muser_exists "$user"; do
    muser_load "$user" >/dev/null 2>&1
    labs=("share access card" "extend expiry" "edit limits")
    descs=("Show a connection card and copy it to the clipboard." "Add days or set a new expiry date." "Change RAM, process, CPU, and disk limits.")
    acts=(muser_share muser_extend muser_edit)
    if [[ "$MUSER_LOCKED" == 1 ]]; then
      labs+=("unlock user")
      descs+=("Allow this user to log in again.")
      acts+=(muser_unlock)
    else
      labs+=("lock user")
      descs+=("Block login and end all sessions now.")
      acts+=(muser_lock)
    fi
    labs+=("end sessions" "add ssh key" "full details" "remove user")
    descs+=("Terminate every session and process of this user." "Append another public key to authorized_keys." "Show limits, recent logins, and top processes." "Archive the home directory, then delete the user.")
    acts+=(muser_kick muser_key muser_show muser_remove)
    choose header_muser_detail "${#labs[@]}" labs descs "Back"
    (( CHOICE < 0 )) && return 0
    muser_action "${acts[CHOICE]}" "$user"
  done
}

muser_menu(){
  local i n timer_state
  local -a labs descs
  while true; do
    mapfile -t MUSER_NAMES < <(muser_names)
    timer_state="off"
    [[ -f "${UPS_ETC_DIR}/systemd/system/ups-user-sweep.timer" ]] && timer_state="on"
    labs=("+ add user")
    descs=("Create a restricted non-sudo user with limits and expiry.")
    for n in "${MUSER_NAMES[@]}"; do
      labs+=("$(muser_menu_label "$n")")
      descs+=("$(muser_menu_desc "$n")")
    done
    labs+=("sweep expired" "auto-expire: $timer_state")
    descs+=("End sessions of expired users and list them." "Toggle the daily systemd timer that sweeps expired users.")
    choose header_muser "${#labs[@]}" labs descs "Back"
    (( CHOICE < 0 )) && return 0
    i=$CHOICE
    if (( i == 0 )); then
      muser_action muser_add
    elif (( i <= ${#MUSER_NAMES[@]} )); then
      muser_detail_menu "${MUSER_NAMES[i-1]}"
    elif (( i == ${#MUSER_NAMES[@]} + 1 )); then
      muser_action muser_sweep
    else
      if [[ "$timer_state" == on ]]; then
        muser_action muser_timer off
      else
        muser_action muser_timer on
      fi
    fi
  done
}
