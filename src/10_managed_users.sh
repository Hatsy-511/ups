#!/usr/bin/env bash

MUSER_DEFAULT_RAM_MB=1536
MUSER_DEFAULT_PROCS=120
MUSER_DEFAULT_CPU=150
MUSER_DEFAULT_DISK_MB=4096
MUSER_DEFAULT_DAYS=7
MUSER_GRACE_DAYS="${UPS_MUSER_GRACE_DAYS:-7}"
MUSER_MARK_BEGIN='# >>> ups user >>>'
MUSER_MARK_END='# <<< ups user <<<'
MUSER_KEY_RE='^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) [A-Za-z0-9+/=]+( [[:print:]]*)?$'
FP_RAM=0
FP_PROCS=0
FP_SESS=0
FP_DISK=0

muser_home_root(){
  if [[ -n "${UPS_HOME_DIR:-}" ]]; then
    echo "$UPS_HOME_DIR"
  elif [[ -n "${UPS_TEST_MODE:-}" ]]; then
    echo "${UPS_STATE_DIR}/homes"
  else
    echo /home
  fi
}

muser_home(){
  local h=""
  h=$(getent passwd "$1" 2>/dev/null | cut -d: -f6)
  echo "${h:-$(muser_home_root)/$1}"
}

muser_uid(){
  local u=""
  u=$(id -u "$1" 2>/dev/null) || u=""
  if [[ -z "$u" && -n "${UPS_TEST_MODE:-}" ]]; then
    u=$(( 2000 + $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 5000 ))
  fi
  [[ -n "$u" ]] || return 1
  echo "$u"
}

muser_file(){ echo "${UPS_USERS_DIR}/$1.user"; }

