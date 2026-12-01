#!/usr/bin/env bash
#
# e2e-linode.sh — live end-to-end test: deploy with OpenTofu, assert over SSH,
# always clean up. Costs a few cents (a g6-standard-2 for ~15 minutes).
#
# With no IMAGE_ID it builds the boot disk and uploads a throwaway image
# (labelled bluefin-e2e-<ts>), and deletes it afterwards. State lives in
# build/e2e-<ts>.tfstate, never in tofu/ (your real deployment's state).
#
# Usage: scripts/e2e-linode.sh [--keep]
# Env:   IMAGE_ID (reuse an image)  SSH_KEY (private key for SSH_AUTHORIZED_KEY)
#        SERVER_CHECKOUT, BLUEFIN_VERSION (see build-bootdisk.sh)  E2E_REGION
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"
load_env
require tofu ssh jq linode-cli
ensure_linode_token
need_var SSH_AUTHORIZED_KEY
KEEP=0; [ "${1:-}" = "--keep" ] && KEEP=1

export OVERLAY="${OVERLAY:-state-disk}"
: "${NODE_HOSTNAME:=bluefin-e2e}"; export NODE_HOSTNAME
region="${E2E_REGION:-${REGION:-us-ord}}"; export REGION="$region"
suffix="$(date +%s)"
label="bluefin-e2e-${suffix}"
state="${BUILD_DIR}/e2e-${suffix}.tfstate"
TF=(tofu -chdir="${REPO_ROOT}/tofu")
created_image=""

VARS=()
teardown() {
  local rc=$?
  trap - EXIT
  if [ "$KEEP" -eq 1 ]; then
    warn "--keep: leaving ${label} running (state: ${state}; clean up with 'make e2e-destroy')"
    exit "$rc"
  fi
  log "cleaning up ${label}"
  if [ -f "$state" ]; then
    "${TF[@]}" destroy -auto-approve -input=false -state="$state" "${VARS[@]}" >/dev/null 2>&1 \
      || warn "tofu destroy failed; falling back to linode-cli"
  fi
  "${SCRIPT_DIR}/e2e-cleanup.sh" "$label" || warn "cleanup incomplete; run 'make e2e-destroy'"
  [ -z "$created_image" ] || linode-cli images delete "$created_image" >/dev/null 2>&1 || true
  exit "$rc"
}
trap teardown EXIT

if [ -z "${IMAGE_ID:-}" ]; then
  "${SCRIPT_DIR}/build-bootdisk.sh"
  IMAGE_ID="$(LABEL="$label" "${SCRIPT_DIR}/upload-image.sh" | sed -n 's/^IMAGE_ID=//p')"
  [ -n "$IMAGE_ID" ] || die "image upload produced no id"
  created_image="$IMAGE_ID"
fi
"${SCRIPT_DIR}/render-ignition.sh"

VARS=(-var "image_id=${IMAGE_ID}" -var "region=${region}" -var "label=${label}"
      -var "instance_type=${INSTANCE_TYPE:-g6-standard-2}" -var "ignition_path=${BUILD_DIR}/ignition.json")
"${TF[@]}" init -input=false >/dev/null
"${TF[@]}" apply -auto-approve -input=false -state="$state" "${VARS[@]}" >/dev/null
IP="$("${TF[@]}" output -state="$state" -raw ip_address)"

ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5 -o BatchMode=yes)
[ -z "${SSH_KEY:-}" ] || ssh_opts+=(-i "$SSH_KEY")
# shellcheck disable=SC2029 # the remote command is meant to expand here
node() { ssh "${ssh_opts[@]}" "root@${IP}" "$@"; }
wait_ssh() {
  local _
  for _ in $(seq 1 90); do node true 2>/dev/null && return 0; sleep 10; done
  return 1
}

log "waiting for SSH on ${IP} (the OS image is pulled into RAM first)"
wait_ssh || die "SSH never came up; watch it with Lish (docs/03-troubleshooting.md)"

[ "$(node hostname)" = "$NODE_HOSTNAME" ] || die "hostname mismatch"
node 'grep -qi bluefin /etc/os-release' || die "not a Bluefin Server node"
node 'findmnt -no FSTYPE /usr | grep -qx erofs' || die "/usr is not erofs"
node 'findmnt -no SOURCE /usr | grep -q ^/dev/mapper/' || die "/usr is not dm-verity backed"
node 'journalctl -b -o cat -u bluefin-ignition-credentials | grep -q "Linode Metadata service"' \
  || die "Ignition did not come from the Linode Metadata service"
node 'passwd -S root | grep -q "^root L"' || die "root has a usable password"
node 'findmnt -no SOURCE /var | grep -q ^/dev/sdb' || die "/var is not on the state disk (OVERLAY=state-disk?)"

node 'echo persist > /var/e2e-marker && sync'
node reboot || true
sleep 40
wait_ssh || die "SSH did not come back after a reboot"
[ "$(node cat /var/e2e-marker)" = persist ] || die "/var did not survive a reboot"
log "e2e passed"
