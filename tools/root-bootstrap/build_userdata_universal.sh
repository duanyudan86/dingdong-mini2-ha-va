#!/usr/bin/env bash
set -euo pipefail

# Build a 100% clean, zero-privacy minimal universal USRDATA UBI image (v2.0) for
# DingDong mini2 running the aligned 2018 Factory Baseline (Slot A, ubi.mtd=8).
# Resident services after boot are stripped down to 3 units only:
#   android-tools-adbd, dropbear, launcher_6627 (+ PID 1 systemd)
# Key features:
#   - Writes /data/etc/baseline-version (2018-v2.0.0-minimal)
#   - 96 MiB ZRAM compressed swap (/dev/zram0, lzo, 4 streams) + audio VM tuning
#   - noatime,compr=zlib on /data, /data/opt (mtd9), and /data/models (mtd3)
#   - Stops stock cloud/audio bloat AND non-essential system daemons (6627_btservice,
#     ntpd, busybox-klogd, busybox-syslog, serial-getty/getty, systemd-logind,
#     dbus, systemd-udevd after cold-plug, systemd-journald, systemd-coredump.socket)
#   - Preserves escape hatches (/data/etc/keep_btservice, keep_tty, keep_debug_daemons)
#   - Preserves /data/dingdong/etc/log.txt, /data/nvram, /data/BT_Addr on device
#   - Auto-mounts Slot B storage volumes (/data/opt & /data/models) on boot
#   - Excludes /data/nvram, /data/BT_Addr, host keys, and Wi-Fi credentials from image
#
# Required environment variables:
#   ADBD_BIN      Path to stock ARM64 adbd binary (for /data/usr/bin/adbd)
#   DROPBEAR_BIN  Path to static ARM64 dropbearmulti binary
#
# Optional environment variables:
#   OUT_DIR       Output directory (default: ./firmware/2018_baseline)
#   WORK_DIR      Staging directory (default: /tmp/dingdong_universal_work)

ADBD_BIN="${ADBD_BIN:-}"
DROPBEAR_BIN="${DROPBEAR_BIN:-}"
OUT_DIR="${OUT_DIR:-$(pwd)/firmware/2018_baseline}"
WORK_DIR="${WORK_DIR:-/tmp/dingdong_universal_work}"

if [ -z "$ADBD_BIN" ] || [ ! -f "$ADBD_BIN" ]; then
    echo "ERROR: ADBD_BIN is required and must point to stock ARM64 adbd" >&2
    exit 1
fi
if [ -z "$DROPBEAR_BIN" ] || [ ! -f "$DROPBEAR_BIN" ]; then
    echo "ERROR: DROPBEAR_BIN is required and must point to static ARM64 dropbearmulti" >&2
    exit 1
fi

command -v mkfs.ubifs >/dev/null 2>&1 || { echo "ERROR: mkfs.ubifs not found (install mtd-utils)" >&2; exit 1; }
command -v ubinize >/dev/null 2>&1 || { echo "ERROR: ubinize not found (install mtd-utils)" >&2; exit 1; }

STAGE="$WORK_DIR/usrdata_universal_tree"
OUT_UBIFS="$WORK_DIR/userdata_universal.ubifs"
UBINIZE_CFG="$WORK_DIR/ubinize_universal.cfg"
OUT_UBI="$OUT_DIR/userdata_universal.ubi"

mkdir -p "$WORK_DIR" "$OUT_DIR"
rm -rf "$STAGE"

echo "[1/5] Creating clean directory skeleton (no /data/nvram, no /data/BT_Addr)..."
mkdir -p \
    "$STAGE/dingdong/etc" \
    "$STAGE/usr/bin" \
    "$STAGE/usr/sbin" \
    "$STAGE/misc/adb" \
    "$STAGE/etc/dropbear" \
    "$STAGE/etc/boot.d" \
    "$STAGE/root/.ssh" \
    "$STAGE/var" \
    "$STAGE/tmp" \
    "$STAGE/config" \
    "$STAGE/opt" \
    "$STAGE/models"

chmod 755 "$STAGE" \
    "$STAGE/dingdong" "$STAGE/dingdong/etc" \
    "$STAGE/usr" "$STAGE/usr/bin" "$STAGE/usr/sbin" \
    "$STAGE/misc" "$STAGE/misc/adb" \
    "$STAGE/etc" "$STAGE/etc/dropbear" "$STAGE/etc/boot.d" \
    "$STAGE/var" "$STAGE/tmp" "$STAGE/config" \
    "$STAGE/opt" "$STAGE/models"
