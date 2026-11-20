#!/usr/bin/env bash

ws_projects_root(){
  echo "${UPS_PROJECTS_DIR:-$(real_home)/projects}"
}

ws_sanitize_name(){
  printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-' | sed 's/^-*//;s/-*$//'
}

ws_meta_file(){
  ensure_state_dirs
  echo "${UPS_WS_DIR}/$1.ws"
}

ws_save_meta(){
  local name="$1" path="$2" agent="${3:-${UPS_LAST_AGENT:-agy}}" repo="${4:-}"
  ensure_state_dirs
  local mf
  mf="$(ws_meta_file "$name")"
  {
    printf 'WS_NAME=%q\n' "$name"
    printf 'WS_PATH=%q\n' "$path"
    printf 'WS_AGENT=%q\n' "$agent"
    printf 'WS_REPO=%q\n' "$repo"
    printf 'WS_UPDATED=%q\n' "$(date +%s)"
  } > "$mf"
  UPS_LAST_WORKSPACE="$name"
  UPS_LAST_AGENT="$agent"
  save_ups_conf_kv "UPS_LAST_WORKSPACE" "$name" 2>/dev/null || true
  save_ups_conf_kv "UPS_LAST_AGENT" "$agent" 2>/dev/null || true
}

ws_list_names(){
  ensure_state_dirs
  local f pr d bn
  local -A seen=()
  for f in "${UPS_WS_DIR}"/*.ws; do
    [[ -f "$f" ]] || continue
    bn="$(basename "$f" .ws)"
    seen["$bn"]=1
    echo "$bn"
  done
  pr="$(ws_projects_root)"
  if [[ -d "$pr" ]]; then
    for d in "$pr"/*/; do
      [[ -d "$d" ]] || continue
      bn="$(basename "${d%/}")"
      [[ -n "${seen[$bn]:-}" ]] || echo "$bn"
    done
  fi
}

ws_tmux_running(){
  local name="$1"
  runas tmux has-session -t "$name" 2>/dev/null
}

ws_active_agent_in_session(){
  local name="$1" cmds
  ws_tmux_running "$name" || return 1
  cmds=$(runas tmux list-panes -t "$name" -F '#{pane_current_command} #{pane_title}' 2>/dev/null || true)
  if echo "$cmds" | grep -qiE '\b(agy|claude|antigravity)\b'; then
    echo "$cmds" | grep -oiE '\b(agy|claude|antigravity)\b' | head -n1
    return 0
  fi
  return 1
}

ws_summary_line(){
  local count=0 running=0 n
  while IFS= read -r n; do
    [[ -n "$n" ]] || continue
    count=$((count+1))
    ws_tmux_running "$n" && running=$((running+1))
  done < <(ws_list_names)
  local last="${UPS_LAST_WORKSPACE:-none}"
  echo "ws ${count} (${running} live) · last: ${last}"
}

ws_attach_or_create(){
  local name="$1" path="$2" agent="${3:-}"
  command -v tmux >/dev/null || apt_in tmux || return 1
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} start/attach tmux session '$name' in '$path' ${agent:+(agent: $agent)}"
    return 0
  fi
  runas mkdir -p "$path"
  chown "$(real_user):" "$path" 2>/dev/null || true
  if ! ws_tmux_running "$name"; then
    if [[ -n "$agent" && "$agent" != "none" ]]; then
      runas tmux new-session -d -s "$name" -c "$path"
      runas tmux send-keys -t "$name" "export PATH=\"$(real_home)/.local/bin:\$PATH\"; $agent" C-m
    else
      runas tmux new-session -d -s "$name" -c "$path"
    fi
  elif [[ -n "$agent" && "$agent" != "none" ]]; then
    if ! ws_active_agent_in_session "$name" >/dev/null; then
      runas tmux send-keys -t "$name" "export PATH=\"$(real_home)/.local/bin:\$PATH\"; $agent" C-m
    fi
  fi
  ws_save_meta "$name" "$path" "${agent:-${UPS_LAST_AGENT:-agy}}"
  if [[ -n "${UPS_NO_ATTACH:-}" || ! -t 0 ]]; then
    ok "Workspace '$name' is ready in tmux (path: $path)."
    return 0
  fi
  if [[ -n "${TMUX:-}" ]]; then
    runas tmux switch-client -t "$name"
  else
    runas tmux attach-session -t "$name"
  fi
}

