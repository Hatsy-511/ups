#!/usr/bin/env bash
set -uo pipefail

UPS_VERSION="2.0.0"

if [[ "${1:-}" == "prompt" ]]; then
  last_rc="${2:-0}"
  dur_ms="${3:-0}"
  host="${HOSTNAME:-vps}"
  dir="${PWD/#$HOME/\~}"
  if [[ "$dir" != "~" && "$dir" != "/" ]]; then
    base="${dir##*/}"
    rem="${dir%/*}"
    parent="${rem##*/}"
    if [[ -n "$parent" && "$parent" != "~" && "$parent" != "." ]]; then
      dir="…/${parent}/${base}"
    fi
  fi
  branch=""
  if [[ -f .git/HEAD ]]; then
    read -r head_ref < .git/HEAD 2>/dev/null || true
    if [[ "$head_ref" == ref:* ]]; then
      branch="${head_ref#ref: refs/heads/}"
    else
      branch="${head_ref:0:7}"
    fi
  fi
  env_tag=""
  if [[ -n "${VIRTUAL_ENV:-}" ]]; then
    env_tag="py:${VIRTUAL_ENV##*/}"
  elif [[ -f package.json ]]; then
    env_tag="node"
  fi
  dur_str=""
  (( dur_ms >= 2000 )) && dur_str="$((dur_ms / 1000))s"
  rc_sym="✓"
  (( last_rc != 0 )) && rc_sym="✗:${last_rc}"
  if [[ -n "${NO_COLOR:-}" || "${UPS_THEME:-}" == "mono-plain" ]]; then
    printf '%s %s%s%s%s (%s) ❯ ' "$host" "$dir" "${branch:+ · git:$branch}" "${env_tag:+ · $env_tag}" "${dur_str:+ · $dur_str}" "$rc_sym"
  else
    c_rc='\033[0;32m'
    (( last_rc != 0 )) && c_rc='\033[0;31m'
    printf '\033[2m%s\033[0m \033[1m%s\033[0m%s%s%s %b%s\033[0m ❯ ' "$host" "$dir" "${branch:+ · ‹$branch›}" "${env_tag:+ · [$env_tag]}" "${dur_str:+ · $dur_str}" "$c_rc" "$rc_sym"
  fi
  exit 0
fi

UPS_REPO="${UPS_REPO:-}"
UPS_BRANCH="${UPS_BRANCH:-main}"
UPS_ETC_DIR="${UPS_ETC_DIR:-/etc}"
UPS_VAR_DIR="${UPS_VAR_DIR:-/var}"
UPS_USR_BIN="${UPS_USR_BIN:-/usr/local/bin}"
UPS_CONF_FILE="${UPS_CONF_FILE:-${UPS_ETC_DIR}/ups.conf}"
[[ -f "$UPS_CONF_FILE" ]] && . "$UPS_CONF_FILE"

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a

UPS_DRY_RUN="${UPS_DRY_RUN:-0}"
UPS_YES="${UPS_YES:-0}"
UPS_NOANIM="${UPS_NOANIM:-}"
UPS_THEME="${UPS_THEME:-soft}"
UPS_EXPIRY_DATE="${UPS_EXPIRY_DATE:-}"
UPS_AUTO_ATTACH="${UPS_AUTO_ATTACH:-0}"
UPS_LAST_WORKSPACE="${UPS_LAST_WORKSPACE:-}"
UPS_LAST_AGENT="${UPS_LAST_AGENT:-agy}"

if [[ $EUID -eq 0 && -z "${UPS_TEST_MODE:-}" ]]; then
  UPS_LOG="${UPS_LOG:-${UPS_VAR_DIR}/log/ups.log}"
  UPS_STATE_DIR="${UPS_STATE_DIR:-${UPS_VAR_DIR}/lib/ups}"
else
  UPS_LOG="${UPS_LOG:-/tmp/ups-$(id -un).log}"
  UPS_STATE_DIR="${UPS_STATE_DIR:-/tmp/ups-state-$(id -un)}"
fi
UPS_JOURNAL_DIR="${UPS_STATE_DIR}/journal"
UPS_WS_DIR="${UPS_STATE_DIR}/workspaces"
UPS_APPS_DIR="${UPS_STATE_DIR}/apps"
UPS_USERS_DIR="${UPS_STATE_DIR}/users"
