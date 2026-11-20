#!/usr/bin/env bash

usage_help(){
  parse_menu
  local c i
  echo "ups v$UPS_VERSION — ${UPS_TAGLINE}"
  echo "usage: ups [--dry-run] [--yes] [--no-anim] [--theme <name>] [command] [args...]"
  echo "       ups                 open interactive menu"
  echo "       ups new <name>      create workspace + tmux + optional coding agent"
  echo "       ups go [name]       resume or attach to a workspace"
  echo "       ups palette [query] search commands, workspaces, and skills"
  for ((c=0; c<${#CAT_TITLE[@]}; c++)); do
    echo
    echo "${CAT_ICON[c]} ${CAT_TITLE[c]}"
    for i in "${!ITEM_CMD[@]}"; do
      [[ "${ITEM_CAT[i]}" == "$c" ]] && printf '  %-14s %s\n' "${ITEM_CMD[i]}" "${ITEM_LABEL[i]}"
    done
  done
  printf '\n  %-14s %s\n' uninstall "Remove ups from this system"
}

main(){
  local -a args=()
  while (( $# > 0 )); do
    case "$1" in
      --dry-run|-n)
        UPS_DRY_RUN=1
        shift
        ;;
      --yes|-y)
        UPS_YES=1
        shift
        ;;
      --no-anim)
        UPS_NOANIM=1
        shift
        ;;
      --theme)
        UPS_THEME="${2:-soft}"
        apply_theme "$UPS_THEME"
        shift 2 || shift
        ;;
      --theme=*)
        UPS_THEME="${1#*=}"
        apply_theme "$UPS_THEME"
        shift
        ;;
      *)
        args+=("$1")
        shift
        ;;
    esac
  done
  set -- "${args[@]}"

  local cmd="${1:-menu}"
  case "$cmd" in
    -h|--help|help)
      usage_help
      return 0
      ;;
    -v|--version|version)
      echo "ups $UPS_VERSION"
      return 0
      ;;
    menu)
      menu
      return 0
      ;;
    /)
      shift || true
      cmd_palette "$@"
      return $?
      ;;
  esac
  if declare -F "cmd_$cmd" >/dev/null; then
    shift
    "cmd_$cmd" "$@"
  else
    err "${MSG_UNKNOWN_CMD} $cmd"
    echo "Next step: run 'ups --help' or 'ups / $cmd' to search available commands." >&2
    return 1
  fi
}

trap 'echo; warn "${MSG_CANCELLED}"' INT
trap '[[ -t 1 ]] && tput cnorm 2>/dev/null || true' EXIT

if [[ $EUID -ne 0 && -z "${UPS_TEST_MODE:-}" ]]; then
  case "${1:-}" in
    -h|--help|help|-v|--version|version|prompt|copy|new|go|ws_*|palette|/|--*) ;;
    *)
      if command -v sudo >/dev/null && id -nG 2>/dev/null | tr ' ' '\n' | grep -qx sudo; then
        exec sudo -E "$0" "$@"
      fi
      warn "${MSG_LIMITED_MODE}"
      ;;
  esac
fi

main "$@"