cmd_new(){
  local raw_name="${1:-}" repo="${2:-}" agent="${3:-}"
  if [[ -z "$raw_name" ]]; then
    ask "New workspace name" raw_name ""
  fi
  local name
  name="$(ws_sanitize_name "$raw_name")"
  [[ -n "$name" ]] || { err "Workspace name cannot be empty."; return 1; }
  local path
  path="$(ws_projects_root)/$name"
  if [[ -z "$repo" && -z "${1:-}" ]] && (( UPS_YES == 0 )); then
    ask "GitHub repository to clone (owner/repo, https URL, or ENTER for empty folder)" repo ""
  fi
  if [[ -z "$agent" ]]; then
    if (( UPS_YES == 1 )); then
      agent="${UPS_LAST_AGENT:-none}"
    elif [[ -z "${1:-}" ]]; then
      local ach
      echo "Launch coding agent inside workspace?"
      echo "1) Antigravity CLI (agy)   2) Claude Code (claude)   3) Shell only (none)"
      ask "Select option" ach "1"
      case "$ach" in
        1|agy) agent="agy" ;;
        2|claude) agent="claude" ;;
        *) agent="none" ;;
      esac
    else
      agent="none"
    fi
  fi
  run_cmd runas mkdir -p "$(ws_projects_root)"
  if [[ -n "$repo" ]]; then
    [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && repo="https://github.com/$repo"
    if [[ ! -d "$path/.git" ]]; then
      spin "Cloning $repo into $path" runas git clone "$repo" "$path" || return 1
    fi
  else
    run_cmd runas mkdir -p "$path"
  fi
  ws_save_meta "$name" "$path" "$agent" "$repo"
  ws_attach_or_create "$name" "$path" "$agent"
}

cmd_ws_new(){
  cmd_new "$@"
}

cmd_go(){
  local name="${1:-}"
  local -a names=()
  local n
  while IFS= read -r n; do
    [[ -n "$n" ]] && names+=("$n")
  done < <(ws_list_names)
  if [[ -z "$name" ]]; then
    if (( ${#names[@]} == 0 )); then
      warn "No workspaces exist yet. Let's create one."
      cmd_new
      return $?
    fi
    if (( UPS_YES == 1 )) && [[ -n "${UPS_LAST_WORKSPACE:-}" ]]; then
      name="$UPS_LAST_WORKSPACE"
    else
      echo "Available workspaces:"
      local i st ag
      for i in "${!names[@]}"; do
        n="${names[i]}"
        if ws_tmux_running "$n"; then
          ag="$(ws_active_agent_in_session "$n" || echo "shell")"
          st="${GREEN}● live ($ag)${NC}"
        else
          st="${DIM}○ stopped${NC}"
        fi
        printf ' %2d) %-18s %b\n' "$((i+1))" "$n" "$st"
      done
      local pick
      ask "Select number or type workspace name" pick "1"
      if [[ "$pick" =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= ${#names[@]} )); then
        name="${names[$((pick-1))]}"
      else
        name="$(ws_sanitize_name "$pick")"
      fi
    fi
  fi
  [[ -n "$name" ]] || return 1
  local WS_NAME="$name" WS_PATH="$(ws_projects_root)/$name" WS_AGENT="${UPS_LAST_AGENT:-none}" WS_REPO=""
  local mf
  mf="$(ws_meta_file "$name")"
  [[ -f "$mf" ]] && . "$mf"
  ws_attach_or_create "$name" "$WS_PATH" "$WS_AGENT"
}

cmd_ws_go(){
  cmd_go "$@"
}

cmd_ws_launch(){
  local agent="${1:-}" folder="${2:-}" name
  if [[ -z "$agent" ]]; then
    echo "Select coding agent to launch:"
    echo "1) Antigravity CLI (agy)"
    echo "2) Claude Code (claude)"
    local ch
    ask "Select agent" ch "1"
    case "$ch" in
      2|claude) agent="claude" ;;
      *) agent="agy" ;;
    esac
  fi
  if [[ -z "$folder" ]]; then
    local def_folder
    def_folder="$(ws_projects_root)/${UPS_LAST_WORKSPACE:-main}"
    ask "Project folder path" folder "$def_folder"
  fi
  folder="${folder/#\~/$(real_home)}"
  name="$(ws_sanitize_name "$(basename "$folder")")"
  [[ -n "$name" ]] || name="agent"
  ws_save_meta "$name" "$folder" "$agent"
  ws_attach_or_create "$name" "$folder" "$agent"
}

cmd_ws_sessions(){
  local action="${1:-}" target="${2:-}" newname="${3:-}"
  echo "--- Active tmux sessions & workspaces ---"
  local -a names=()
  local n st ag
  while IFS= read -r n; do
    [[ -n "$n" ]] && names+=("$n")
  done < <(ws_list_names)
  if runas tmux list-sessions >/dev/null 2>&1; then
    while IFS=: read -r n _; do
      [[ -n "$n" ]] || continue
      if ! printf '%s\n' "${names[@]}" | grep -qxF "$n"; then
        names+=("$n")
      fi
    done < <(runas tmux list-sessions 2>/dev/null)
  fi
  if (( ${#names[@]} == 0 )); then
    echo "No workspaces or active tmux sessions found."
  else
    local i
    for i in "${!names[@]}"; do
      n="${names[i]}"
      if ws_tmux_running "$n"; then
        ag="$(ws_active_agent_in_session "$n" || echo "shell")"
        st="${GREEN}● running ($ag)${NC}"
      else
        st="${DIM}○ inactive${NC}"
      fi
      printf ' %2d) %-18s %b\n' "$((i+1))" "$n" "$st"
    done
  fi
  echo
  echo "1) Attach to session   2) Rename session   3) Close (kill) session   4) Send tmux action   0) Back"
  [[ -n "$action" ]] || ask "Select option" action "0"
  case "$action" in
    1|attach)
      [[ -n "$target" ]] || ask "Session name to attach" target "${UPS_LAST_WORKSPACE:-}"
      [[ -n "$target" ]] && cmd_go "$target"
      ;;
    2|rename)
      [[ -n "$target" ]] || ask "Current session name" target ""
      [[ -n "$newname" ]] || ask "New session name" newname ""
      newname="$(ws_sanitize_name "$newname")"
      [[ -n "$target" && -n "$newname" ]] || return 1
      if ws_tmux_running "$target"; then
        run_cmd runas tmux rename-session -t "$target" "$newname"
      fi
      if [[ -f "$(ws_meta_file "$target")" ]]; then
        mv "$(ws_meta_file "$target")" "$(ws_meta_file "$newname")"
        sed -i "s/^WS_NAME=.*/WS_NAME=${newname}/" "$(ws_meta_file "$newname")" 2>/dev/null || true
      fi
      if [[ -d "$(ws_projects_root)/$target" && ! -e "$(ws_projects_root)/$newname" ]]; then
        mv "$(ws_projects_root)/$target" "$(ws_projects_root)/$newname" 2>/dev/null || true
      fi
      ok "Renamed workspace/session '$target' to '$newname'."
      ;;
    3|kill|close)
      [[ -n "$target" ]] || ask "Session name to close" target ""
      [[ -n "$target" ]] || return 1
      confirm "Close running tmux session '$target'? (Project files remain intact)" || return 0
      run_cmd runas tmux kill-session -t "$target" && ok "Closed tmux session '$target'."
      ;;
    4|tmuxmenu)
      [[ -n "$target" ]] || ask "Target session" target "${UPS_LAST_WORKSPACE:-}"
      echo "1) New window   2) Next window   3) Split horizontal   4) Detach client"
      local ta
      ask "Action" ta "1"
      case "$ta" in
        1) run_cmd runas tmux new-window -t "$target" ;;
        2) run_cmd runas tmux next-window -t "$target" ;;
        3) run_cmd runas tmux split-window -v -t "$target" ;;
        4) run_cmd runas tmux detach-client -s "$target" ;;
      esac
      ;;
    *) return 0 ;;
  esac
}

