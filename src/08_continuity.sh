#!/usr/bin/env bash

scan_secrets_in_dir(){
  local root="$1"
  [[ -d "$root" ]] || return 0
  local p f
  for p in .claude.json .git-credentials .npmrc .netrc .ssh/id_rsa .ssh/id_ed25519 .ssh/id_ecdsa .aws/credentials .config/gh/hosts.yml; do
    [[ -e "$root/$p" ]] && echo "$root/$p"
  done
  while IFS= read -r f; do
    [[ -n "$f" ]] && echo "$f"
  done < <(find "$root" -maxdepth 4 -type f \( -name '.env' -o -name '.env.*' -o -name '*.pem' -o -name '*.key' \) -not -path '*/node_modules/*' 2>/dev/null)
}

generate_tool_manifest(){
  local out="$1"
  {
    echo "UPS_EXPORT_VERSION=2.0.0"
    echo "EXPORT_TIMESTAMP=$(date -Iseconds)"
    echo "UPS_THEME=${UPS_THEME:-soft}"
    local bin
    for bin in node python3 docker git gh php composer java gcc cmake tmux fzf rg bat btop claude agy caddy; do
      if PATH="$(real_home)/.local/bin:$PATH" command -v "$bin" >/dev/null 2>&1; then
        echo "TOOL_${bin}=1"
      else
        echo "TOOL_${bin}=0"
      fi
    done
  } > "$out"
}