chmod 700 "$STAGE/root" "$STAGE/root/.ssh"

echo "[2/5] Installing ADB trigger, adbd, and Dropbear SSH..."
printf "1\n" > "$STAGE/dingdong/etc/log.txt"
chmod 644 "$STAGE/dingdong/etc/log.txt"

cp "$ADBD_BIN" "$STAGE/usr/bin/adbd"
chmod 755 "$STAGE/usr/bin/adbd"

cp "$DROPBEAR_BIN" "$STAGE/usr/sbin/dropbearmulti"
chmod 755 "$STAGE/usr/sbin/dropbearmulti"
ln -sf dropbearmulti "$STAGE/usr/sbin/dropbear"
ln -sf dropbearmulti "$STAGE/usr/sbin/dropbearkey"
ln -sf dropbearmulti "$STAGE/usr/sbin/scp"

echo "[3/5] Installing default /data/etc/shadow, /data/etc/baseline-version, and /data/root/.profile..."
printf "2018-v2.0.0-minimal\n" > "$STAGE/etc/baseline-version"
chmod 644 "$STAGE/etc/baseline-version"

# Default SHA-512 crypt hash for password "dingdong"
cat > "$STAGE/etc/shadow" << 'EOF'
root:$6$ddmini2u$MukEMbvXRntF8eJhr7nMH.4Kk4Kx90uknAu8beSx.BuaxPvZnUlfJ8Ow2K29n70aftNNMvHwrvjnYMCVYmu9J0:18000:0:99999:7:::
daemon:*:17738:0:99999:7:::
bin:*:17738:0:99999:7:::
sys:*:17738:0:99999:7:::
sync:*:17738:0:99999:7:::
games:*:17738:0:99999:7:::
man:*:17738:0:99999:7:::
lp:*:17738:0:99999:7:::
mail:*:17738:0:99999:7:::
news:*:17738:0:99999:7:::
uucp:*:17738:0:99999:7:::
proxy:*:17738:0:99999:7:::
www-data:*:17738:0:99999:7:::
backup:*:17738:0:99999:7:::
list:*:17738:0:99999:7:::
irc:*:17738:0:99999:7:::
gnats:*:17738:0:99999:7:::
nobody:*:17738:0:99999:7:::
messagebus:!:17738:0:99999:7:::
ntp:!:17738:0:99999:7:::
EOF
chmod 400 "$STAGE/etc/shadow"

cat > "$STAGE/root/.profile" << 'EOF'
export PATH="/data/usr/sbin:/data/usr/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export PS1='root@\h:\w# '
EOF
chmod 644 "$STAGE/root/.profile"

cat > "$STAGE/etc/boot.d/README.txt" << 'EOF'
Drop executable *.sh scripts here to run automatically at boot
after ADB, Dropbear SSH, ZRAM, expanded storage (/data/opt, /data/models),
USB RNDIS, and Wi-Fi initialization.
EOF
chmod 644 "$STAGE/etc/boot.d/README.txt"

echo "[4/5] Installing android-gadget-setup, custom-boot.sh, dd-wifi, and dd-init-storage..."
cat > "$STAGE/usr/bin/android-gadget-setup" << 'EOF'
#!/bin/sh

manufacturer="DingDong"
model="mini2"
serial="DDMINI2-000000"
if [ -r /sys/class/net/wlan0/address ]; then
    mac_tail=$(tr -d ':\n' < /sys/class/net/wlan0/address | tail -c 6 | tr 'a-f' 'A-F')
    [ -n "$mac_tail" ] && serial="DDMINI2-$mac_tail"
fi

echo -n "$serial" > /sys/class/android_usb/android0/iSerial
echo "$manufacturer" > /sys/class/android_usb/android0/iManufacturer
echo "$model" > /sys/class/android_usb/android0/iProduct

mkdir -p /dev/usb-ffs/adb
chmod 770 /dev/usb-ffs -R
grep -q ' /dev/usb-ffs/adb ' /proc/mounts || mount -o uid=2000,gid=2000 -t functionfs adb /dev/usb-ffs/adb
echo "adb" > /sys/class/android_usb/android0/f_ffs/aliases

