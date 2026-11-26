#!/bin/sh
# Flash or restore a UBI image onto /dev/mtd10 (USRDATA) using the speaker's native ubiformat.
# Usage: reflash_mtd10.sh [IMAGE_PATH] [EXPECTED_SHA256]

LOG="/tmp/reflash_mtd10.log"
IMG="${1:-/tmp/userdata_persistent.ubi}"
EXPECTED_SHA="${2:-}"

exec > "$LOG" 2>&1
echo "=== Native ubiformat /dev/mtd10 start: $(date) ==="
echo "Target image: $IMG"

if [ ! -f "$IMG" ]; then
    echo "ERROR: Image not found: $IMG"
    exit 1
fi

ACTUAL_SHA=$(sha256sum "$IMG" | awk '{print $1}')
echo "Image SHA256: $ACTUAL_SHA"
if [ -n "$EXPECTED_SHA" ] && [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
    echo "ERROR: SHA256 mismatch! Expected $EXPECTED_SHA"
    exit 1
fi

echo "[1/6] Stopping services using /data or /var..."
systemctl stop dingdong.service upgrade_app.service tcpdump.service stp_dump.service busybox-syslog.service android-tools-adbd.service dropbear.service 2>&1 || true
sleep 1
killall syslogd adbd dropbear dingdong daemon.bin 2>/dev/null || true
sleep 1

echo "[2/6] Unmounting /var and /data..."
umount /var/volatile 2>&1 || true
umount /data/var/volatile 2>&1 || true
if ! umount /var 2>&1; then
    echo "ERROR: umount /var failed! Checking holders..."
    for p in /proc/[0-9]*; do
        pid=${p#/proc/}
        comm=$(cat "$p/comm" 2>/dev/null)
        for fd in "$p"/fd/*; do
            t=$(readlink "$fd" 2>/dev/null)
            case "$t" in /data*|/var*) echo "HOLD pid=$pid ($comm) fd=$t" ;; esac
        done
    done
    systemctl start android-tools-adbd.service busybox-syslog.service 2>&1 || true
    exit 1
fi
if ! umount /data 2>&1; then
    echo "ERROR: umount /data failed!"
    mount --bind /data/var /var 2>&1 || true
    systemctl start android-tools-adbd.service busybox-syslog.service 2>&1 || true
    exit 1
fi

echo "[3/6] Detaching ubi1 (mtd10)..."
if ! ubidetach /dev/ubi_ctrl -m 10 2>&1; then
    echo "ERROR: ubidetach mtd10 failed!"
    mount -t ubifs ubi1_0 /data 2>&1 || true
    mount --bind /data/var /var 2>&1 || true
    systemctl start android-tools-adbd.service busybox-syslog.service 2>&1 || true
    exit 1
fi

echo "[4/6] Running native kernel /usr/sbin/ubiformat /dev/mtd10..."
if ! /usr/sbin/ubiformat /dev/mtd10 -f "$IMG" -y 2>&1; then
    echo "ERROR: ubiformat failed!"
    exit 1
fi

echo "[5/6] Re-attaching ubi1 and mounting /data (rw) and /var..."
ubiattach /dev/ubi_ctrl -m 10 2>&1
mount -t ubifs ubi1_0 /data 2>&1
mount --bind /data/var /var 2>&1
mount -t tmpfs tmpfs /var/volatile 2>&1
sync

echo "[6/6] Post-flash status:"
grep -E 'ubi|data|var' /proc/mounts
ubinfo -d 1 -a
echo "=== REFLASH_SUCCESS ==="
cp "$LOG" /data/var/log/reflash_mtd10.log 2>/dev/null || true
sync

# Bring ADB & syslog back online cleanly
systemctl start busybox-syslog.service 2>&1 || true
systemctl start android-tools-adbd.service 2>&1 || true
exit 0