cmd_export(){
  local out_path="${1:-}" include_secrets=0 encrypt_secrets=0
  local home bdir
  home="$(real_home)"
  bdir="$(backup_dir)"
  if [[ "${1:-}" == "--include-secrets" ]]; then
    include_secrets=1
    out_path="${2:-}"
  elif [[ "${2:-}" == "--include-secrets" ]]; then
    include_secrets=1
  fi
  [[ -n "$out_path" ]] || out_path="${bdir}/ups-export-$(hostname)-$(date +%Y%m%d-%H%M%S).tar.gz"
  say "Scanning $home for secrets before exporting..."
  local -a secrets=()
  mapfile -t secrets < <(scan_secrets_in_dir "$home")
  if (( ${#secrets[@]} > 0 )); then
    warn "Detected ${#secrets[@]} sensitive secret file(s):"
    local s
    for s in "${secrets[@]}"; do
      echo "  - $s"
    done
    if (( include_secrets == 0 )); then
      echo "By default, secrets (tokens, private keys, .env) are EXCLUDED from ups export."
      if (( UPS_YES == 0 )) && confirm "Include secrets encrypted with a passphrase (openssl AES-256)?"; then
        include_secrets=1
        encrypt_secrets=1
      fi
    fi
  else
    ok "No secret files detected in $home."
  fi
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} create portable export archive at $out_path (include_secrets=$include_secrets)"
    return 0
  fi
  local stage
  stage=$(mktemp -d)
  mkdir -p "$stage/dotfiles" "$stage/skills/claude" "$stage/skills/agy" "$stage/workspaces" "$stage/etc"
  generate_tool_manifest "$stage/manifest.env"
  local df
  for df in .bashrc .inputrc .gitconfig .tmux.conf; do
    [[ -f "$home/$df" ]] && cp -p "$home/$df" "$stage/dotfiles/$df"
  done
  [[ -f "${UPS_ETC_DIR}/tmux.conf" ]] && cp -p "${UPS_ETC_DIR}/tmux.conf" "$stage/etc/tmux.conf"
  [[ -f "$UPS_CONF_FILE" ]] && redact_secrets < "$UPS_CONF_FILE" > "$stage/etc/ups.conf"
  if [[ -d "$home/.claude/skills" ]]; then
    cp -r "$home/.claude/skills/." "$stage/skills/claude/" 2>/dev/null || true
  fi
  if [[ -d "$home/.gemini/antigravity-cli/skills" ]]; then
    cp -r "$home/.gemini/antigravity-cli/skills/." "$stage/skills/agy/" 2>/dev/null || true
  fi
  if [[ -d "$UPS_WS_DIR" ]]; then
    cp -r "$UPS_WS_DIR/." "$stage/workspaces/" 2>/dev/null || true
  fi
  if (( include_secrets == 1 )); then
    mkdir -p "$stage/secrets"
    local sf rel
    for sf in "${secrets[@]}"; do
      rel="${sf#$home/}"
      mkdir -p "$stage/secrets/$(dirname "$rel")"
      cp -p "$sf" "$stage/secrets/$rel"
    done
  fi
  mkdir -p "$(dirname "$out_path")"
  if (( encrypt_secrets == 1 )); then
    local raw_tar="${out_path%.enc}"
    tar -czf "$raw_tar" -C "$stage" .
    openssl enc -aes-256-cbc -pbkdf2 -salt -in "$raw_tar" -out "${out_path}.enc" && rm -f "$raw_tar"
    out_path="${out_path}.enc"
  else
    tar -czf "$out_path" -C "$stage" .
  fi
  rm -rf "$stage"
  chown "$(real_user):" "$out_path" 2>/dev/null || true
  chmod 600 "$out_path" 2>/dev/null || true
  ok "Portable environment exported to: $out_path"
}

cmd_restore(){
  local src="${1:-}"
  if [[ -z "$src" ]]; then
    local latest
    latest=$(ls -t "$(backup_dir)"/ups-export-*.tar.gz 2>/dev/null | head -n1 || true)
    ask "Path to ups export archive or GitHub repo (owner/repo)" src "$latest"
  fi
  [[ -n "$src" ]] || { err "No restore source specified."; return 1; }
  local tmp_stage
  tmp_stage=$(mktemp -d)
  if [[ -f "$src" ]]; then
    tar -xzf "$src" -C "$tmp_stage" || { err "Failed to extract $src"; rm -rf "$tmp_stage"; return 1; }
  elif [[ "$src" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ || "$src" == https://* ]]; then
    local url="$src"
    [[ "$url" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && url="https://github.com/$url"
    if (( UPS_DRY_RUN == 1 )); then
      say "${MSG_DRY_RUN_PREFIX} git clone $url and restore environment"
      rm -rf "$tmp_stage"
      return 0
    fi
    spin "Cloning bootstrap repository $url" git clone --depth 1 "$url" "$tmp_stage" || { rm -rf "$tmp_stage"; return 1; }
  else
    err "Source not found: $src"
    rm -rf "$tmp_stage"
    return 1
  fi

  [[ -f "$tmp_stage/manifest.env" ]] && . "$tmp_stage/manifest.env"
  local home
  home="$(real_home)"

  echo "=== Restore Execution Plan ==="
  echo "  Source archive : $src"
  echo "  Target user    : $(real_user) ($home)"
  echo "  Theme          : ${UPS_THEME:-soft}"
  local -a tools_to_install=()
  local t
  for t in node python3 docker git php java tmux claude agy; do
    local var="TOOL_${t}"
    if [[ "${!var:-0}" == "1" ]]; then
      tools_to_install+=("$t")
    fi
  done
  echo "  Tools marked   : ${tools_to_install[*]:-none}"
  local -a dotfiles_list=()
  local df
  for df in "$tmp_stage"/dotfiles/.*; do
    [[ -f "$df" ]] || continue
    dotfiles_list+=("$(basename "$df")")
  done
  echo "  Dotfiles       : ${dotfiles_list[*]:-none}"
  local ws_count=0
  if [[ -d "$tmp_stage/workspaces" ]]; then
    ws_count=$(find "$tmp_stage/workspaces" -maxdepth 1 -name '*.ws' 2>/dev/null | wc -l)
  fi
  echo "  Workspaces     : $ws_count"

  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} restore dotfiles to $home, restore skills, restore $ws_count workspaces, and ensure tools (${tools_to_install[*]:-none})"
    rm -rf "$tmp_stage"
    return 0
  fi

  confirm "Execute this restore plan now?" || { rm -rf "$tmp_stage"; return 0; }
  ensure_state_dirs

  for df in "$tmp_stage"/dotfiles/.*; do
    [[ -f "$df" ]] || continue
    local bname
    bname="$(basename "$df")"
    backup_file_for_undo "$home/$bname" "restore-dotfile"
    cp -p "$df" "$home/$bname"
    chown "$(real_user):" "$home/$bname" 2>/dev/null || true
  done

  if [[ -f "$tmp_stage/etc/tmux.conf" ]]; then
    mkdir -p "${UPS_ETC_DIR}"
    backup_file_for_undo "${UPS_ETC_DIR}/tmux.conf" "restore-tmux"
    cp -p "$tmp_stage/etc/tmux.conf" "${UPS_ETC_DIR}/tmux.conf"
  fi
  if [[ -f "$tmp_stage/etc/ups.conf" ]]; then
    mkdir -p "$(dirname "$UPS_CONF_FILE")"
    cp -p "$tmp_stage/etc/ups.conf" "$UPS_CONF_FILE"
  fi
  if [[ -d "$tmp_stage/skills/claude" ]] && compgen -G "$tmp_stage/skills/claude/*" >/dev/null; then
    mkdir -p "$home/.claude/skills"
    cp -r "$tmp_stage/skills/claude/." "$home/.claude/skills/"
    chown -R "$(real_user):" "$home/.claude" 2>/dev/null || true
  fi
  if [[ -d "$tmp_stage/skills/agy" ]] && compgen -G "$tmp_stage/skills/agy/*" >/dev/null; then
    mkdir -p "$home/.gemini/antigravity-cli/skills"
    cp -r "$tmp_stage/skills/agy/." "$home/.gemini/antigravity-cli/skills/"
    chown -R "$(real_user):" "$home/.gemini" 2>/dev/null || true
  fi
  if [[ -d "$tmp_stage/workspaces" ]]; then
    local wf
    for wf in "$tmp_stage/workspaces"/*.ws; do
      [[ -f "$wf" ]] || continue
      cp -p "$wf" "$UPS_WS_DIR/"
      local WS_NAME="" WS_PATH="" WS_REPO=""
      . "$wf"
      if [[ -n "$WS_NAME" ]]; then
        local target_dir
        target_dir="$(ws_projects_root)/$WS_NAME"
        mkdir -p "$target_dir"
        chown "$(real_user):" "$target_dir" 2>/dev/null || true
      fi
    done
  fi
  if [[ -d "$tmp_stage/secrets" ]]; then
    cp -r "$tmp_stage/secrets/." "$home/"
    chown -R "$(real_user):" "$home" 2>/dev/null || true
  fi

  rm -rf "$tmp_stage"
  ok "Environment restored successfully."
  echo "Note: Re-enter any excluded API tokens or SSH keys before launching agents."
}

cmd_bootstrap(){
  cmd_restore "$@"
}

cmd_expiry(){
  local dt="${1:-}"
  if [[ -z "$dt" ]]; then
    echo "Current server expiry date: ${UPS_EXPIRY_DATE:-(not set — flexible/permanent)}"
    ask "Enter expiry date (YYYY-MM-DD) or 'clear' to remove" dt "${UPS_EXPIRY_DATE:-}"
  fi
  if [[ "$dt" == "clear" || "$dt" == "none" || -z "$dt" ]]; then
    UPS_EXPIRY_DATE=""
    if (( UPS_DRY_RUN == 0 )); then
      save_ups_conf_kv "UPS_EXPIRY_DATE" "" 2>/dev/null || true
    fi
    ok "Server expiry reminder cleared."
    return 0
  fi
  if ! date -d "$dt" +%F >/dev/null 2>&1; then
    err "Invalid date format '$dt'. Please use YYYY-MM-DD."
    return 1
  fi
  UPS_EXPIRY_DATE="$dt"
  if (( UPS_DRY_RUN == 0 )); then
    save_ups_conf_kv "UPS_EXPIRY_DATE" "$dt" 2>/dev/null || true
  fi
  ok "Server expiry date set to $dt ($(expiry_countdown_str))."
}

cmd_schedbackup(){
  need_root || return 1
  local action="${1:-}" keep="${2:-5}"
  local sysd_dir="${UPS_ETC_DIR}/systemd/system"
  local svc="${sysd_dir}/ups-backup.service"
  local tmr="${sysd_dir}/ups-backup.timer"
  if [[ -z "$action" ]]; then
    echo "Scheduled Automated Backups (systemd timer):"
    echo "1) Enable daily backup with archive rotation (keep last 5)"
    echo "2) Run scheduled backup + rotation now"
    echo "3) Restore from a backup archive"
    echo "4) Disable scheduled backup timer"
    echo "0) Back"
    ask "Select option" action "1"
  fi
  case "$action" in
    1|enable)
      if (( UPS_DRY_RUN == 1 )); then
        say "${MSG_DRY_RUN_PREFIX} write $svc and $tmr and enable ups-backup.timer"
        return 0
      fi
      mkdir -p "$sysd_dir"
      cat > "$svc" <<EOF
[Unit]
Description=ups automated environment and home backup

[Service]
Type=oneshot
ExecStart=${UPS_USR_BIN}/ups schedbackup run ${keep}
EOF
      cat > "$tmr" <<'EOF'
[Unit]
Description=Daily timer for ups automated backup

[Timer]
OnCalendar=daily
Persistent=true

[Install]
WantedBy=timers.target
EOF
      systemctl daemon-reload 2>/dev/null || true
      systemctl enable --now ups-backup.timer 2>/dev/null || true
      ok "Daily backup timer enabled ($tmr, retaining last $keep archives)."
      ;;
    2|run)
      UPS_YES=1 cmd_backup "$(real_home)"
      local bdir
      bdir="$(backup_dir)"
      local -a old_files=()
      mapfile -t old_files < <(ls -t "$bdir"/ups-*.tar.gz 2>/dev/null | tail -n +$((keep + 1)))
      if (( ${#old_files[@]} > 0 )); then
        rm -f "${old_files[@]}"
        ok "Rotated backups (kept latest $keep archives)."
      fi
      ;;
    3|restore)
      local archive="${2:-}"
      [[ -n "$archive" ]] || archive=$(ls -t "$(backup_dir)"/ups-*.tar.gz 2>/dev/null | head -n1 || true)
      [[ -f "$archive" ]] || { err "Backup archive not found."; return 1; }
      confirm "Restore files from $archive to / ?" && run_cmd tar -xzf "$archive" -C / && ok "Backup restored."
      ;;
    4|disable)
      run_cmd systemctl disable --now ups-backup.timer 2>/dev/null || true
      run_cmd rm -f "$svc" "$tmr"
      ok "Scheduled backup timer disabled."
      ;;
    *) return 0 ;;
  esac
}
