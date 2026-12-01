# Deploy

Prerequisites: `tofu`, `linode-cli`, `docker`, `gh` (logged in), `jq`, `envsubst`; a token with Linodes RW and Images RW.

1. **Configure** `.env` (copy `.env.example`): `SSH_AUTHORIZED_KEY`, `REGION` (a Metadata region such as `us-ord`), `INSTANCE_TYPE` (`g6-standard-2` or larger).
2. **Boot disk**: `make bootdisk` builds `build/bluefin-server-akamai-boot_<ver>.img.gz` (about 70 MB). It first checks the release's netboot UKI against `SHA256SUMS` and `gh attestation verify`, because on BIOS this disk is the trust root.
   - Until [projectbluefin/server#734](https://github.com/projectbluefin/server/pull/734) is in a release, set `SERVER_CHECKOUT=<path to a projectbluefin/server checkout of that branch>`: its Metadata-source script and unit are overlaid on the initrd. Without it the node boots but never fetches its Ignition.
   - `BLUEFIN_VERSION` pins a release; `DDI_BASE_URL` serves the OS image from somewhere else (it is still signature-checked on the node).
3. **Upload**: `make image` uploads it as a private cloud-init-flagged image, waits until it is available and prints `IMAGE_ID=private/<id>`.
4. **Ignition**: `make ignition` compiles `butane/bluefin.bu` plus `OVERLAY`, a comma-separated list (default `state-disk`). `make overlays` fetches the server's `home-server`/`homelab-*` templates into `butane/overlays/server/`; combine them, e.g. `OVERLAY=state-disk,server/home-server`.
5. **Apply**: copy `tofu/terraform.tfvars.example`, set `image_id`, then `make init plan apply`. The boot disk is `sda` (1 GB); `sdb` takes the rest of the plan's disk (`state_disk_mb`, 0 disables it).
6. **Connect**: `make ssh` (root, key only). First boot takes a few minutes while the image is pulled.

Update: build and upload a new boot disk, change `image_id`, apply. Tear down: `make destroy`, then `linode-cli images delete <id>`.

## Why the opt-in

The boot disk's kernel command line carries `systemd.set_credential=bluefin.ignition.platform:linode`. `bluefin-ignition-credentials` contacts the Metadata address only with that credential (and a `Linode` DMI vendor), so no other Bluefin node ever does. `PLATFORM_CRED=` (empty) builds a disk without it, which boots with no Ignition at all.
