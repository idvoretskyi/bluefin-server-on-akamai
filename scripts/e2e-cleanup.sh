#!/usr/bin/env bash
#
# e2e-cleanup.sh — delete leftover e2e resources: Linodes and private images
# whose label starts with the given prefix (default bluefin-e2e-).
# Usage: scripts/e2e-cleanup.sh [label-prefix]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"
require linode-cli
prefix="${1:-bluefin-e2e-}"
[[ "$prefix" == bluefin-e2e-* ]] || die "refusing to delete anything outside the bluefin-e2e- prefix"

while read -r id label; do
  [[ "$label" == "$prefix"* ]] || continue
  log "deleting Linode ${id} (${label})"
  linode-cli linodes delete "$id" >/dev/null 2>&1 || warn "could not delete Linode ${id}"
done < <(linode-cli linodes list --text --no-headers --format id,label 2>/dev/null)

while read -r id label; do
  [[ "$label" == "$prefix"* ]] || continue
  log "deleting image ${id} (${label})"
  linode-cli images delete "$id" >/dev/null 2>&1 || warn "could not delete image ${id}"
done < <(linode-cli images list --is_public false --text --no-headers --format id,label 2>/dev/null)
