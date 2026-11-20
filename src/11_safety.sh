#!/usr/bin/env bash

cmd_undo(){
  ensure_state_dirs
  local sub="${1:-}"
  local -a entries=()
  mapfile -t entries < <(ls -t "${UPS_JOURNAL_DIR}"/*.entry 2>/dev/null || true)
  if (( ${#entries[@]} == 0 )); then
    echo "No recorded system changes in the journal ($UPS_JOURNAL_DIR)."
    return 0
  fi
  if [[ "$sub" == "list" ]]; then
    echo "=== Recorded System Changes (newest first) ==="
    local e
    for e in "${entries[@]}"; do
      local ID="" TIMESTAMP="" ACTION="" TARGET=""
      . "$e"
      printf '  %-24s %-22s %s\n' "$ID" "$ACTION" "$TARGET"
    done
    return 0
  fi
  local latest="${entries[0]}"
  local ID="" TIMESTAMP="" ACTION="" TARGET="" BACKUP="" UNDO_CMD=""
  . "$latest"
  echo "Latest recorded change:"
  echo "  ID        : $ID"
  echo "  Timestamp : $TIMESTAMP"
  echo "  Action    : $ACTION"
  echo "  Target    : $TARGET"
  echo "  Undo cmd  : $UNDO_CMD"
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} rollback $ID via: $UNDO_CMD"
    return 0
  fi
  confirm "Roll back this change now?" || return 0
  if [[ -n "$UNDO_CMD" ]]; then
    if eval "$UNDO_CMD"; then
      rm -f "$latest"
      ok "Rolled back '$ACTION' on $TARGET."
    else
      err "Rollback command failed for $ID. Check permissions or manually restore $BACKUP."
      return 1
    fi
  else
    warn "No automatic rollback command recorded for this entry."
    return 1
  fi
}

cmd_doctor(){
  local fix_mode=0
  if [[ "${1:-}" == "--fix" || "${1:-}" == "fix" ]]; then
    fix_mode=1
  fi
  local home issues=0
  home="$(real_home)"
  echo -e "${BOLD}▸ ups doctor — System & Environment Diagnostics${NC}"
  echo

  local -a crlf_files=()
  local f
  for f in "$home/.bashrc" "$home/.profile" "$home/.inputrc" "$UPS_CONF_FILE" "${UPS_DOCTOR_SCAN_DIR:-$home}"/*.sh; do
    [[ -f "$f" ]] || continue
    if grep -q $'\r' "$f" 2>/dev/null; then
      crlf_files+=("$f")
    fi
  done
  if (( ${#crlf_files[@]} > 0 )); then
    issues=$((issues+1))
    warn "CRLF (Windows line endings) detected in: ${crlf_files[*]}"
    echo "  Suggested fix: sed -i 's/\r$//' ${crlf_files[*]}  (or run: ups doctor --fix)"
    if (( fix_mode == 1 )); then
      for f in "${crlf_files[@]}"; do
        sed -i 's/\r$//' "$f"
      done
      ok "Fixed CRLF line endings in ${#crlf_files[@]} file(s)."
      issues=$((issues-1))
    fi
  else
    ok "Line endings (CRLF check): clean"
  fi

  local local_bin="$home/.local/bin"
  if [[ ":$PATH:" != *":$local_bin:"* ]]; then
    issues=$((issues+1))
    warn "User bin directory ($local_bin) is missing from PATH."
    echo "  Suggested fix: echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.bashrc  (or run: ups doctor --fix)"
    if (( fix_mode == 1 )); then
      mkdir -p "$local_bin"
      if ! grep -qF '.local/bin' "$home/.bashrc" 2>/dev/null; then
        echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$home/.bashrc"
      fi
      export PATH="$local_bin:$PATH"
      ok "Added $local_bin to ~/.bashrc and active PATH."
      issues=$((issues-1))
    fi
  else
    ok "PATH check: includes $local_bin"
  fi

  if [[ -d "$home/.ssh" ]]; then
    local ssh_perm ak_perm
    ssh_perm=$(stat -c '%a' "$home/.ssh" 2>/dev/null || echo 700)
    if [[ "$ssh_perm" != "700" ]]; then
      issues=$((issues+1))
      warn "$home/.ssh has insecure permissions ($ssh_perm, expected 700)."
      echo "  Suggested fix: chmod 700 $home/.ssh  (or run: ups doctor --fix)"
      if (( fix_mode == 1 )); then
        chmod 700 "$home/.ssh"
        ok "Fixed $home/.ssh permissions to 700."
        issues=$((issues-1))
      fi
    else
      ok "SSH folder permissions ($home/.ssh): 700"
    fi
    if [[ -f "$home/.ssh/authorized_keys" ]]; then
      ak_perm=$(stat -c '%a' "$home/.ssh/authorized_keys" 2>/dev/null || echo 600)
      if [[ "$ak_perm" != "600" ]]; then
        issues=$((issues+1))
        warn "$home/.ssh/authorized_keys has insecure permissions ($ak_perm, expected 600)."
        echo "  Suggested fix: chmod 600 $home/.ssh/authorized_keys  (or run: ups doctor --fix)"
        if (( fix_mode == 1 )); then
          chmod 600 "$home/.ssh/authorized_keys"
          ok "Fixed authorized_keys permissions to 600."
          issues=$((issues-1))
        fi
      else
        ok "SSH authorized_keys permissions: 600"
      fi
    fi
  else
    ok "SSH directory check: no permission anomalies"
  fi

  if [[ $EUID -eq 0 ]] || id -nG 2>/dev/null | tr ' ' '\n' | grep -qx sudo; then
    ok "Privileges check: root or sudo group available"
  else
    warn "Privileges check: current user is not in sudo group (running in limited mode)."
    echo "  Suggested fix: ask the server administrator to run: usermod -aG sudo $(id -un)"
  fi

  if command -v ufw >/dev/null 2>&1; then
    ok "Firewall (UFW): binary installed"
  else
    warn "Firewall (UFW): not installed. Next step: run 'ups ports' or 'ups setup'."
  fi

  local disk_pct
  disk_pct=$(df -P / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5); print $5}')
  if [[ -n "$disk_pct" ]] && (( disk_pct >= 90 )); then
    issues=$((issues+1))
    warn "Disk usage is critical (${disk_pct}% used on /)."
    echo "  Suggested fix: run 'ups cleanup' to free package caches and journals."
  else
    ok "Disk space check: ${disk_pct:-0}% used on /"
  fi

  echo
  if (( issues == 0 )); then
    ok "Doctor summary: all checks passed."
    return 0
  else
    warn "Doctor summary: $issues issue(s) need attention. Run 'ups doctor --fix' to apply automatic fixes."
    return 1
  fi
}
