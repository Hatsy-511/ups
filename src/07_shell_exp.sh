#!/usr/bin/env bash

UPS_RC_START=": '__ups_comfort_start__'"
UPS_RC_END=": '__ups_comfort_end__'"

cmd_prompt(){
  local last_rc="${1:-0}" dur_ms="${2:-0}"
  local host dir branch="" env_tag="" rc_sym="✓"
  host="${HOSTNAME:-$(hostname -s 2>/dev/null || echo vps)}"
  dir="${PWD/#$HOME/\~}"
  if [[ "$dir" != "~" && "$dir" != "/" ]]; then
    local parent base
    base=$(basename "$dir")
    parent=$(basename "$(dirname "$dir")")
    if [[ "$parent" != "/" && "$parent" != "~" && "$parent" != "." ]]; then
      dir="…/${parent}/${base}"
    fi
  fi
  if [[ -d .git ]] || git rev-parse --git-dir >/dev/null 2>&1; then
    branch=$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null || true)
  fi
  if [[ -n "${VIRTUAL_ENV:-}" ]]; then
    env_tag="py:$(basename "$VIRTUAL_ENV")"
  elif [[ -f package.json ]]; then
    env_tag="node"
  fi
  local dur_str=""
  if (( dur_ms >= 2000 )); then
    dur_str="$((dur_ms / 1000))s"
  fi
  if (( last_rc != 0 )); then
    rc_sym="✗:${last_rc}"
  fi
  if [[ -n "${NO_COLOR:-}" || "${UPS_THEME:-}" == "mono-plain" ]]; then
    printf '%s %s%s%s%s (%s) ❯ ' \
      "$host" \
      "$dir" \
      "${branch:+ · git:$branch}" \
      "${env_tag:+ · $env_tag}" \
      "${dur_str:+ · $dur_str}" \
      "$rc_sym"
  else
    local c_rc="$GREEN"
    (( last_rc != 0 )) && c_rc="$RED"
    printf '%b%s%b %b%s%b%s%s%s %b%s%b ❯ ' \
      "$DIM" "$host" "$NC" \
      "$BOLD" "$dir" "$NC" \
      "${branch:+ · ‹$branch›}" \
      "${env_tag:+ · [$env_tag]}" \
      "${dur_str:+ · $dur_str}" \
      "$c_rc" "$rc_sym" "$NC"
  fi
}

shell_bashrc_block(){
  cat <<'EOF'
export HISTSIZE=50000
export HISTFILESIZE=100000
export HISTCONTROL=ignoreboth:erasedups
shopt -s histappend 2>/dev/null || true

alias ll='ls -lahF --color=auto'
alias la='ls -A'
alias ..='cd ..'
alias ...='cd ../..'
alias g='git'
alias gs='git status -sb'
alias gl='git log --oneline -n 15'
alias gd='git diff'
alias ta='tmux attach || tmux new -s main'
alias u='ups'
alias ug='ups go'
alias un='ups new'

command -v batcat >/dev/null 2>&1 && alias bat='batcat'
command -v fdfind >/dev/null 2>&1 && alias fd='fdfind'
command -v eza >/dev/null 2>&1 && alias ls='eza --group-directories-first'
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init bash)"