ws_autoattach_snippet(){
  cat <<'EOF'
if [[ -n "${SSH_CONNECTION:-}" && -z "${TMUX:-}" && -t 0 && -z "${UPS_NO_AUTOATTACH:-}" ]]; then
  if command -v ups >/dev/null 2>&1; then
    ups go "${UPS_LAST_WORKSPACE:-}"
  fi
fi
EOF
}

cmd_ws_autoattach(){
  local mode="${1:-}"
  local rcfile="$(real_home)/.bashrc"
  local b_start=": '__ups_autoattach_start__'"
  local b_end=": '__ups_autoattach_end__'"
  if [[ -z "$mode" ]]; then
    if grep -qF "$b_start" "$rcfile" 2>/dev/null; then
      echo "SSH auto-attach is currently: ENABLED"
      confirm "Disable SSH auto-attach?" && mode="off" || return 0
    else
      echo "SSH auto-attach is currently: DISABLED"
      confirm "Enable SSH auto-attach on login?" && mode="on" || return 0
    fi
  fi
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} set SSH auto-attach=$mode in $rcfile"
    return 0
  fi
  touch "$rcfile"
  backup_file_for_undo "$rcfile" "ws-autoattach"
  local tmp
  tmp=$(mktemp)
  awk -v s="$b_start" -v e="$b_end" '$0==s{skip=1;next} $0==e{skip=0;next} !skip{print}' "$rcfile" > "$tmp"
  if [[ "$mode" == "on" || "$mode" == "enable" || "$mode" == "1" ]]; then
    {
      echo "$b_start"
      ws_autoattach_snippet
      echo "$b_end"
    } >> "$tmp"
    UPS_AUTO_ATTACH=1
    save_ups_conf_kv "UPS_AUTO_ATTACH" "1" 2>/dev/null || true
    mv "$tmp" "$rcfile"
    chown "$(real_user):" "$rcfile" 2>/dev/null || true
    ok "SSH auto-attach enabled in $rcfile."
  else
    UPS_AUTO_ATTACH=0
    save_ups_conf_kv "UPS_AUTO_ATTACH" "0" 2>/dev/null || true
    mv "$tmp" "$rcfile"
    chown "$(real_user):" "$rcfile" 2>/dev/null || true
    ok "SSH auto-attach disabled and cleanly removed from $rcfile."
  fi
}