echo "0" > /sys/class/android_usb/android0/enable
echo "0e8d" > /sys/class/android_usb/android0/idVendor
echo "2005" > /sys/class/android_usb/android0/idProduct
echo "rndis,adb" > /sys/class/android_usb/android0/functions
echo "1" > /sys/class/android_usb/android0/enable

mkdir -p /run/systemd/system

cat > /run/systemd/system/dropbear.service << 'UNIT'
[Unit]
Description=Dropbear SSH Server
After=network.target

[Service]
Type=simple
Environment=PATH=/data/usr/sbin:/data/usr/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/data/usr/sbin/dropbear -F -E -r /data/etc/dropbear/dropbear_ed25519_host_key -B -p 22
StandardOutput=null
StandardError=null
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT

cat > /run/systemd/system/custom-boot.service << 'UNIT'
[Unit]
Description=DingDong Custom Boot (Minimal Baseline, Expanded Storage & SSH)
After=android-tools-adbd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/data/usr/bin/custom-boot.sh
StandardOutput=null
StandardError=null

[Install]
WantedBy=multi-user.target
UNIT

touch /run/dingdong-custom-boot.triggered

(
    sleep 0.2
    systemctl daemon-reload
    systemctl start --no-block custom-boot.service
) >/tmp/boot-trigger.log 2>&1 </dev/null &

sleep 1
exit 0
EOF
chmod 755 "$STAGE/usr/bin/android-gadget-setup"

cat > "$STAGE/usr/bin/dd-init-storage" << 'EOF'
#!/bin/sh
set -eu

# Reclaim inactive Slot B partitions as persistent compressed UBIFS storage
# aligned with Unit 1 convention:
#   mtd9 (ROOTFS2,  45.00 MiB) -> ubi2:opt    -> /data/opt
#   mtd3 (BOOTIMG2,  5.75 MiB) -> ubi3:models -> /data/models

if ! grep -q 'ubi\.mtd=8' /proc/cmdline; then
    echo "ERROR: Refusing to format Slot B! /proc/cmdline does not specify ubi.mtd=8." >&2
    exit 1
fi

ubi0_mtd=$(cat /sys/class/ubi/ubi0/mtd_num 2>/dev/null || true)
if [ "$ubi0_mtd" != "8" ]; then
    echo "ERROR: Refusing to format Slot B! ubi0 is attached to mtd${ubi0_mtd:-?}, expected mtd8." >&2
    exit 1
fi

init_or_mount_vol() {
    mtd_num="$1"
    ubi_dev_num="$2"
    vol_name="$3"
    mount_point="$4"
    extra_attach="$5"

    mkdir -p "$mount_point"
    if grep -q " $mount_point " /proc/mounts; then
        mount -o remount,noatime,compr=zlib "$mount_point"
        echo "Already mounted (remounted noatime,compr=zlib): $mount_point"
        return 0
    fi

    if [ ! -e "/dev/ubi${ubi_dev_num}" ]; then
        # shellcheck disable=SC2086
        ubiattach /dev/ubi_ctrl -m "$mtd_num" -d "$ubi_dev_num" $extra_attach >/dev/null 2>&1 || true
    fi

    if [ -e "/dev/ubi${ubi_dev_num}_0" ] && \
       mount -t ubifs -o noatime,compr=zlib "ubi${ubi_dev_num}:${vol_name}" "$mount_point" >/dev/null 2>&1; then
        echo "Preserved & mounted existing volume ubi${ubi_dev_num}:${vol_name} -> $mount_point"
        return 0
    fi

    echo "Formatting /dev/mtd${mtd_num} -> ubi${ubi_dev_num}:${vol_name} ($mount_point)..."
    ubidetach /dev/ubi_ctrl -m "$mtd_num" >/dev/null 2>&1 || true
    /usr/sbin/ubiformat "/dev/mtd${mtd_num}" -y
    # shellcheck disable=SC2086
    ubiattach /dev/ubi_ctrl -m "$mtd_num" -d "$ubi_dev_num" $extra_attach
    /usr/sbin/ubimkvol "/dev/ubi${ubi_dev_num}" -N "$vol_name" -m
    mount -t ubifs -o noatime,compr=zlib "ubi${ubi_dev_num}:${vol_name}" "$mount_point"
}

