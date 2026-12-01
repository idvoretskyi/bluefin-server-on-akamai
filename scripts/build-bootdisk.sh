#!/usr/bin/env bash
#
# build-bootdisk.sh — build the BIOS boot disk for a Bluefin Server release.
#
# Akamai/Linode boots legacy BIOS, so the signed-UKI/systemd-boot install path
# is unavailable. The supported shape is diskless: this disk carries the
# release's netboot kernel and initrd (taken from the netboot UKI) and the
# UKI's own kernel command line with rd.systemd.pull pointing at the release
# DDI, plus the bluefin.ignition.platform=linode opt-in. The initrd pulls the
# DDI into RAM and verifies SHA256SUMS.gpg against the keyring it ships;
# dm-verity pins /usr to the usrhash on the command line.
#
# The UKI is authenticated here, because on BIOS this disk is the trust root:
# its SHA256 must match SHA256SUMS, and `gh attestation verify` must accept it
# for projectbluefin/server (VERIFY_ATTESTATION=0 skips the latter).
#
# Env:
#   BLUEFIN_VERSION     release (default: latest)
#   DDI_BASE_URL        where the node pulls the DDI from (default: the release)
#   SERVER_CHECKOUT     a projectbluefin/server checkout whose Metadata-source
#                       files are overlaid on the initrd, until a release has
#                       them (see docs/02-deploy.md)
#   EXTRA_INITRD        any extra cpio to append to the initrd
#   IGNITION_FILE       embed this Ignition JSON as the ignition.config
#                       credential instead of using the Metadata service
#   PLATFORM_CRED       default "linode"; set empty to omit the opt-in
#   VERIFY_ATTESTATION  default 1
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"
load_env
require gh docker sha256sum gzip cpio

: "${BLUEFIN_VERSION:=latest}"
: "${VERIFY_ATTESTATION:=1}"
repo=projectbluefin/server
if [ "$BLUEFIN_VERSION" = latest ]; then
  BLUEFIN_VERSION="$(gh release view --repo "$repo" --json tagName -q .tagName)"
fi
tag="v${BLUEFIN_VERSION#v}"; ver="${tag#v}"
: "${DDI_BASE_URL:=https://github.com/${repo}/releases/download/${tag}}"

dl="${BUILD_DIR}/release-${ver}"
mkdir -p "$dl"
uki="bluefin-server-netboot_${ver}.efi"
log "downloading ${uki} and SHA256SUMS from ${repo} ${tag}"
gh release download "$tag" --repo "$repo" --pattern "$uki" --pattern SHA256SUMS --dir "$dl" --clobber
( cd "$dl" && grep -F " *${uki}" SHA256SUMS | sha256sum -c - >/dev/null ) || die "UKI checksum mismatch"
if [ "$VERIFY_ATTESTATION" = 1 ]; then
  gh attestation verify "${dl}/${uki}" --repo "$repo" >/dev/null 2>&1 \
    || die "no valid GitHub attestation for ${uki} from ${repo} (VERIFY_ATTESTATION=0 skips this)"
  log "attestation verified"
else
  warn "VERIFY_ATTESTATION=0: the UKI's authenticity is not checked"
fi

# Overlay cpio: the repo's own initrd-overlay (+ the server checkout's files).
overlay="${BUILD_DIR}/initrd-overlay"
rm -rf "$overlay"; mkdir -p "$overlay"
cp -a "${REPO_ROOT}/bootdisk/initrd-overlay/." "$overlay/"
if [ -n "${SERVER_CHECKOUT:-}" ]; then
  s="${SERVER_CHECKOUT}/files/initrd-ignition/usr"
  for f in libexec/bluefin-ignition-credentials lib/systemd/system/bluefin-ignition-credentials.service; do
    [ -f "${s}/${f}" ] || die "not found: ${s}/${f}"
    install -D -m "$([ -x "${s}/${f}" ] && echo 0755 || echo 0644)" "${s}/${f}" "${overlay}/usr/${f}"
  done
  log "overlaying the Metadata-source files from ${SERVER_CHECKOUT}"
fi

img="bluefin-akamai-bootdisk:2"
docker build -q -t "$img" "${REPO_ROOT}/bootdisk" >/dev/null

out="bluefin-server-akamai-boot_${ver}.img"
envs=(-e "UKI=/work/release-${ver}/${uki}" -e "DDI_URL=${DDI_BASE_URL}/bluefin-server_${ver}.raw" -e "OUT=/work/${out}")
[ -z "${PLATFORM_CRED+x}" ] || envs+=(-e "PLATFORM_CRED=${PLATFORM_CRED}")
mounts=(-v "${BUILD_DIR}:/work" -v "${overlay}:/initrd-overlay:ro" -v "${REPO_ROOT}/bootdisk/build-inner.sh:/build-inner.sh:ro")
if [ -n "${EXTRA_INITRD:-}" ]; then
  mounts+=(-v "$(readlink -f "$EXTRA_INITRD"):/extra.img:ro"); envs+=(-e EXTRA_INITRD=/extra.img)
fi
if [ -n "${IGNITION_FILE:-}" ]; then
  envs+=(-e "IGNITION_B64=$(base64 -w0 < "$IGNITION_FILE")")
fi
docker run --rm "${envs[@]}" "${mounts[@]}" -u "$(id -u):$(id -g)" "$img" /build-inner.sh
gzip -f -k "${BUILD_DIR}/${out}"
log "boot disk: ${BUILD_DIR}/${out}.gz ($(du -h "${BUILD_DIR}/${out}.gz" | cut -f1))"
