# Including the script in a BYTE firmware build

Put `setup_extroot_p50.sh` into the firmware rootfs at `/sbin/setup_extroot_p50.sh`
with mode `0755`. For the `byteultraV2` sanitizer flow, the script is injected
from `exact/setup_extroot_p50.sh` by `exact/sanitize_v2.py`, and
`exact/verify-v2.py` allows the changed file.

For `byteultra`/older profiles ensure `/usr/sbin/telstra-data` has the extroot
exemption (`OVERLAY_BASE` detection in `/proc/mounts` and skip for that block
device), otherwise the script will refuse to run.
