#!/usr/bin/env bash

say(){ echo -e "${CYAN}$*${NC}"; }
ok(){ echo -e "✓ ${GREEN}$*${NC}"; }
warn(){ echo -e "! ${YELLOW}$*${NC}"; }
err(){ echo -e "✗ ${RED}$*${NC}" >&2; }

confirm(){
  local prompt="$1" ans
  if (( UPS_YES == 1 )); then
    return 0
  fi
  read -r -p "$prompt ${MSG_CONFIRM_DEFAULT_NO}: " ans || return 1
  [[ "${ans,,}" == y || "${ans,,}" == yes ]]
}

ask(){
  local prompt="$1" varname="$2" def="${3:-}" ans=""
  if (( UPS_YES == 1 )); then
    printf -v "$varname" '%s' "$def"
    return 0
  fi
  read -r -p "${prompt}${def:+ [$def]}: " ans || ans=""
  printf -v "$varname" '%s' "${ans:-$def}"
}

pause(){
  [[ -t 0 && -z "${UPS_NOPAUSE:-}" ]] || return 0
  echo
  read -r -p "${MSG_PRESS_ENTER}" _ || exit 0
}

need_root(){
  if [[ $EUID -eq 0 || -n "${UPS_TEST_ROOT:-}" ]]; then
    return 0
  fi
  err "${MSG_NEED_ROOT}"
  return 1
}

real_user(){
  if [[ -n "${UPS_TEST_USER:-}" ]]; then
    echo "$UPS_TEST_USER"
  elif [[ -n "${SUDO_USER:-}" ]]; then
    echo "$SUDO_USER"
  else
    id -un
  fi
}

real_home(){
  if [[ -n "${UPS_TEST_HOME:-}" ]]; then
    echo "$UPS_TEST_HOME"
    return 0
  fi
  local u
  u="$(real_user)"
  getent passwd "$u" 2>/dev/null | cut -d: -f6 || echo "${HOME:-/root}"
}

runas(){
  local u
  u="$(real_user)"
  if [[ "$u" != root && $EUID -eq 0 && -z "${UPS_TEST_MODE:-}" ]]; then
    sudo -u "$u" "$@"
  else
    "$@"
  fi
}

ensure_state_dirs(){
  mkdir -p "$UPS_STATE_DIR" "$UPS_JOURNAL_DIR" "$UPS_WS_DIR" "$UPS_APPS_DIR" "$UPS_USERS_DIR" 2>/dev/null || true
  mkdir -p "$(dirname "$UPS_LOG")" 2>/dev/null || true
}

save_ups_conf_kv(){
  local key="$1" val="$2"
  ensure_state_dirs
  mkdir -p "$(dirname "$UPS_CONF_FILE")" 2>/dev/null || true
  touch "$UPS_CONF_FILE" 2>/dev/null || return 1
  if grep -qE "^${key}=" "$UPS_CONF_FILE" 2>/dev/null; then
    local tmp
    tmp=$(mktemp)
    awk -v k="$key" -v v="$val" 'BEGIN{FS=OFS="="} $1==k {$0=k"=\""v"\""} {print}' "$UPS_CONF_FILE" > "$tmp"
    mv "$tmp" "$UPS_CONF_FILE"
  else
    printf '%s="%s"\n' "$key" "$val" >> "$UPS_CONF_FILE"
  fi
}

redact_secrets(){
  sed -E \
    -e 's/(ghp_[A-Za-z0-9]{20,})/[REDACTED_GH_TOKEN]/g' \
    -e 's/(sk-[A-Za-z0-9_-]{20,})/[REDACTED_API_KEY]/g' \
    -e 's/(AIza[0-9A-Za-z_-]{30,})/[REDACTED_GOOGLE_KEY]/g' \
    -e 's/([Pp]assword|[Tt]oken|[Ss]ecret|[Kk]ey)(=[[:space:]]*|: )([^[:space:]"'\'']+)/\1\2[REDACTED]/g'
}

log_msg(){
  ensure_state_dirs
  printf '=== %s %s\n' "$(date '+%F %T')" "$*" | redact_secrets >> "$UPS_LOG" 2>/dev/null || true
}

