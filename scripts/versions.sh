# Versions used by the scripts (sourced, not executed).
BUN_VERSION=1.5.0
BUN_HOST=bun-linux-x64-baseline
# "baseline": also works on processors without AVX2, common in firewalls.
BUN_TARGET=bun-freebsd-x64-baseline
BUN_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/os-pdrive-backup/bun-$BUN_VERSION"
# Taken from the release's SHASUMS256.txt and compared with those from the GitHub API.
BUN_SHA256="95e57eecbe15d4570b0353bad0e9eee33656c8a4e533aee867781adbe2da701d  $BUN_HOST.zip
79aae822e0083712e1f8cf428d8691744df3c80df9a7458a6d9cfc4ce2f31325  $BUN_TARGET.zip"
# Commit of the bundled Proton SDK: change it here to adopt another one.
SDK_COMMIT=27a92f8c74246409ddd271dfb382e6ea441d8603
# Fingerprint of the key that signs the pkg repository, stored on each firewall: changing it cuts them off.
REPO_FINGERPRINT="${REPO_FINGERPRINT:-da291a172a1d2445c746c351859bfed6b34d74df27e3f7d34bedee61423f7343}"
