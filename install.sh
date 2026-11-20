#!/usr/bin/env bash
set -euo pipefail

UPS_REPO="${UPS_REPO:-ups-cli/ups}"
UPS_BRANCH="${UPS_BRANCH:-main}"
UPS_BASE_URL="${UPS_BASE_URL:-https://raw.githubusercontent.com/${UPS_REPO}/${UPS_BRANCH}}"
UPS_INSTALL_DIR="${UPS_INSTALL_DIR:-/usr/local/bin}"

tmp_bin=$(mktemp)
tmp_sum=$(mktemp)
trap 'rm -f "$tmp_bin" "$tmp_sum"' EXIT

curl -fsSL "${UPS_BASE_URL}/ups" -o "$tmp_bin"
curl -fsSL "${UPS_BASE_URL}/ups.sha256" -o "$tmp_sum"

expected_sum=$(awk '{print $1; exit}' "$tmp_sum")
actual_sum=$(sha256sum "$tmp_bin" | awk '{print $1}')

if [[ -z "$expected_sum" || "$expected_sum" != "$actual_sum" ]]; then
  echo "✗ Checksum verification failed (expected ${expected_sum:-none}, got ${actual_sum:-none})." >&2
  exit 1
fi

head -n1 "$tmp_bin" | grep -q '^#!/usr/bin/env bash' && bash -n "$tmp_bin"

mkdir -p "$UPS_INSTALL_DIR"
install -m 755 "$tmp_bin" "${UPS_INSTALL_DIR}/ups"
echo "✓ ups installed to ${UPS_INSTALL_DIR}/ups (SHA-256 verified: ${actual_sum})."