init_or_mount_vol 9 2 opt /data/opt ""
init_or_mount_vol 3 3 models /data/models "-b 4"

echo "=== Expanded Storage Ready ==="
df -h /data /data/opt /data/models
EOF
chmod 755 "$STAGE/usr/bin/dd-init-storage"

cat > "$STAGE/usr/bin/custom-boot.sh" << 'EOF'
#!/bin/sh

LOG="/tmp/custom-boot.log"
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG"
}

coldplug_ready() {
    [ -d /sys/class/net/wlan0 ] && \
    [ -s /data/BT_Addr ] && \
    [ -c /dev/stpbt ] && \
    [ -c /dev/leds_control ] && \
    [ -e /dev/snd/pcmC0D1c ]
}

log "=== DingDong custom-boot.sh (v2.0 minimal) starting ==="

# 1. Stop unused stock cloud, bridge, debug-capture, and busybox log services.
#    Always use --no-block so stopping units inside systemd's boot transaction never deadlocks.
#    NEVER stop launcher_6627.service, android-tools-adbd.service, or dropbear.service.
systemctl stop --no-block dingdong.service upgrade_app.service tcpdump.service stp_dump.service appmainprog.service busybox-klogd.service busybox-syslog.service syslog.socket >/dev/null 2>&1 || true
killall dingdong daemon.bin logupload upgrade_app tcpdump stp_dump appmainprog klogd syslogd >/dev/null 2>&1 || true
log "Stopped initial stock bloat and busybox klogd/syslogd"

# 2. Bind-mount persistent /home/root and /etc/shadow + ensure /data/etc/baseline-version + enable noatime,compr=zlib on /data
#    NEVER touch /data/dingdong/etc/log.txt, /data/nvram, or /data/BT_Addr.
mkdir -p /data/root/.ssh /data/etc/dropbear /data/etc/boot.d /data/opt /data/models
chmod 700 /data/root /data/root/.ssh
if [ ! -f /data/etc/shadow ]; then
    cp -p /etc/shadow /data/etc/shadow
    chmod 400 /data/etc/shadow
fi
if [ ! -s /data/etc/baseline-version ]; then
    printf "2018-v2.0.0-minimal\n" > /data/etc/baseline-version
    chmod 644 /data/etc/baseline-version
fi
mount -o remount,noatime,compr=zlib /data >/dev/null 2>&1 || true
grep -q ' /home/root ' /proc/mounts || mount --bind /data/root /home/root
grep -q ' /etc/shadow ' /proc/mounts || mount --bind /data/etc/shadow /etc/shadow
log "Remounted /data (noatime,compr=zlib) and bind-mounted /home/root + /etc/shadow"

# 3. Enable 96 MiB ZRAM compressed swap + small-RAM real-time audio VM tuning
if [ -b /dev/zram0 ] && ! grep -q '^/dev/zram0 ' /proc/swaps 2>/dev/null; then
    echo 1 > /sys/block/zram0/reset 2>/dev/null || true
    [ -w /sys/block/zram0/max_comp_streams ] && echo 4 > /sys/block/zram0/max_comp_streams 2>/dev/null || true
    [ -w /sys/block/zram0/comp_algorithm ] && echo lzo > /sys/block/zram0/comp_algorithm 2>/dev/null || true
    echo 100663296 > /sys/block/zram0/disksize 2>/dev/null || true
    mkswap /dev/zram0 >/dev/null 2>&1 && swapon -p 100 /dev/zram0 >/dev/null 2>&1 || true
fi
echo 30 > /proc/sys/vm/swappiness 2>/dev/null || true
echo 5 > /proc/sys/vm/dirty_background_ratio 2>/dev/null || true
echo 10 > /proc/sys/vm/dirty_ratio 2>/dev/null || true
echo 4096 > /proc/sys/vm/min_free_kbytes 2>/dev/null || true
log "Enabled 96 MiB ZRAM (lzo) swap and VM audio tuning"

