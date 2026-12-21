# AW1000 Ultra — extroot storage expansion

`setup_extroot_p50.sh` switches the OpenWrt overlay (`/overlay`) from the small
rootfs_data loop device to the internal ext4 data partition (`/dev/mmcblk0p50`,
about 13.2 GiB) on Arcadyan AW1000 Ultra / Telstra 5G Modem 2.

## Compatibility

- Arcadyan AW1000 Ultra (`telstra,meteor2`), OpenWrt 25.12 / kernel 6.12 BYTE
  firmware such as `byteultraV2`.
- The firmware must have extroot-aware `telstra-data` (it must exempt the active
  `/overlay` block device from read-only relocking). The script checks this and
  exits with an error before changing anything if missing.
- Target partition must already be `ext4`. The script does NOT format or
  repartition storage.

## What it does

- Checks the target UUID, type, root UUID and `telstra-data` support.
- Unlocks the target block device from read-only locking.
- Backs up `/etc/config/fstab` to `/etc/config/fstab.bak-extroot-p50-<time>`.
- Enables the target partition as `/overlay` in UCI `fstab` (disables other
  `/overlay` entries).
- Saves any existing extroot overlay on the partition as
  `.extroot-old-<time>-upper/work`.
- Copies the current active `/overlay/upper` into the new extroot so current
  runtime config and keys are preserved.
- Writes the root UUID to `/etc/.extroot-uuid` on the extroot partition.
- Runs a `block extroot` preinit test. If it fails, restores `fstab` and the
  previous extroot directories.
- Reboots on success, unless `NO_REBOOT=1` is set.

## Install and run

Run on the router as root over SSH:

```sh
wget -O /tmp/setup_extroot_p50.sh https://raw.githubusercontent.com/Ace1337z/aw1000-ultra-extroot/main/setup_extroot_p50.sh
sha256sum /tmp/setup_extroot_p50.sh
chmod +x /tmp/setup_extroot_p50.sh

# Configure and test only (no reboot yet):
NO_REBOOT=1 /tmp/setup_extroot_p50.sh

# If it prints "block extroot test: OK", reboot to activate:
reboot
```

Or install directly as `/sbin/setup_extroot_p50.sh`:

```sh
cp /tmp/setup_extroot_p50.sh /sbin/setup_extroot_p50.sh
chmod 755 /sbin/setup_extroot_p50.sh
```

After reboot verify:

```sh
mount | grep ' /overlay '
df -h /overlay
logread | grep -i extroot
```

Default device: `/dev/mmcblk0p50`. Pass another ext4 block device as the first
argument if needed:

```sh
/sbin/setup_extroot_p50.sh /dev/mmcblk0p50
```

## Notes

- To flash a fresh firmware image later, disables extroot first or let the new
  image's fstab stay disabled and re-run this script after flashing.
- Old extroot data is kept on the target partition under `.extroot-old-*` and
  can be removed after verifying the new overlay works.
- This replaces the vendor `setup_extroot_p50.sh`, which failed when the target
  block device was read-only and did not migrate the active overlay.
