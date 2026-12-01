#!/usr/bin/env bash
# Offline tests for scripts/lib/merge-ignition.jq (the overlay merge).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"
require jq
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT

cat > "$t/base.json" <<'JSON'
{"ignition":{"version":"3.5.0"},
 "systemd":{"units":[{"name":"sshd.service","enabled":true},{"name":"x.service","dropins":[{"name":"a.conf","contents":"A"}]}]},
 "passwd":{"users":[{"name":"root","sshAuthorizedKeys":["k1"]}]},
 "storage":{"files":[{"path":"/etc/hostname","contents":{"source":"d1"}},{"path":"/etc/keep","mode":420}]}}
JSON
cat > "$t/overlay.json" <<'JSON'
{"ignition":{"version":"3.6.0"},
 "systemd":{"units":[{"name":"x.service","dropins":[{"name":"b.conf","contents":"B"},{"name":"a.conf","contents":"A2"}]}]},
 "passwd":{"users":[{"name":"root","sshAuthorizedKeys":["k2","k1"]}]},
 "storage":{"disks":[{"device":"/dev/sdb"}],"filesystems":[{"device":"/dev/disk/by-label/v","format":"xfs"}],
            "files":[{"path":"/etc/hostname","contents":{"source":"d2"}}]}}
JSON
out="$(jq -n --slurpfile base "$t/base.json" --slurpfile overlay "$t/overlay.json" -f "${SCRIPT_DIR}/lib/merge-ignition.jq")"

check() { printf '%s' "$out" | jq -e "$1" >/dev/null || die "merge test failed: $2"; }
check '.ignition.version == "3.6.0"'                                   "higher spec version wins"
check '[.systemd.units[].name] == ["sshd.service","x.service"]'        "units keyed by name, order kept"
check '(.systemd.units[]|select(.name=="x.service").dropins|map(.name)|sort) == ["a.conf","b.conf"]' "dropins unioned"
check '(.systemd.units[]|select(.name=="x.service").dropins[]|select(.name=="a.conf").contents) == "A2"' "overlay dropin wins"
check '.passwd.users[0].sshAuthorizedKeys == ["k1","k2"]'              "ssh keys unioned and unique"
check '(.storage.files|map(.path)) == ["/etc/hostname","/etc/keep"]'   "files keyed by path"
check '(.storage.files[]|select(.path=="/etc/hostname").contents.source) == "d2"' "overlay file wins"
check '.storage.disks[0].device == "/dev/sdb" and .storage.filesystems[0].format == "xfs"' "disks and filesystems kept"
log "merge tests passed"
