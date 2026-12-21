#!/bin/sh
# Replace the vendor p50 extroot helper for AW1000 Ultra (byteultraV2).
# Safely switches /overlay onto the internal ext4 data partition (default p50),
# preserving the currently active overlay changes and backing up any old
# extroot overlay left on the partition.
#
# Usage: setup_extroot_p50.sh [BLOCK_DEVICE]
#   BLOCK_DEVICE defaults to /dev/mmcblk0p50 (must already be ext4).
# Environment:
#   NO_REBOOT=1   configure and test only; do not reboot.
set -eu

DEV="${1:-/dev/mmcblk0p50}"
MNT="/tmp/extroot-p50"
die() {
	echo "ERROR: $*" >&2
	exit 1
}
info() {
	echo "==> $*"
}
need_cmd() {
	command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

case "$DEV" in
	-h|--help)
		sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
		exit 0
		;;
	-*)
		die "unsupported option: $DEV (use --help)"
		;;
esac
[ $# -le 1 ] || die "usage: $0 [BLOCK_DEVICE]"

if [ "$(id -u)" != "0" ]; then
	die "run as root"
fi
for c in block uci mount umount blockdev tar find awk sed tr head cp mv rm mkdir rmdir sync date grep df; do
	need_cmd "$c"
done

[ -b "$DEV" ] || die "$DEV is not a block device"

INFO="$(block info "$DEV" 2>/dev/null || true)"
[ -n "$INFO" ] || die "cannot read block info for $DEV"
UUID="$(printf '%s\n' "$INFO" | sed -n 's/.*UUID="\([^"]*\)".*/\1/p' | head -n 1)"
TYPE="$(printf '%s\n' "$INFO" | sed -n 's/.*TYPE="\([^"]*\)".*/\1/p' | head -n 1)"
[ -n "$UUID" ] || die "cannot find UUID for $DEV"
[ "$TYPE" = "ext4" ] || die "$DEV is TYPE=${TYPE:-unknown}, expected ext4; not formatting automatically"

mounted_on() {
	mount | awk -v d="$DEV" -v m="$1" '$1==d && $3==m {f=1} END {exit !f}'
}
if mounted_on /overlay; then
	info "$DEV is already mounted as /overlay"
	df -h /overlay
	exit 0
fi

ROOT_DEV="$(tr ' ' '\n' < /proc/cmdline 2>/dev/null | sed -n 's/^root=//p' | head -n 1)"
[ -n "$ROOT_DEV" ] || die "cannot determine root device from /proc/cmdline"
[ "$ROOT_DEV" != "$DEV" ] || die "$DEV is the running root device"
ROOT_ID=""
if [ -b "$ROOT_DEV" ]; then
	ROOT_INFO="$(block info "$ROOT_DEV" 2>/dev/null || true)"
	ROOT_ID="$(printf '%s\n' "$ROOT_INFO" | sed -n 's/.*UUID="\([^"]*\)".*/\1/p' | head -n 1)"
fi
[ -n "$ROOT_ID" ] || ROOT_ID="$ROOT_DEV"
[ -n "$ROOT_ID" ] || die "cannot determine root UUID for extroot check"

# telstra-data locks every block device except the running root and the
# active extroot device. On byteultraV2 it already exempts /overlay's device.
if [ -f /usr/sbin/telstra-data ] && ! grep -q 'OVERLAY_BASE' /usr/sbin/telstra-data; then
	die "/usr/sbin/telstra-data does not exempt the extroot device; update firmware first"
fi

if [ "$(blockdev --getro "$DEV" 2>/dev/null || echo 0)" = "1" ]; then
	info "Setting $DEV read-write (was locked read-only)"
	blockdev --setrw "$DEV" || die "cannot set $DEV read-write"
fi

TS="$(date +%Y%m%d-%H%M%S 2>/dev/null || echo extroot)-$$"
BACKUP="/etc/config/fstab.bak-extroot-p50-$TS"
OLD_TAG=".extroot-old-$TS"
OLD_UPPER=""
OLD_WORK=""
OLD_UUID_BACKUP=""

[ -f /etc/config/fstab ] || die "/etc/config/fstab is missing"

echo "Device:  $DEV"
echo "UUID:    $UUID"
echo "TYPE:    $TYPE"
echo "Root ID: $ROOT_ID"

info "Backing up current fstab to $BACKUP"
cp /etc/config/fstab "$BACKUP" || die "cannot back up /etc/config/fstab"

info "Configuring /etc/config/fstab for extroot"
for s in $(uci show fstab 2>/dev/null | sed -n "s#^fstab\.\(@mount\[[0-9][0-9]*\]\)\.target='/overlay'.*#\1#p"); do
	uci set "fstab.$s.enabled=0"
done
FOUND=0
for s in $(uci show fstab 2>/dev/null | sed -n "s#^fstab\.\(@mount\[[0-9][0-9]*\]\)\.uuid='$UUID'.*#\1#p"); do
	uci set "fstab.$s.target=/overlay"
	uci set "fstab.$s.enabled=1"
	FOUND=1
done
for s in $(uci show fstab 2>/dev/null | sed -n "s#^fstab\.\(@mount\[[0-9][0-9]*\]\)\.device='$DEV'.*#\1#p"); do
	uci set "fstab.$s.target=/overlay"
	uci set "fstab.$s.enabled=1"
	FOUND=1
done
if [ "$FOUND" = "0" ]; then
	uci add fstab mount >/dev/null
	uci set "fstab.@mount[-1].target=/overlay"
	uci set "fstab.@mount[-1].uuid=$UUID"
	uci set "fstab.@mount[-1].enabled=1"
fi
uci commit fstab || die "cannot commit fstab"

info "Mounting $DEV at $MNT"
mkdir -p "$MNT"
if mount | awk -v m="$MNT" '$3==m {f=1} END {exit !f}'; then
	umount "$MNT" || die "cannot unmount existing $MNT"
fi
mount -t ext4 "$DEV" "$MNT" || die "cannot mount $DEV at $MNT"
mount | awk -v d="$DEV" -v m="$MNT" '$1==d && $3==m {f=1} END {exit !f}' \
	|| die "$DEV is not mounted at $MNT"

# Keep any old extroot upper/work (from an older install) reachable under a
# hidden directory on the partition instead of deleting it.
if [ -e "$MNT/upper" ]; then
	mv "$MNT/upper" "$MNT/$OLD_TAG-upper" || die "cannot move old $MNT/upper aside"
	OLD_UPPER="$MNT/$OLD_TAG-upper"
fi
if [ -e "$MNT/work" ]; then
	mv "$MNT/work" "$MNT/$OLD_TAG-work" || die "cannot move old $MNT/work aside"
	OLD_WORK="$MNT/$OLD_TAG-work"
fi
if [ -f "$MNT/etc/.extroot-uuid" ]; then
	OLD_UUID_BACKUP="$MNT/$OLD_TAG.uuid"
	cp "$MNT/etc/.extroot-uuid" "$OLD_UUID_BACKUP" || die "cannot back up old extroot UUID"
fi

info "Migrating active overlay from /overlay/upper to $DEV"
[ -d /overlay/upper ] || die "/overlay/upper is missing; cannot migrate active overlay"
TMP_TAR="$MNT/.overlay-upper-$TS.tar"
tar -cf "$TMP_TAR" -C /overlay/upper . || {
	rm -f "$TMP_TAR"
	die "cannot read /overlay/upper"
}
mkdir -p "$MNT/upper" "$MNT/work" "$MNT/etc"
tar -xpf "$TMP_TAR" -C "$MNT/upper" || {
	rm -f "$TMP_TAR"
	die "cannot extract active overlay into $DEV"
}
rm -f "$TMP_TAR"
mkdir -p "$MNT/upper/etc/config"
cp /etc/config/fstab "$MNT/upper/etc/config/fstab" || die "cannot copy updated fstab into extroot"
printf '%s' "$ROOT_ID" > "$MNT/etc/.extroot-uuid" || die "cannot write $MNT/etc/.extroot-uuid"
sync
df -h "$MNT"
umount "$MNT" || die "cannot unmount $MNT"
rmdir "$MNT" 2>/dev/null || true

info "Testing block extroot"
EXTROOT_TEST_PREFIX="/overlay"
[ -d "$EXTROOT_TEST_PREFIX/upper/etc/config" ] || EXTROOT_TEST_PREFIX=""
if PREINIT=1 EXTROOT_PREFIX="$EXTROOT_TEST_PREFIX" block extroot >/tmp/extroot-p50-test.log 2>&1; then
	echo "block extroot test: OK"
	mount | grep '/tmp/extroot' || true
	umount /tmp/extroot/overlay 2>/dev/null || true
	umount /tmp/extroot/mnt 2>/dev/null || true
	rmdir /tmp/extroot/overlay 2>/dev/null || true
	rmdir /tmp/extroot/mnt 2>/dev/null || true
	rmdir /tmp/extroot 2>/dev/null || true
else
	echo "--- block extroot output ---" >&2
	cat /tmp/extroot-p50-test.log >&2 || true
	echo "--- recent extroot logread ---" >&2
	logread 2>/dev/null | grep -i extroot | tail -20 >&2 || true
	echo "Rolling back /etc/config/fstab" >&2
	umount /tmp/extroot/overlay 2>/dev/null || true
	umount /tmp/extroot/mnt 2>/dev/null || true
	cp "$BACKUP" /etc/config/fstab 2>/dev/null || true
	if mount -t ext4 "$DEV" "$MNT" 2>/dev/null; then
		rm -rf "$MNT/upper" "$MNT/work" 2>/dev/null || true
		[ -z "$OLD_UPPER" ] || mv "$OLD_UPPER" "$MNT/upper"
		[ -z "$OLD_WORK" ] || mv "$OLD_WORK" "$MNT/work"
		if [ -n "$OLD_UUID_BACKUP" ]; then
			cp "$OLD_UUID_BACKUP" "$MNT/etc/.extroot-uuid" 2>/dev/null || true
		else
			rm -f "$MNT/etc/.extroot-uuid" 2>/dev/null || true
		fi
		sync
		umount "$MNT" 2>/dev/null || true
	fi
	die "block extroot test failed; fstab restored, extroot partition rolled back"
fi

echo
echo "Configuration complete on $DEV."
if [ -n "$OLD_UPPER$OLD_WORK" ]; then
	echo "Old extroot overlay kept as $OLD_TAG-upper/work on $DEV (remove after verifying)."
fi
echo "After reboot, verify with:"
echo "  mount | grep ' /overlay '"
echo "  df -h /overlay"
echo "  logread | grep -i extroot"
echo
if [ "${NO_REBOOT:-0}" = "1" ]; then
	echo "NO_REBOOT=1 set, not rebooting."
else
	sync
	reboot
fi