muser_valid_name(){ [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$1" != root ]]; }

muser_exists(){ muser_valid_name "$1" && [[ -f "$(muser_file "$1")" ]]; }

muser_names(){
  local f
  for f in "${UPS_USERS_DIR}"/*.user; do
    [[ -f "$f" ]] || continue
    basename "$f" .user
  done
}

muser_reset(){
  MUSER_USER=""
  MUSER_UID=""
  MUSER_EXP=""
  MUSER_RAM_MB="$MUSER_DEFAULT_RAM_MB"
  MUSER_PROCS="$MUSER_DEFAULT_PROCS"
  MUSER_CPU="$MUSER_DEFAULT_CPU"
  MUSER_DISK_MB="$MUSER_DEFAULT_DISK_MB"
  MUSER_AUTH="password"
  MUSER_CREATED=""
  MUSER_LOCKED=0
}

muser_load(){
  local u="${1:-}"
  if ! muser_valid_name "$u"; then
    err "Invalid user name: '$u'."
    return 1
  fi
  if ! muser_exists "$u"; then
    err "'$u' is not a ups-managed user."
    return 1
  fi
  muser_reset
  . "$(muser_file "$u")"
  MUSER_USER="$u"
}

muser_save(){
  ensure_state_dirs
  local f
  f="$(muser_file "$MUSER_USER")"
  {
    printf 'MUSER_USER=%q\n' "$MUSER_USER"
    printf 'MUSER_UID=%q\n' "$MUSER_UID"
    printf 'MUSER_EXP=%q\n' "$MUSER_EXP"
    printf 'MUSER_RAM_MB=%q\n' "$MUSER_RAM_MB"
    printf 'MUSER_PROCS=%q\n' "$MUSER_PROCS"
    printf 'MUSER_CPU=%q\n' "$MUSER_CPU"
    printf 'MUSER_DISK_MB=%q\n' "$MUSER_DISK_MB"
    printf 'MUSER_AUTH=%q\n' "$MUSER_AUTH"
    printf 'MUSER_CREATED=%q\n' "$MUSER_CREATED"
    printf 'MUSER_LOCKED=%q\n' "$MUSER_LOCKED"
  } > "$f"
  chmod 600 "$f"
}

muser_need_user(){
  local -n _fu="$1"
  [[ -n "$_fu" ]] && return 0
  local -a known=()
  mapfile -t known < <(muser_names)
  (( ${#known[@]} > 0 )) && echo "Users: ${known[*]}"
  ask "Username" _fu ""
  [[ -n "$_fu" ]]
}

muser_check_num(){
  local label="$1" val="$2" min="$3" max="$4"
  if [[ "$val" =~ ^[0-9]+$ ]] && (( val >= min && val <= max )); then
    return 0
  fi
  err "$label must be a number between $min and $max."
  return 1
}

muser_days_left(){
  local exp="$1" ts now
  [[ -n "$exp" ]] || return 0
  ts=$(date -d "$exp 23:59:59" +%s 2>/dev/null) || return 0
  now=$(date +%s)
  if (( ts < now )); then
    echo $(( -((now - ts) / 86400) - 1 ))
  else
    echo $(( (ts - now) / 86400 ))
  fi
}

muser_check_date(){
  local d="$1" left
  [[ -z "$d" ]] && return 0
  if ! [[ "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || ! date -d "$d" +%F >/dev/null 2>&1; then
    err "Invalid date '$d'. Use YYYY-MM-DD."
    return 1
  fi
  left=$(muser_days_left "$d")
  if [[ -n "$left" ]] && (( left < 0 )); then
    err "Date $d is in the past."
    return 1
  fi
  return 0
}

muser_check_key(){
  if [[ "$1" =~ $MUSER_KEY_RE ]]; then
    return 0
  fi
  err "Invalid SSH public key. Expected one line such as: ssh-ed25519 AAAA... name"
  return 1
}

muser_chage_date(){ date -d "$1 +1 day" +%F; }

muser_state(){
  local d
  if [[ "$MUSER_LOCKED" == 1 ]]; then
    echo locked
    return 0
  fi
  d=$(muser_days_left "$MUSER_EXP")
  if [[ -z "$d" ]]; then
    echo active
  elif (( d < 0 )); then
    echo expired
  elif (( d <= 3 )); then
    echo expiring
  else
    echo active
  fi
}

muser_left_str(){
  local d
  d=$(muser_days_left "$MUSER_EXP")
  if [[ -z "$d" ]]; then
    echo "no expiry"
  elif (( d < 0 )); then
    echo "expired $(( -d - 1 ))d ago"
  elif (( d == 0 )); then
    echo "ends today"
  else
    echo "${d}d left"
  fi
}

muser_pct(){
  local used="$1" limit="$2"
  if (( limit > 0 )); then
    echo $(( used * 100 / limit ))
  else
    echo 0
  fi
}

muser_probe(){
  local user="$1" uid home f
  uid="${MUSER_UID:-}"
  [[ -n "$uid" ]] || uid=$(muser_uid "$user" || true)
  FP_RAM=0
  FP_PROCS=0
  FP_SESS=0
  FP_DISK=0
  if [[ -n "$uid" ]]; then
    f="${UPS_CGROUP_DIR:-/sys/fs/cgroup}/user.slice/user-${uid}.slice/memory.current"
    if [[ -r "$f" ]]; then
      FP_RAM=$(( $(cat "$f" 2>/dev/null || echo 0) / 1048576 ))
    fi
  fi
  FP_PROCS=$(ps -u "$user" -o pid= 2>/dev/null | awk 'END{print NR+0}')
  FP_SESS=$(who 2>/dev/null | awk -v u="$user" '$1==u{n++} END{print n+0}')
  home=$(muser_home "$user")
  if [[ -d "$home" ]]; then
    FP_DISK=$(timeout 3 du -sm "$home" 2>/dev/null | awk '{print $1+0}')
  fi
  FP_DISK="${FP_DISK:-0}"
}

muser_apply_limits(){
  local user="$1" uid lim_dir slice_dir high
  uid=$(muser_uid "$user") || { err "Cannot resolve the uid of '$user'."; return 1; }
  MUSER_UID="$uid"
  lim_dir="${UPS_ETC_DIR}/security/limits.d"
  slice_dir="${UPS_ETC_DIR}/systemd/system/user-${uid}.slice.d"
  mkdir -p "$lim_dir" "$slice_dir"
  printf '%s hard nproc %s\n%s soft nproc %s\n' \
    "$user" "$MUSER_PROCS" "$user" "$MUSER_PROCS" > "${lim_dir}/ups-user-${user}.conf"
  high=$(( MUSER_RAM_MB * 90 / 100 ))
  printf '[Slice]\nMemoryAccounting=yes\nCPUAccounting=yes\nTasksAccounting=yes\nMemoryHigh=%sM\nMemoryMax=%sM\nCPUQuota=%s%%\nTasksMax=%s\n' \
    "$high" "$MUSER_RAM_MB" "$MUSER_CPU" "$MUSER_PROCS" > "${slice_dir}/ups-limits.conf"
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl set-property --runtime "user-${uid}.slice" \
    "MemoryHigh=${high}M" "MemoryMax=${MUSER_RAM_MB}M" "CPUQuota=${MUSER_CPU}%" "TasksMax=${MUSER_PROCS}" \
    >/dev/null 2>&1 || true
}

muser_apply_expiry(){
  local e=-1
  [[ -n "$MUSER_EXP" ]] && e=$(muser_chage_date "$MUSER_EXP")
  run_cmd chage -E "$e" "$1" || warn "Could not set the expiry for '$1'."
}

muser_install_key(){
  local user="$1" key="$2" home
  home=$(muser_home "$user")
  if [[ ! -d "$home" && -n "${UPS_TEST_MODE:-}" ]]; then
    mkdir -p "$home"
  fi
  [[ -d "$home" ]] || { err "Home directory $home is missing."; return 1; }
  install -d -m 700 "$home/.ssh"
  touch "$home/.ssh/authorized_keys"
  grep -qxF "$key" "$home/.ssh/authorized_keys" || printf '%s\n' "$key" >> "$home/.ssh/authorized_keys"
  chmod 600 "$home/.ssh/authorized_keys"
  chown -R "$user:" "$home/.ssh" 2>/dev/null || true
}

muser_write_profile(){
  local user="$1" home rc
  home=$(muser_home "$user")
  [[ -d "$home" ]] || return 0
  chmod 700 "$home" 2>/dev/null || true
  rc="$home/.profile"
  touch "$rc"
  grep -qF "$MUSER_MARK_BEGIN" "$rc" 2>/dev/null && return 0
  {
    printf '%s\n' "$MUSER_MARK_BEGIN"
    printf '%s\n' 'export TMUX_TMPDIR="$HOME/.tmux"'
    printf '%s\n' 'mkdir -p "$TMUX_TMPDIR" && chmod 700 "$TMUX_TMPDIR"'
    printf '%s\n' "$MUSER_MARK_END"
  } >> "$rc"
  chown "$user:" "$rc" 2>/dev/null || true
}

muser_host(){
  local h="${UPS_PUBLIC_HOST:-}"
  [[ -n "$h" ]] || h=$(hostname -I 2>/dev/null | awk '{print $1}')
  echo "${h:-$(hostname 2>/dev/null || echo server)}"
}

muser_ssh_port(){
  local p
  p=$(cat "${UPS_ETC_DIR}"/ssh/sshd_config "${UPS_ETC_DIR}"/ssh/sshd_config.d/*.conf 2>/dev/null \
    | awk 'tolower($1)=="port"{print $2; exit}')
  echo "${p:-22}"
}

muser_add(){
  local user="" exp="" ram="" procs="" cpu="" disk="" key="" mode="" pos=0 exp_set=0
  while (( $# > 0 )); do
    case "$1" in
      --exp) exp="${2:-}"; exp_set=1; shift 2 || shift ;;
      --no-expiry) exp="none"; exp_set=1; shift ;;
      --ram) ram="${2:-}"; shift 2 || shift ;;
      --procs) procs="${2:-}"; shift 2 || shift ;;
      --cpu) cpu="${2:-}"; shift 2 || shift ;;
      --disk) disk="${2:-}"; shift 2 || shift ;;
      --key) key="${2:-}"; mode=key; shift 2 || shift ;;
      --password) mode=password; shift ;;
      -*) err "Unknown option: $1"; return 1 ;;
      *)
        case "$pos" in
          0) user="$1" ;;
          1) exp="$1"; exp_set=1 ;;
          2) ram="$1" ;;
          3) procs="$1" ;;
        esac
        pos=$((pos+1))
        shift
        ;;
    esac
  done
  muser_need_user user || return 1
  muser_valid_name "$user" || { err "Invalid username. Use lowercase letters, digits, '_' or '-' (max 32)."; return 1; }
  if muser_exists "$user"; then
    err "'$user' is already a managed user."
    return 1
  fi
  if [[ -z "${UPS_TEST_MODE:-}" ]] && id "$user" >/dev/null 2>&1; then
    err "User '$user' already exists on this system."
    return 1
  fi
  local def_exp
  def_exp=$(date -d "+${MUSER_DEFAULT_DAYS} days" +%F)
  (( exp_set )) || ask "Expiry date (YYYY-MM-DD) or none" exp "$def_exp"
  [[ "$exp" == none ]] && exp=""
  muser_check_date "$exp" || return 1
  [[ -n "$ram" ]] || ask "Memory limit (MB)" ram "$MUSER_DEFAULT_RAM_MB"
  [[ -n "$procs" ]] || ask "Max processes" procs "$MUSER_DEFAULT_PROCS"
  cpu="${cpu:-$MUSER_DEFAULT_CPU}"
  disk="${disk:-$MUSER_DEFAULT_DISK_MB}"
  muser_check_num "Memory limit" "$ram" 64 1048576 || return 1
  muser_check_num "Process limit" "$procs" 10 32768 || return 1
  muser_check_num "CPU quota" "$cpu" 10 6400 || return 1
  muser_check_num "Disk cap" "$disk" 100 10485760 || return 1
  if [[ -z "$mode" ]]; then
    if (( UPS_YES == 0 )) && [[ -t 0 ]]; then
      ask "Login method (key/password)" mode "key"
    else
      mode=password
    fi
  fi
  case "$mode" in
    key|password) ;;
    *) err "Login method must be key or password."; return 1 ;;
  esac
  if [[ "$mode" == key ]]; then
    if [[ -z "$key" ]]; then
      echo "Paste the PUBLIC key for this user (one line)."
      echo "In Termius: Keychain > Generate Key > Copy Public Key."
      read -r -p "> " key || return 1
    fi
    muser_check_key "$key" || return 1
  fi
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} create user '$user' (no sudo, login=$mode, exp=${exp:-none}, ram=${ram}MB, procs=${procs}, cpu=${cpu}%)"
    return 0
  fi
  local pw=""
  if [[ "$mode" == password ]]; then
    read_pass pw "$user" || return 1
  fi
  run_cmd useradd -m -s /bin/bash "$user" || { err "useradd failed for '$user'."; return 1; }
  MUSER_USER="$user"
  MUSER_EXP="$exp"
  MUSER_RAM_MB="$ram"
  MUSER_PROCS="$procs"
  MUSER_CPU="$cpu"
  MUSER_DISK_MB="$disk"
  MUSER_AUTH="$mode"
  MUSER_CREATED=$(date +%F)
  MUSER_LOCKED=0
  MUSER_UID=$(muser_uid "$user") || { err "Cannot resolve the uid of '$user'."; return 1; }
  muser_save
  local lim_file slice_file
  lim_file="${UPS_ETC_DIR}/security/limits.d/ups-user-${user}.conf"
  slice_file="${UPS_ETC_DIR}/systemd/system/user-${MUSER_UID}.slice.d/ups-limits.conf"
  journal_record "user-add" "$user" "" "userdel -r '$user'; rm -f '$lim_file' '$slice_file' '$(muser_file "$user")'"
  gpasswd -d "$user" sudo >/dev/null 2>&1 || true
  if [[ "$mode" == key ]]; then
    muser_install_key "$user" "$key" || return 1
    run_cmd passwd -l "$user" >/dev/null 2>&1 || true
  else
    printf '%s:%s\n' "$user" "$pw" | run_cmd chpasswd
    unset pw
    run_cmd chage -d 0 "$user" >/dev/null 2>&1 || true
  fi
  muser_apply_expiry "$user"
  muser_apply_limits "$user" || return 1
  muser_write_profile "$user"
  log_msg "user add user=$user auth=$mode exp=${exp:-none}"
  ok "User '$user' created (no sudo, login: $mode)."
  echo "  exp ${exp:-none} · ram ${ram}M · procs ${procs} · cpu ${cpu}%"
  [[ "$mode" == password ]] && echo "  password must be changed at first login"
  echo "  next: ups user share $user"
}

muser_edit(){
  local user="${1:-}" ram="" procs="" cpu="" disk="" changed=0
  [[ $# -gt 0 ]] && shift
  while (( $# > 0 )); do
    case "$1" in
      --ram) ram="${2:-}"; shift 2 || shift ;;
      --procs) procs="${2:-}"; shift 2 || shift ;;
      --cpu) cpu="${2:-}"; shift 2 || shift ;;
      --disk) disk="${2:-}"; shift 2 || shift ;;
      *) err "Unknown option: $1"; return 1 ;;
    esac
  done
  muser_need_user user || return 1
  muser_load "$user" || return 1
  if [[ -z "$ram$procs$cpu$disk" ]]; then
    ram="$MUSER_RAM_MB"
    procs="$MUSER_PROCS"
    cpu="$MUSER_CPU"
    disk="$MUSER_DISK_MB"
    ask "Memory limit (MB)" ram "$ram"
    ask "Max processes" procs "$procs"
    ask "CPU quota (percent, 100 = one core)" cpu "$cpu"
    ask "Disk cap (MB, monitored)" disk "$disk"
  fi
  ram="${ram:-$MUSER_RAM_MB}"
  procs="${procs:-$MUSER_PROCS}"
  cpu="${cpu:-$MUSER_CPU}"
  disk="${disk:-$MUSER_DISK_MB}"
  muser_check_num "Memory limit" "$ram" 64 1048576 || return 1
  muser_check_num "Process limit" "$procs" 10 32768 || return 1
  muser_check_num "CPU quota" "$cpu" 10 6400 || return 1
  muser_check_num "Disk cap" "$disk" 100 10485760 || return 1
  [[ "$ram$procs$cpu$disk" != "$MUSER_RAM_MB$MUSER_PROCS$MUSER_CPU$MUSER_DISK_MB" ]] && changed=1
  if (( changed == 0 )); then
    say "No changes for '$user'."
    return 0
  fi
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} set limits for '$user': ram=${ram}MB procs=${procs} cpu=${cpu}% disk=${disk}MB"
    return 0
  fi
  MUSER_RAM_MB="$ram"
  MUSER_PROCS="$procs"
  MUSER_CPU="$cpu"
  MUSER_DISK_MB="$disk"
  muser_apply_limits "$user" || return 1
  muser_save
  log_msg "user edit user=$user ram=$ram procs=$procs cpu=$cpu disk=$disk"
  ok "Limits updated for '$user' (applied to running sessions)."
}

muser_extend(){
  local user="${1:-}" val="${2:-}" base new left
  muser_need_user user || return 1
  muser_load "$user" || return 1
  [[ -n "$val" ]] || ask "Extend by N days, set a date (YYYY-MM-DD), or none" val "$MUSER_DEFAULT_DAYS"
  if [[ "$val" == none ]]; then
    new=""
  elif [[ "$val" =~ ^[0-9]+$ ]]; then
    muser_check_num "Days" "$val" 1 3650 || return 1
    base=$(date +%F)
    if [[ -n "$MUSER_EXP" ]]; then
      left=$(muser_days_left "$MUSER_EXP")
      [[ -n "$left" ]] && (( left >= 0 )) && base="$MUSER_EXP"
    fi
    new=$(date -d "$base +${val} days" +%F)
  else
    new="$val"
  fi
  muser_check_date "$new" || return 1
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} set expiry of '$user' to ${new:-none}"
    return 0
  fi
  MUSER_EXP="$new"
  if [[ "$MUSER_LOCKED" == 1 ]]; then
    warn "'$user' is locked; the new expiry applies after unlock."
  else
    muser_apply_expiry "$user"
  fi
  muser_save
  log_msg "user extend user=$user exp=${new:-none}"
  ok "Expiry of '$user' is now ${new:-none}."
}

muser_lock(){
  local user="${1:-}"
  muser_need_user user || return 1
  muser_load "$user" || return 1
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} lock '$user' and end its sessions"
    return 0
  fi
  run_cmd chage -E 0 "$user" || { err "Could not lock '$user'."; return 1; }
  MUSER_LOCKED=1
  muser_save
  muser_kick "$user"
  log_msg "user lock user=$user"
  ok "User '$user' is locked."
}

muser_unlock(){
  local user="${1:-}"
  muser_need_user user || return 1
  muser_load "$user" || return 1
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} unlock '$user'"
    return 0
  fi
  MUSER_LOCKED=0
  muser_apply_expiry "$user"
  muser_save
  log_msg "user unlock user=$user"
  ok "User '$user' is unlocked."
  if [[ "$(muser_state)" == expired ]]; then
    warn "It is past its expiry date. Run: ups user extend $user 7"
  fi
}

muser_kick(){
  local user="${1:-}" n
  muser_need_user user || return 1
  muser_exists "$user" || { err "'$user' is not a ups-managed user."; return 1; }
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} end all sessions and processes of '$user'"
    return 0
  fi
  n=$(who 2>/dev/null | awk -v u="$user" '$1==u{c++} END{print c+0}')
  loginctl terminate-user "$user" >/dev/null 2>&1 || true
  pkill -KILL -u "$user" >/dev/null 2>&1 || true
  log_msg "user kick user=$user sessions=$n"
  ok "Ended sessions for '$user' (${n} online before)."
}

muser_key(){
  local user="${1:-}" key="${2:-}"
  muser_need_user user || return 1
  muser_load "$user" || return 1
  if [[ -z "$key" ]]; then
    echo "Paste the PUBLIC key for this user (one line)."
    read -r -p "> " key || return 1
  fi
  muser_check_key "$key" || return 1
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} add ssh key to '$user'"
    return 0
  fi
  muser_install_key "$user" "$key" || return 1
  if [[ "$MUSER_AUTH" == password ]]; then
    MUSER_AUTH="password+key"
    muser_save
  fi
  log_msg "user key user=$user"
  ok "SSH key added for '$user'."
}

muser_remove(){
  local user="" archive=1 home arch=""
  while (( $# > 0 )); do
    case "$1" in
      --no-archive) archive=0; shift ;;
      -*) err "Unknown option: $1"; return 1 ;;
      *) user="$1"; shift ;;
    esac
  done
  muser_need_user user || return 1
  muser_load "$user" || return 1
  home=$(muser_home "$user")
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} archive and remove user '$user' ($home)"
    return 0
  fi
  if (( archive == 1 )); then
    echo "The home directory is archived before removal."
  else
    warn "The home directory will be deleted without an archive."
  fi
  confirm "Remove user '$user'?" || return 0
  muser_kick "$user"
  if (( archive == 1 )) && [[ -d "$home" ]]; then
    arch="$(backup_dir)/user-${user}-$(date +%Y%m%d-%H%M%S).tar.gz"
    if tar -czf "$arch" -C "$(dirname "$home")" "$(basename "$home")" 2>/dev/null; then
      chmod 600 "$arch"
      ok "Home archived: $arch"
    else
      rm -f "$arch"
      err "Archive failed; '$user' was not removed."
      return 1
    fi
  fi
  run_cmd userdel -r "$user" >/dev/null 2>&1 || true
  if [[ -z "${UPS_TEST_MODE:-}" ]] && id "$user" >/dev/null 2>&1; then
    err "userdel failed; '$user' still exists."
    return 1
  fi
  rm -f "${UPS_ETC_DIR}/security/limits.d/ups-user-${user}.conf" "$(muser_file "$user")"
  if [[ -n "$MUSER_UID" ]]; then
    rm -f "${UPS_ETC_DIR}/systemd/system/user-${MUSER_UID}.slice.d/ups-limits.conf"
    rmdir "${UPS_ETC_DIR}/systemd/system/user-${MUSER_UID}.slice.d" 2>/dev/null || true
  fi
  systemctl daemon-reload >/dev/null 2>&1 || true
  log_msg "user remove user=$user archive=${arch:-none}"
  ok "User '$user' removed."
}

muser_sweep(){
  local purge=0 n d ago expired=0 kicked=0 purged=0
  [[ "${1:-}" == "--purge" ]] && purge=1
  while IFS= read -r n; do
    [[ -n "$n" ]] || continue
    muser_load "$n" || continue
    [[ "$(muser_state)" == expired ]] || continue
    expired=$((expired+1))
    d=$(muser_days_left "$MUSER_EXP")
    ago=$(( -d - 1 ))
    if (( UPS_DRY_RUN == 0 )) && [[ "$(who 2>/dev/null | awk -v u="$n" '$1==u{c++} END{print c+0}')" != 0 ]]; then
      muser_kick "$n"
      kicked=$((kicked+1))
    fi
    if (( purge == 1 && ago >= MUSER_GRACE_DAYS )); then
      muser_remove "$n" && purged=$((purged+1))
    else
      echo "  $n expired ${ago}d ago"
    fi
  done < <(muser_names)
  say "sweep: ${expired} expired · ${kicked} kicked · ${purged} purged"
}

muser_timer(){
  local action="${1:-}" mode="${2:-}" sysd="${UPS_ETC_DIR}/systemd/system" exec_line
  [[ -n "$action" ]] || ask "Auto-expire timer (on/off/status)" action "status"
  case "$action" in
    on)
      exec_line="${UPS_USR_BIN}/ups --yes user sweep"
      [[ "$mode" == purge ]] && exec_line="${exec_line} --purge"
      if (( UPS_DRY_RUN == 1 )); then
        say "${MSG_DRY_RUN_PREFIX} enable ups-user-sweep.timer (${exec_line})"
        return 0
      fi
      mkdir -p "$sysd"
      printf '[Unit]\nDescription=ups user expiry sweep\n\n[Service]\nType=oneshot\nExecStart=%s\n' "$exec_line" > "$sysd/ups-user-sweep.service"
      printf '[Unit]\nDescription=ups user expiry sweep (daily)\n\n[Timer]\nOnCalendar=daily\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n' > "$sysd/ups-user-sweep.timer"
      systemctl daemon-reload >/dev/null 2>&1 || true
      systemctl enable --now ups-user-sweep.timer >/dev/null 2>&1 || true
      ok "Auto-expire timer is on (daily${mode:+, $mode})."
      ;;
    off)
      if (( UPS_DRY_RUN == 1 )); then
        say "${MSG_DRY_RUN_PREFIX} disable ups-user-sweep.timer"
        return 0
      fi
      systemctl disable --now ups-user-sweep.timer >/dev/null 2>&1 || true
      rm -f "$sysd/ups-user-sweep.timer" "$sysd/ups-user-sweep.service"
      systemctl daemon-reload >/dev/null 2>&1 || true
      ok "Auto-expire timer is off."
      ;;
    status|*)
      if [[ -f "$sysd/ups-user-sweep.timer" ]]; then
        echo "Auto-expire timer: on"
      else
        echo "Auto-expire timer: off"
      fi
      ;;
  esac
}

muser_share(){
  local user="${1:-}" text host port login
  muser_need_user user || return 1
  muser_load "$user" || return 1
  host=$(muser_host)
  port=$(muser_ssh_port)
  case "$MUSER_AUTH" in
    key) login="ssh key (yours)" ;;
    password+key) login="ssh key or password" ;;
    *) login="password (sent separately)" ;;
  esac
  text=$(printf 'ups access card\nhost   : %s\nport   : %s\nuser   : %s\nlogin  : %s\nexpiry : %s (%s)\nlimits : ram %sM · %s procs · cpu %s%%\n\nconnect:\n  ssh %s@%s -p %s\n\ntip: run tmux so work survives a dropped connection.\n' \
    "$host" "$port" "$user" "$login" "${MUSER_EXP:-none}" "$(muser_left_str)" \
    "$MUSER_RAM_MB" "$MUSER_PROCS" "$MUSER_CPU" "$user" "$host" "$port")
  echo -e "${BOLD}▸ access card${NC}"
  echo "$text"
  if [[ -t 1 ]]; then
    osc52_copy "$text" 2>/dev/null || true
    echo -e "${DIM}(copied to the device clipboard if supported)${NC}"
  fi
}

muser_show(){
  local user="${1:-}" home keys=0 f
  muser_need_user user || return 1
  muser_load "$user" || return 1
  muser_card "$user"
  home=$(muser_home "$user")
  f="$home/.ssh/authorized_keys"
  [[ -f "$f" ]] && keys=$(grep -c . "$f" 2>/dev/null || echo 0)
  echo
  printf '  login   : %s (%s key)\n' "$MUSER_AUTH" "$keys"
  printf '  created : %s\n' "${MUSER_CREATED:-unknown}"
  printf '  expiry  : %s\n' "${MUSER_EXP:-none}"
  printf '  ram     : %sM max (high %sM)\n' "$MUSER_RAM_MB" "$(( MUSER_RAM_MB * 90 / 100 ))"
  printf '  cpu     : %s%% quota\n' "$MUSER_CPU"
  printf '  procs   : %s max\n' "$MUSER_PROCS"
  printf '  disk    : %sM cap (monitored)\n' "$MUSER_DISK_MB"
  printf '  home    : %s\n' "$home"
  echo
  echo "recent logins:"
  last -n 3 -w "$user" 2>/dev/null | sed '/^$/d;/^wtmp/d;s/^/  /' || true
  echo "top processes:"
  ps -u "$user" -o rss=,comm= --sort=-rss 2>/dev/null | head -n 3 | awk '{printf "  %5.0fM %s\n", $1/1024, $2}' || true
}

muser_migrate_legacy(){
  local lim="${UPS_ETC_DIR}/security/limits.d" spec dir ext pfx lp old f name target moved=0
  for spec in "friends|friend|FRIEND_|ups-friend-" "accounts|account|ACCT_|ups-account-"; do
    IFS='|' read -r dir ext pfx lp <<< "$spec"
    old="${UPS_STATE_DIR}/${dir}"
    [[ -d "$old" ]] || continue
    mkdir -p "$UPS_USERS_DIR"
    for f in "$old"/*."$ext"; do
      [[ -f "$f" ]] || continue
      name=$(basename "$f" ".$ext")
      muser_valid_name "$name" || continue
      target=$(muser_file "$name")
      if [[ ! -f "$target" ]]; then
        sed -e "s/^${pfx}/MUSER_/" -e '/^MUSER_TMUX_SOCK=/d' "$f" > "$target"
        chmod 600 "$target"
        moved=$((moved+1))
      fi
      if [[ -f "$lim/${lp}${name}.conf" ]]; then
        mv -f "$lim/${lp}${name}.conf" "$lim/ups-user-${name}.conf"
        sed -i '/ hard as /d;/ hard cpu /d' "$lim/ups-user-${name}.conf"
      fi
    done
    mv "$old" "${old}.migrated" 2>/dev/null || true
  done
  (( moved > 0 )) && log_msg "migrated ${moved} managed user record(s) from the legacy layout"
  return 0
}

muser_help(){
  echo "usage: ups user [command] [args]"
  echo "  add <n> [opts]  create a user"
  echo "     --key KEY | --password"
  echo "     --exp DATE | --no-expiry"
  echo "     --ram MB --procs N --cpu PCT"
  echo "     --disk MB"
  echo "  list            cards with live usage"
  echo "  show <n>        full details"
  echo "  edit <n> [opts] change limits"
  echo "  extend <n> [d]  extend by days or date"
  echo "  lock | unlock <n>"
  echo "  kick <n>        end all sessions"
  echo "  key <n> [KEY]   add an ssh key"
  echo "  share <n>       access card to send"
  echo "  remove <n>      archive home, then delete"
  echo "  sweep [--purge] handle expired users"
  echo "  timer on|off    daily auto-expire sweep"
}

cmd_user(){
  need_root || return 1
  muser_migrate_legacy
  local sub="${1:-}"
  [[ $# -gt 0 ]] && shift
  if [[ -z "$sub" ]]; then
    if [[ -t 0 && -t 1 ]]; then
      muser_menu
    else
      muser_list
    fi
    return $?
  fi
  case "$sub" in
    add|1) muser_add "$@" ;;
    list|ls|2) muser_list ;;
    show|info) muser_show "$@" ;;
    edit) muser_edit "$@" ;;
    extend|renew) muser_extend "$@" ;;
    lock) muser_lock "$@" ;;
    unlock) muser_unlock "$@" ;;
    kick) muser_kick "$@" ;;
    key) muser_key "$@" ;;
    share|card) muser_share "$@" ;;
    remove|rm|3) muser_remove "$@" ;;
    sweep) muser_sweep "$@" ;;
    timer) muser_timer "$@" ;;
    help|-h|--help) muser_help ;;
    *) err "Unknown user command: $sub"; muser_help >&2; return 1 ;;
  esac
}