__ups_cmd_start_ms=0
__ups_preexec(){
  [[ "${BASH_COMMAND:-}" == "__ups_prompt_cmd" ]] && return
  if (( __ups_cmd_start_ms == 0 )); then
    __ups_cmd_start_ms=$(( ${EPOCHREALTIME//[.,]/} / 1000 )) 2>/dev/null || __ups_cmd_start_ms=$(( SECONDS * 1000 ))
  fi
}
trap '__ups_preexec' DEBUG

__ups_prompt_cmd(){
  local rc=$?
  local now_ms dur=0
  now_ms=$(( ${EPOCHREALTIME//[.,]/} / 1000 )) 2>/dev/null || now_ms=$(( SECONDS * 1000 ))
  if (( __ups_cmd_start_ms > 0 && now_ms >= __ups_cmd_start_ms )); then
    dur=$(( now_ms - __ups_cmd_start_ms ))
  fi
  __ups_cmd_start_ms=0
  if command -v ups >/dev/null 2>&1; then
    PS1="$(ups prompt "$rc" "$dur")"
  else
    PS1="\u@\h:\w\$ "
  fi
}
PROMPT_COMMAND="__ups_prompt_cmd"
EOF
}

shell_inputrc_block(){
  cat <<'EOF'
set enable-bracketed-paste on
set completion-ignore-case on
set show-all-if-ambiguous on
"\e[A": history-search-backward
"\e[B": history-search-forward
EOF
}

shell_install_blocks(){
  local home rcfile inprc
  home="$(real_home)"
  rcfile="${home}/.bashrc"
  inprc="${home}/.inputrc"
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} install reversible comfort blocks in $rcfile and $inprc"
    return 0
  fi
  touch "$rcfile" "$inprc"
  backup_file_for_undo "$rcfile" "shell-comfort-bashrc"
  backup_file_for_undo "$inprc" "shell-comfort-inputrc"
  local tmp
  tmp=$(mktemp)
  awk -v s="$UPS_RC_START" -v e="$UPS_RC_END" '$0==s{skip=1;next} $0==e{skip=0;next} !skip{print}' "$rcfile" > "$tmp"
  {
    echo "$UPS_RC_START"
    shell_bashrc_block
    echo "$UPS_RC_END"
  } >> "$tmp"
  mv "$tmp" "$rcfile"

  tmp=$(mktemp)
  awk -v s="$UPS_RC_START" -v e="$UPS_RC_END" '$0==s{skip=1;next} $0==e{skip=0;next} !skip{print}' "$inprc" > "$tmp"
  {
    echo "$UPS_RC_START"
    shell_inputrc_block
    echo "$UPS_RC_END"
  } >> "$tmp"
  mv "$tmp" "$inprc"

  chown "$(real_user):" "$rcfile" "$inprc" 2>/dev/null || true
  ok "Shell comfort blocks installed in $rcfile and $inprc."
}

shell_remove_blocks(){
  local home rcfile inprc
  home="$(real_home)"
  rcfile="${home}/.bashrc"
  inprc="${home}/.inputrc"
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} remove comfort blocks from $rcfile and $inprc"
    return 0
  fi
  local f tmp
  for f in "$rcfile" "$inprc"; do
    [[ -f "$f" ]] || continue
    backup_file_for_undo "$f" "shell-comfort-remove"
    tmp=$(mktemp)
    awk -v s="$UPS_RC_START" -v e="$UPS_RC_END" '$0==s{skip=1;next} $0==e{skip=0;next} !skip{print}' "$f" > "$tmp"
    mv "$tmp" "$f"
    chown "$(real_user):" "$f" 2>/dev/null || true
  done
  ok "Shell comfort blocks cleanly removed from $rcfile and $inprc."
}

shell_install_packages(){
  need_root || return 1
  apt_up
  apt_in fzf ripgrep fd-find bat btop ncdu jq bash-completion
  apt_in zoxide eza tldr 2>/dev/null || warn "Some optional packages (zoxide/eza/tldr) are not in default apt repos; core pack installed."
  ok "CLI comfort utilities installed."
}

cmd_theme(){
  local choice="${1:-}"
  if [[ -z "$choice" ]]; then
    echo "Available visual themes (all use safe monochrome symbols; no Nerd Font required):"
    echo "1) soft         (Soft ANSI colors — default)"
    echo "2) mono-high    (Monochrome high contrast bold)"
    echo "3) mono-dim     (Monochrome subtle dim & bold)"
    echo "4) mono-classic (Monochrome classic plain)"
    ask "Select theme (1-4 or name)" choice "1"
  fi
  case "$choice" in
    1|soft) UPS_THEME="soft" ;;
    2|mono-high) UPS_THEME="mono-high" ;;
    3|mono-dim) UPS_THEME="mono-dim" ;;
    4|mono-classic|mono-plain) UPS_THEME="mono-classic" ;;
    *) err "Unknown theme: $choice"; return 1 ;;
  esac
  apply_theme "$UPS_THEME"
  if (( UPS_DRY_RUN == 0 )); then
    save_ups_conf_kv "UPS_THEME" "$UPS_THEME" 2>/dev/null || true
  fi
  ok "Active theme set to: $UPS_THEME"
}

cmd_copy(){
  local text="${1:-}"
  if [[ -z "$text" && -t 0 ]]; then
    read -r -p "Text or URL to copy to mobile clipboard: " text || return 1
  fi
  osc52_copy "$text" && ok "Copied to mobile clipboard via OSC52."
}

cmd_shell(){
  local sub="${1:-}"
  if [[ -z "$sub" ]]; then
    echo "Shell Experience & Comfort Pack:"
    echo "1) Install reversible prompt, aliases & bracketed paste (.bashrc / .inputrc)"
    echo "2) Install CLI comfort packages (fzf, ripgrep, fd, bat, btop, ncdu, zoxide, eza)"
    echo "3) Remove comfort configuration blocks (restore original .bashrc / .inputrc)"
    echo "4) Switch visual theme (current: ${UPS_THEME:-soft})"
    echo "5) Copy text/URL to mobile clipboard (OSC52)"
    echo "0) Back"
    ask "Select option" sub "1"
  fi
  case "$sub" in
    1|install) shell_install_blocks ;;
    2|packages|pkgs) shell_install_packages ;;
    3|remove|uninstall) shell_remove_blocks ;;
    4|theme) shift 2>/dev/null || true; cmd_theme "${1:-}" ;;
    5|copy) shift 2>/dev/null || true; cmd_copy "${1:-}" ;;
    *) return 0 ;;
  esac
}