# 4. Generate unique per-device Ed25519 host key if absent and start Dropbear SSH
if [ -x /data/usr/sbin/dropbear ]; then
    if [ ! -s /data/etc/dropbear/dropbear_ed25519_host_key ]; then
        /data/usr/sbin/dropbearkey -t ed25519 -f /data/etc/dropbear/dropbear_ed25519_host_key >> "$LOG" 2>&1
        chmod 600 /data/etc/dropbear/dropbear_ed25519_host_key
    fi
    systemctl start --no-block dropbear.service >> "$LOG" 2>&1 || true
    log "Started dropbear.service (TCP port 22)"
fi

# 5. Mount reclaimed Slot B storage (/data/opt -> mtd9, /data/models -> mtd3) when running on Slot A
if grep -q 'ubi\.mtd=8' /proc/cmdline && [ "$(cat /sys/class/ubi/ubi0/mtd_num 2>/dev/null)" = "8" ]; then
    [ -e /dev/ubi2 ] || ubiattach /dev/ubi_ctrl -m 9 -d 2 >/dev/null 2>&1 || true
    if [ -e /dev/ubi2_0 ]; then
        if grep -q ' /data/opt ' /proc/mounts; then
            mount -o remount,noatime,compr=zlib /data/opt >/dev/null 2>&1 || true
        else
            mount -t ubifs -o noatime,compr=zlib ubi2:opt /data/opt >/dev/null 2>&1 || true
        fi
        grep -q ' /data/opt ' /proc/mounts && log "Mounted ubi2:opt -> /data/opt (noatime,compr=zlib)"
    fi

    [ -e /dev/ubi3 ] || ubiattach /dev/ubi_ctrl -m 3 -d 3 -b 4 >/dev/null 2>&1 || true
    if [ -e /dev/ubi3_0 ]; then
        if grep -q ' /data/models ' /proc/mounts; then
            mount -o remount,noatime,compr=zlib /data/models >/dev/null 2>&1 || true
        else
            mount -t ubifs -o noatime,compr=zlib ubi3:models /data/models >/dev/null 2>&1 || true
        fi
        grep -q ' /data/models ' /proc/mounts && log "Mounted ubi3:models -> /data/models (noatime,compr=zlib)"
    fi
fi

# 6. Wait for cold-plug + NVRAM readiness (up to 10s), then set device-unique hostname
for i in 1 2 3 4 5 6 7 8 9 10; do
    coldplug_ready && break
    sleep 1
done
if [ -r /sys/class/net/wlan0/address ]; then
    mac4=$(tr -d ':\n' < /sys/class/net/wlan0/address | tail -c 4 | tr 'A-F' 'a-f')
    [ -n "$mac4" ] && hostname "dingdong-mini2-$mac4" 2>/dev/null || true
fi

# 7. Bring up USB RNDIS Ethernet (192.168.7.2/24)
for i in 1 2 3 4 5; do
    if [ -d /sys/class/net/rndis0 ]; then
        ip link set rndis0 up 2>/dev/null || ifconfig rndis0 up 2>/dev/null || true
        ip addr replace 192.168.7.2/24 dev rndis0 2>/dev/null || ifconfig rndis0 192.168.7.2 netmask 255.255.255.0 up 2>/dev/null || true
        log "Configured rndis0 = 192.168.7.2/24"
        break
    fi
    sleep 1
done

# 8. Auto-connect Wi-Fi if /data/etc/wpa_supplicant.conf defines a network={}
if ip -4 addr show dev wlan0 2>/dev/null | grep -q 'inet ' || ifconfig wlan0 2>/dev/null | grep -q 'inet addr:'; then
    log "wlan0 already has IPv4 address; keeping active connection"
elif [ -r /data/etc/wpa_supplicant.conf ] && grep -q '^[[:space:]]*network[[:space:]]*=' /data/etc/wpa_supplicant.conf; then
    for i in 1 2 3 4 5 6 7 8; do
        [ -d /sys/class/net/wlan0 ] && break
        sleep 1
    done
    if [ -d /sys/class/net/wlan0 ]; then
        killall wpa_supplicant udhcpc 2>/dev/null || true
        sleep 0.5
        ifconfig wlan0 up 2>/dev/null || ip link set wlan0 up 2>/dev/null || true
        /usr/sbin/wpa_supplicant -B -Dnl80211 -iwlan0 -c/data/etc/wpa_supplicant.conf >> "$LOG" 2>&1 || true
        /sbin/udhcpc -b -i wlan0 -s /usr/share/udhcpc/default.script >> "$LOG" 2>&1 || true
        log "Started wpa_supplicant + udhcpc on wlan0 using /data/etc/wpa_supplicant.conf"
    fi