journal_record(){
  local action="$1" target="$2" backup_path="${3:-}" undo_cmd="${4:-}"
  ensure_state_dirs
  local id ts file
  ts=$(date '+%Y%m%d-%H%M%S')
  id="${ts}-$$-${RANDOM}"
  file="${UPS_JOURNAL_DIR}/${id}.entry"
  {
    printf 'ID=%q\n' "$id"
    printf 'TIMESTAMP=%q\n' "$(date -Iseconds)"
    printf 'ACTION=%q\n' "$action"
    printf 'TARGET=%q\n' "$target"
    printf 'BACKUP=%q\n' "$backup_path"
    printf 'UNDO_CMD=%q\n' "$undo_cmd"
  } > "$file"
  log_msg "JOURNAL RECORD: id=$id action=$action target=$target"
}

backup_file_for_undo(){
  local target="$1" action="${2:-modify-file}"
  ensure_state_dirs
  local bdir="${UPS_JOURNAL_DIR}/backups"
  mkdir -p "$bdir"
  local ts bfile
  ts=$(date '+%Y%m%d-%H%M%S')
  if [[ -f "$target" ]]; then
    bfile="${bdir}/$(basename "$target").${ts}.$$.bak"
    cp -p "$target" "$bfile"
    journal_record "$action" "$target" "$bfile" "cp -p '$bfile' '$target'"
  else
    journal_record "$action" "$target" "" "rm -f '$target'"
  fi
}

run_cmd(){
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} $*"
    return 0
  fi
  "$@"
}

spin(){
  local label="$1" log pid rc start i=0 cancelled=0
  shift
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} [$label] $*"
    return 0
  fi
  local -a fr=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  [[ "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" =~ [Uu][Tt][Ff]-?8 ]] || fr=('-' '\' '|' '/')
  log=$(mktemp)
  start=$SECONDS
  "$@" >"$log" 2>&1 </dev/null &
  pid=$!
  trap 'cancelled=1; kill "$pid" 2>/dev/null' INT
  if [[ -t 1 && -z "${UPS_NOANIM:-}" ]]; then
    tput civis 2>/dev/null || true
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r\033[K %s %s %b(%ss)%b' "${fr[i % ${#fr[@]}]}" "$label" "$YELLOW" "$((SECONDS-start))" "$NC"
      i=$((i+1))
      sleep 0.1
    done
    tput cnorm 2>/dev/null || true
    printf '\r\033[K'
  else
    echo "... $label"
  fi
  wait "$pid"
  rc=$?
  trap 'echo; warn "${MSG_CANCELLED}"' INT
  ensure_state_dirs
  {
    echo "=== $(date '+%F %T') $label (rc=$rc)"
    redact_secrets < "$log"
  } >> "$UPS_LOG" 2>/dev/null || true
  if (( cancelled )); then
    warn "$label — cancelled."
    rc=130
  elif (( rc == 0 )); then
    ok "$label ($((SECONDS-start))s)"
  else
    err "$label — failed (exit code $rc). Last 15 lines:"
    tail -n 15 "$log" | redact_secrets >&2
    echo "Full log: $UPS_LOG" >&2
  fi
  rm -f "$log"
  return "$rc"
}

apt_up(){
  spin "Updating apt package lists" apt-get update -y
}

apt_in(){
  local label
  if (( $# > 3 )); then
    label="Installing $# packages"
  else
    label="Installing: $*"
  fi
  spin "$label" apt-get install -y -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef "$@"
}

check_os(){
  local osf="${UPS_OS_RELEASE:-${UPS_ETC_DIR}/os-release}"
  [[ -f "$osf" ]] && . "$osf" 2>/dev/null || return 0
  [[ "${ID:-}" == ubuntu ]] || warn "Designed for Ubuntu; detected: ${PRETTY_NAME:-unknown}"
  [[ "${VERSION_ID:-}" == 22.04 || "${VERSION_ID:-}" == 24.04 ]] || warn "Tested on Ubuntu 22.04 and 24.04 (detected ${VERSION_ID:-unknown})."
}

read_pass(){
  local varname="$1" user="$2" p1 p2
  if [[ -n "${UPS_TEST_PASS:-}" ]]; then
    printf -v "$varname" '%s' "$UPS_TEST_PASS"
    return 0
  fi
  while true; do
    read -r -s -p "Password for $user: " p1 || return 1
    echo
    read -r -s -p "Confirm password: " p2 || return 1
    echo
    [[ -n "$p1" && "$p1" == "$p2" ]] && break
    err "Passwords do not match or are empty. Please try again (Ctrl+C to cancel)."
  done
  printf -v "$varname" '%s' "$p1"
}

backup_dir(){
  local d
  d="$(real_home)/backups"
  mkdir -p "$d"
  chown "$(real_user):" "$d" 2>/dev/null || true
  chmod 700 "$d" 2>/dev/null || true
  echo "$d"
}
