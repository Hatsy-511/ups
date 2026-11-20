#!/usr/bin/env bash

app_unit_name(){
  echo "ups-app-$1.service"
}

app_unit_path(){
  echo "${UPS_ETC_DIR}/systemd/system/$(app_unit_name "$1")"
}

app_meta_path(){
  ensure_state_dirs
  echo "${UPS_APPS_DIR}/$1.app"
}

app_health_summary(){
  ensure_state_dirs
  local f count=0 active=0
  for f in "${UPS_APPS_DIR}"/*.app; do
    [[ -f "$f" ]] || continue
    count=$((count+1))
    local APP_NAME="" APP_PORT=""
    . "$f"
    local st
    st=$(systemctl is-active "$(app_unit_name "$APP_NAME")" 2>/dev/null || echo "inactive")
    [[ "$st" == "active" ]] && active=$((active+1))
  done
  if (( count > 0 )); then
    echo "Managed apps: ${active}/${count} active"
  fi
}

cmd_app(){
  local sub="${1:-}" name="${2:-}"
  if [[ -z "$sub" ]]; then
    echo "Application Service Manager (systemd):"
    echo "1) add     — Register a project as an auto-restarting systemd service"
    echo "2) list    — List managed application services and their health"
    echo "3) start   — Start an application service"
    echo "4) stop    — Stop an application service"
    echo "5) status  — View detailed service status"
    echo "6) logs    — View formatted application logs"
    echo "7) remove  — Unregister and remove an application service"
    echo "0) Back"
    ask "Select option" sub "2"
  fi
  case "$sub" in
    1|add)
      need_root || return 1
      local workdir="${3:-}" start_cmd="${4:-}" env_file="${5:-}" port="${6:-}"
      [[ -n "$name" ]] || ask "Application service name (e.g. api, web)" name ""
      name=$(ws_sanitize_name "$name")
      [[ -n "$name" ]] || { err "Invalid application name."; return 1; }
      [[ -n "$workdir" ]] || ask "Working directory" workdir "$(ws_projects_root)/$name"
      workdir="${workdir/#\~/$(real_home)}"
      [[ -n "$start_cmd" ]] || ask "Start command (e.g. npm start, python3 app.py)" start_cmd ""
      [[ -n "$start_cmd" ]] || { err "Start command is required."; return 1; }
      if [[ -z "$env_file" && -z "${3:-}" ]] && (( UPS_YES == 0 )); then
        ask "Optional .env file path (leave empty if none)" env_file "${workdir}/.env"
      fi
      [[ -n "$env_file" && ! -f "$env_file" ]] && env_file=""
      if [[ -z "$port" && -z "${3:-}" ]] && (( UPS_YES == 0 )); then
        ask "Optional HTTP port for health check (leave empty if none)" port ""
      fi
      local unit_file
      unit_file="$(app_unit_path "$name")"
      if (( UPS_DRY_RUN == 1 )); then
        say "${MSG_DRY_RUN_PREFIX} create systemd unit $unit_file for '$name' ($start_cmd)"
        return 0
      fi
      mkdir -p "$(dirname "$unit_file")" "$workdir"
      backup_file_for_undo "$unit_file" "app-add-$name"
      {
        echo "[Unit]"
        echo "Description=ups managed application: $name"
        echo "After=network.target"
        echo ""
        echo "[Service]"
        echo "Type=simple"
        echo "User=$(real_user)"
        echo "WorkingDirectory=$workdir"
        [[ -n "$env_file" ]] && echo "EnvironmentFile=-$env_file"
        echo "ExecStart=/bin/bash -lc $(printf '%q' "$start_cmd")"
        echo "Restart=always"
        echo "RestartSec=3"
        echo ""
        echo "[Install]"
        echo "WantedBy=multi-user.target"
      } > "$unit_file"
      ensure_state_dirs
      {
        printf 'APP_NAME=%q\n' "$name"
        printf 'APP_WORKDIR=%q\n' "$workdir"
        printf 'APP_CMD=%q\n' "$start_cmd"
        printf 'APP_ENV=%q\n' "$env_file"
        printf 'APP_PORT=%q\n' "$port"
      } > "$(app_meta_path "$name")"
      systemctl daemon-reload 2>/dev/null || true
      systemctl enable --now "$(app_unit_name "$name")" 2>/dev/null || true
      ok "Application '$name' registered and started ($(app_unit_name "$name"))."
      ;;
    2|list)
      ensure_state_dirs
      local f found=0
      for f in "${UPS_APPS_DIR}"/*.app; do
        [[ -f "$f" ]] || continue
        found=1
        local APP_NAME="" APP_WORKDIR="" APP_CMD="" APP_PORT=""
        . "$f"
        local st
        st=$(systemctl is-active "$(app_unit_name "$APP_NAME")" 2>/dev/null || echo "inactive")
        printf '  %-16s status=%-10s port=%-6s dir=%s\n' "$APP_NAME" "$st" "${APP_PORT:--}" "$APP_WORKDIR"
      done
      (( found == 0 )) && echo "No managed applications registered yet. Run: ups app add"
      return 0
      ;;
    3|start)
      need_root || return 1
      [[ -n "$name" ]] || ask "Application name to start" name ""
      run_cmd systemctl start "$(app_unit_name "$name")" && ok "Started $name."
      ;;
    4|stop)
      need_root || return 1
      [[ -n "$name" ]] || ask "Application name to stop" name ""
      run_cmd systemctl stop "$(app_unit_name "$name")" && ok "Stopped $name."
      ;;
    5|status)
      [[ -n "$name" ]] || ask "Application name" name ""
      systemctl status "$(app_unit_name "$name")" --no-pager 2>/dev/null || true
      ;;
    6|logs)
      [[ -n "$name" ]] || ask "Application name" name ""
      journalctl -u "$(app_unit_name "$name")" -n 50 --no-pager 2>/dev/null | ups_pager
      ;;
    7|remove|rm)
      need_root || return 1
      [[ -n "$name" ]] || ask "Application name to remove" name ""
      confirm "Stop and remove systemd service for '$name'?" || return 0
      run_cmd systemctl disable --now "$(app_unit_name "$name")" 2>/dev/null || true
      run_cmd rm -f "$(app_unit_path "$name")" "$(app_meta_path "$name")"
      run_cmd systemctl daemon-reload 2>/dev/null || true
      ok "Removed application service '$name'."
      ;;
    *) return 0 ;;
  esac
}

cmd_proxy(){
  need_root || return 1
  local domain="${1:-}" port="${2:-}"
  if [[ -z "$domain" ]]; then
    echo "HTTPS Reverse Proxy Manager (Caddy):"
    ask "Domain name (e.g. app.example.com)" domain ""
  fi
  [[ -n "$domain" ]] || return 0
  [[ -n "$port" ]] || ask "Local application port (e.g. 3000, 8080)" port "3000"
  [[ "$port" =~ ^[0-9]{1,5}$ ]] || { err "Invalid port number: $port"; return 1; }
  if ! command -v caddy >/dev/null 2>&1; then
    apt_up
    apt_in caddy || return 1
  fi
  local cfile="${UPS_ETC_DIR}/caddy/Caddyfile"
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} configure $domain -> 127.0.0.1:$port in $cfile and reload caddy"
    return 0
  fi
  mkdir -p "$(dirname "$cfile")"
  touch "$cfile"
  backup_file_for_undo "$cfile" "proxy-$domain"
  if ! grep -qF "$domain {" "$cfile" 2>/dev/null; then
    cat >> "$cfile" <<EOF

$domain {
    reverse_proxy 127.0.0.1:$port
}
EOF
  fi
  systemctl enable --now caddy 2>/dev/null || true
  systemctl reload caddy 2>/dev/null || systemctl restart caddy 2>/dev/null || true
  ok "Caddy configured: https://$domain -> 127.0.0.1:$port"
  if command -v ufw >/dev/null 2>&1; then
    if confirm "Open HTTP (80/tcp) and HTTPS (443/tcp) in UFW firewall for Caddy?"; then
      run_cmd ufw allow 80/tcp
      run_cmd ufw allow 443/tcp
      ok "Ports 80/tcp and 443/tcp opened in UFW."
    fi
  fi
}
