#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_FILE="${ROOT_DIR}/ups"

{
  echo "#!/usr/bin/env bash"
  for src in "${ROOT_DIR}"/src/*.sh; do
    tail -n +2 "$src"
    echo ""
  done
} > "$OUT_FILE"

chmod 755 "$OUT_FILE"
bash -n "$OUT_FILE"
sha256sum "$OUT_FILE" | awk '{print $1 "  ups"}' > "${ROOT_DIR}/ups.sha256"
echo "✓ Built single-file executable: ${OUT_FILE} ($(wc -l < "$OUT_FILE") lines)"