fi

# 9. Second guard pass for lingering/respawned stock processes (including busybox-klogd & syslog)
sleep 2
if pidof dingdong >/dev/null 2>&1 || pidof daemon.bin >/dev/null 2>&1 || pidof logupload >/dev/null 2>&1 || pidof appmainprog >/dev/null 2>&1 || pidof klogd >/dev/null 2>&1 || pidof syslogd >/dev/null 2>&1; then
    systemctl stop --no-block dingdong.service upgrade_app.service tcpdump.service stp_dump.service appmainprog.service busybox-klogd.service busybox-syslog.service syslog.socket >/dev/null 2>&1 || true
    killall -9 dingdong daemon.bin logupload upgrade_app tcpdump stp_dump appmainprog klogd syslogd >/dev/null 2>&1 || true
    log "Second-pass cleanup stopped lingering/respawned stock processes"
fi

# 10. Extreme minimal daemon zeroing (leaving only adbd, dropbear, launcher_6627 + PID 1 systemd)
#     Honor escape hatches: /data/etc/keep_btservice, /data/etc/keep_tty, /data/etc/keep_debug_daemons
if [ ! -e /data/etc/keep_btservice ] && [ ! -e /data/etc/keep_debug_daemons ]; then
    systemctl stop --no-block 6627_btservice.service >/dev/null 2>&1 || true
    killall -9 btservice >/dev/null 2>&1 || true
    log "Stopped 6627_btservice.service (raw /dev/stpbt HCI ready)"
else
    log "Kept 6627_btservice.service (escape hatch present)"
fi

if [ ! -e /data/etc/keep_tty ] && [ ! -e /data/etc/keep_debug_daemons ]; then
    systemctl stop --no-block serial-getty@ttyS0.service getty@tty1.service >/dev/null 2>&1 || true
    log "Stopped serial-getty@ttyS0 & getty@tty1"
else
    log "Kept TTY getty services (escape hatch present)"
fi

if [ ! -e /data/etc/keep_debug_daemons ]; then
    systemctl stop --no-block ntpd.service systemd-logind.service dbus.service dbus.socket systemd-coredump.socket >/dev/null 2>&1 || true
    killall ntpd >/dev/null 2>&1 || true

    if ! coldplug_ready; then
        for i in 1 2 3 4 5 6; do
            coldplug_ready && break
            sleep 1
        done
    fi
    if coldplug_ready; then
        systemctl stop --no-block systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket >/dev/null 2>&1 || true
        log "Cold-plug & NVRAM verified; stopped systemd-udevd + sockets"
    else
        log "WARNING: cold-plug readiness incomplete; keeping systemd-udevd active"
    fi

    systemctl stop --no-block systemd-journald.service systemd-journald.socket systemd-journald-dev-log.socket systemd-journald-audit.socket >/dev/null 2>&1 || true
    sleep 0.5
    rm -rf /run/log/journal >/dev/null 2>&1 || true
    log "Stopped ntpd, logind, dbus, coredump.socket, and journald + sockets"
else
    journalctl --vacuum-size=2M >/dev/null 2>&1 || true
    log "Kept debug daemons (/data/etc/keep_debug_daemons present); capped journald at 2M"
fi

