# bluefin-server-on-akamai

Zero-touch [Bluefin Server](https://github.com/projectbluefin/server) on [Akamai Cloud (Linode)](https://www.linode.com/), provisioned with [OpenTofu](https://opentofu.org/) and configured with Ignition compiled from [Butane](https://coreos.github.io/butane/). Inspired by [flatcar-on-akamai](https://github.com/idvoretskyi/flatcar-on-akamai).

> **Status:** verified live on Akamai (`us-ord`, `g6-standard-2`): the node boots, pulls and verifies the OS image, applies Ignition from the Metadata service, SSH works, `/usr` is dm-verity erofs, and `/var` on the second disk survives a reboot. The Metadata source is not in a Bluefin Server release yet: [projectbluefin/server#734](https://github.com/projectbluefin/server/pull/734). Until it is, build the boot disk with `SERVER_CHECKOUT=` (see [docs/02-deploy.md](docs/02-deploy.md)).

## Why diskless

Linode instances boot **legacy BIOS** (probed: no `/sys/firmware/efi`, `direct-disk` boots the MBR). Bluefin's UEFI install, A/B update and boot counting paths cannot run, so the node runs the supported diskless BIOS flow:

```
 make bootdisk                       make apply (OpenTofu)
┌──────────────────────────┐   ┌─────────────────────────────────────┐
│ syslinux boot disk (113M)│   │ sda  boot disk (private image)      │
│  kernel + initrd from the│   │ sdb  state disk  -> /var (xfs)      │
│  netboot UKI, its own    │   │ metadata.user_data = Ignition       │
│  cmdline, pull URL ->    │   └──────────────┬──────────────────────┘
│  GitHub release DDI      │                  │ boot
└──────────────────────────┘   initrd pulls bluefin-server_<ver>.raw into RAM,
                               verifies SHA256SUMS.gpg, dm-verity pins /usr;
                               Ignition user data comes from the Metadata
                               service; ssh root@<ip>
```

The OS is re-pulled on every boot; persistent data lives on `sdb`. Changing versions means building and uploading a new boot disk.

## Quick start

```sh
cp .env.example .env && $EDITOR .env      # SSH_AUTHORIZED_KEY, REGION, BLUEFIN_VERSION ...
export LINODE_TOKEN=...                   # Linodes RW + Images RW
export SERVER_CHECKOUT=~/git/projectbluefin/server   # until #734 ships
make bootdisk                             # needs docker + gh
make image                                # prints IMAGE_ID=private/<id>; put it in .env
make ignition                             # OVERLAY=state-disk by default
cp tofu/terraform.tfvars.example tofu/terraform.tfvars   # set image_id
make init plan apply
make ssh
```

More: [overview](docs/01-overview.md), [deploy](docs/02-deploy.md), [troubleshooting](docs/03-troubleshooting.md), [changelog](CHANGELOG.md).

## Checks

- `make validate` (offline): tofu fmt/validate, shellcheck, the overlay-merge tests, and every Butane template (including the server's `home-server`/`homelab-*` ones, via `make overlays`) merged onto the base.
- CI also builds the real boot disk for the latest release (attestation-verified) and inspects its boot config; it costs nothing.
- `make e2e` is the live test: it builds and uploads a throwaway image, deploys, asserts over SSH (hostname, erofs `/usr` on dm-verity, Ignition from the Metadata service, root locked, `/var` on `sdb` and surviving a reboot), and always cleans up (`ARGS=--keep` to keep it; `make e2e-destroy` removes stragglers). A run costs a few cents. The `e2e` workflow runs it manually when a `LINODE_TOKEN` secret exists.

MIT licensed.
