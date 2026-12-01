# Changelog

## Unreleased

- Boot disk sets the `bluefin.ignition.platform=linode` opt-in; the UKI is checked against `SHA256SUMS` and `gh attestation verify` before use.
- `SERVER_CHECKOUT=` overlays the Metadata-source files from a server checkout (replaces `dev-initrd-overlay.sh`).
- e2e builds and uploads its own throwaway image, keeps its own tofu state, checks Ignition came from the Metadata service and that root is locked, and always cleans up; `make e2e-destroy` removes stragglers.
- `OVERLAY` takes a comma-separated list; every server template is merged with the base and the state disk in CI.
- Overlay merge tests (`scripts/test-merge.sh`); actions pinned by SHA; the boot-disk Dockerfile runs as a non-root user (fixes the trivy gate); a CI job builds the boot disk; a manual `e2e` workflow.

## 0.1.0

- Diskless BIOS boot disk, OpenTofu deployment, Butane base and `state-disk` overlay, live e2e on `us-ord` (release 26.11.2806).
