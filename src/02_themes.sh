#!/usr/bin/env bash

RED=""
GREEN=""
YELLOW=""
CYAN=""
BOLD=""
DIM=""
NC=""
SEL=""
UPS_THEME_ACTIVE="soft"

apply_theme(){
  local t="${1:-${UPS_THEME:-soft}}"
  if [[ -n "${NO_COLOR:-}" ]]; then
    t="mono-plain"
  fi
  UPS_THEME_ACTIVE="$t"
  SEL='\033[7m'
  case "$t" in
    mono-high)
      RED='\033[1m'
      GREEN='\033[1m'
      YELLOW='\033[1m'
      CYAN='\033[1m'
      BOLD='\033[1m'
      DIM='\033[0m'
      NC='\033[0m'
      ;;
    mono-dim)
      RED='\033[1m'
      GREEN='\033[0m'
      YELLOW='\033[2m'
      CYAN='\033[1m'
      BOLD='\033[1m'
      DIM='\033[2m'
      NC='\033[0m'
      ;;
    mono-plain|mono-classic)
      SEL=''
      RED=''
      GREEN=''
      YELLOW=''
      CYAN=''
      BOLD='\033[1m'
      DIM='\033[2m'
      NC='\033[0m'
      if [[ -n "${NO_COLOR:-}" ]]; then
        BOLD=''
        DIM=''
        NC=''
      fi
      ;;
    soft|*)
      RED='\033[0;31m'
      GREEN='\033[0;32m'
      YELLOW='\033[1;33m'
      CYAN='\033[0;36m'
      BOLD='\033[1m'
      DIM='\033[2m'
      NC='\033[0m'
      ;;
  esac
}

apply_theme "${UPS_THEME:-soft}"

osc52_copy(){
  local text="${1:-}"
  if [[ -z "$text" && ! -t 0 ]]; then
    text=$(cat)
  fi
  [[ -n "$text" ]] || return 1
  local b64
  b64=$(printf '%s' "$text" | base64 | tr -d '\r\n')
  if [[ -n "${TMUX:-}" ]]; then
    printf '\033Ptmux;\033\033]52;c;%s\a\033\\' "$b64"
  else
    printf '\033]52;c;%s\a' "$b64"
  fi
}

format_url_box(){
  local url="$1" label="${2:-Authentication / Action URL}"
  echo
  echo -e "${BOLD}▸ ${label}${NC}"
  echo "  ${url}"
  if [[ -t 1 ]]; then
    osc52_copy "$url" 2>/dev/null || true
    echo -e "${DIM}  (Copied to device clipboard via OSC52 if supported by Termius)${NC}"
  fi
  echo
}

ups_pager(){
  local lines=0 max_rows
  max_rows=$(tput lines 2>/dev/null || echo 24)
  local tmp
  tmp=$(mktemp)
  cat > "$tmp"
  lines=$(wc -l < "$tmp")
  if [[ -t 1 && -z "${UPS_NOPAGER:-}" ]] && (( lines > max_rows - 2 )); then
    if command -v less >/dev/null 2>&1; then
      LESS="-R -F -X -Q" less "$tmp"
    else
      cat "$tmp"
    fi
  else
    cat "$tmp"
  fi
  rm -f "$tmp"
}