# 11. Run optional application boot hooks in /data/etc/boot.d/*.sh
for script in /data/etc/boot.d/*.sh; do
    if [ -x "$script" ]; then
        log "Running boot hook: $script"
        "$script" >> "$LOG" 2>&1 || log "Hook $script exited non-zero"
    fi
done

log "=== DingDong custom-boot.sh complete ==="
exit 0
EOF
chmod 755 "$STAGE/usr/bin/custom-boot.sh"

cat > "$STAGE/usr/bin/dd-wifi" << 'EOF'
#!/bin/sh
set -u

usage() {
    echo "Usage: dd-wifi \"<SSID>\" [\"<PSK>\"]"
    echo "Configure persistent Wi-Fi (/data/etc/wpa_supplicant.conf) and connect wlan0 immediately."
}

if [ $# -lt 1 ] || [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    usage
    exit 0
fi

SSID="$1"
PSK="${2:-}"

if [ -z "$SSID" ]; then
    echo "ERROR: SSID cannot be empty." >&2
    usage >&2
    exit 1
fi

escape_wpa() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

ESC_SSID=$(escape_wpa "$SSID")
CONF="/data/etc/wpa_supplicant.conf"
mkdir -p /data/etc

if [ -n "$PSK" ]; then
    ESC_PSK=$(escape_wpa "$PSK")
    cat > "$CONF" << CONFEOF
ctrl_interface=/tmp/wpa_supplicant
update_config=1

network={
    ssid="$ESC_SSID"
    psk="$ESC_PSK"
    key_mgmt=WPA-PSK
}
CONFEOF
else
    cat > "$CONF" << CONFEOF
ctrl_interface=/tmp/wpa_supplicant
update_config=1

network={
    ssid="$ESC_SSID"
    key_mgmt=NONE
}
CONFEOF
fi
chmod 600 "$CONF"

for i in 1 2 3 4 5 6 7 8; do
    [ -d /sys/class/net/wlan0 ] && break
    sleep 1
done

if [ ! -d /sys/class/net/wlan0 ]; then
    echo "ERROR: wlan0 interface not found." >&2
    exit 1
fi

killall wpa_supplicant udhcpc >/dev/null 2>&1 || true
sleep 0.5
ip link set wlan0 up >/dev/null 2>&1 || ifconfig wlan0 up >/dev/null 2>&1 || true

/usr/sbin/wpa_supplicant -B -Dnl80211 -iwlan0 -c"$CONF"

state=""
for i in $(seq 1 20); do
    state=$(/usr/sbin/wpa_cli -p /tmp/wpa_supplicant -i wlan0 status 2>/dev/null | sed -n 's/^wpa_state=//p' | head -n 1)
    if [ "$state" = "COMPLETED" ]; then
        break
    fi
    sleep 1
done

if [ "$state" != "COMPLETED" ]; then
    echo "ERROR: Wi-Fi association timed out (last wpa_state=$state)." >&2
    exit 1
fi

/sbin/udhcpc -n -q -t 10 -i wlan0 -s /usr/share/udhcpc/default.script
/sbin/udhcpc -b -i wlan0 -s /usr/share/udhcpc/default.script >/dev/null 2>&1 || true

IP=$(ip -4 addr show dev wlan0 2>/dev/null | sed -n 's/.*inet \([0-9.]*\)\/.*/\1/p' | head -n 1)
if [ -z "$IP" ]; then
    IP=$(ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p' | head -n 1)
fi

if [ -z "$IP" ]; then
    echo "ERROR: Wi-Fi associated but DHCP did not return an IPv4 address." >&2
    exit 1
fi

echo "Wi-Fi Connected!"
echo "SSID       : $SSID"
echo "IP Address : $IP"
echo "SSH Command: ssh root@$IP"
echo "Note       : Default root password is 'dingdong' — run 'passwd' after login to change it."
exit 0
EOF
chmod 755 "$STAGE/usr/bin/dd-wifi"

sed -i 's/\r$//' \
    "$STAGE/usr/bin/android-gadget-setup" \
    "$STAGE/usr/bin/dd-init-storage" \
    "$STAGE/usr/bin/custom-boot.sh" \
    "$STAGE/usr/bin/dd-wifi" \
    "$STAGE/etc/baseline-version" \
    "$STAGE/etc/boot.d/README.txt" \
    "$STAGE/root/.profile" \
    "$STAGE/etc/shadow"

echo "[5/5] Building UBIFS (-F space-fixup) and UBI image..."
mkfs.ubifs -r "$STAGE" -m 2048 -e 126976 -c 129 -F -o "$OUT_UBIFS"

cat > "$UBINIZE_CFG" << EOF
[ubifs]
mode=ubi
image=$OUT_UBIFS
vol_id=0
vol_size=16379904
vol_type=dynamic
vol_name=useradata
vol_flags=autoresize
EOF

ubinize -o "$OUT_UBI" -m 2048 -p 128KiB -s 2048 -O 2048 "$UBINIZE_CFG"

ls -lh "$OUT_UBIFS" "$OUT_UBI"
sha256sum "$OUT_UBI"
if command -v ubireader_display_info >/dev/null 2>&1; then
    ubireader_display_info "$OUT_UBI" | head -n 45
fi
