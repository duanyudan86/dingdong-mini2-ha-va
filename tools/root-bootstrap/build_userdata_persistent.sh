#!/usr/bin/env bash
set -euo pipefail

# Build a persistent USRDATA UBI image for DingDong mini2 (LS-TOP2 / MT8516).
# Configure paths via environment variables before running:
#   SRC_TREE      (required) Extracted stock USRDATA 'useradata' directory tree
#   OUT_DIR       (optional) Output directory (default: ./out)
#   WORK_DIR      (optional) Temporary staging directory (default: /tmp/dingdong_ubi_work)
#   DROPBEAR_BIN  (optional) Static ARM64 dropbearmulti binary for persistent SSH/SCP
#   ADB_PUBKEY    (optional) Host ADB public key (e.g. ~/.android/adbkey.pub)
#   SSH_PUBKEY    (optional) User SSH public key installed to /home/root/.ssh/authorized_keys
#   ROOTFS_TREE   (optional) Extracted stock ROOTFS1 tree to seed /data/etc/shadow

SRC_TREE="${SRC_TREE:-}"
OUT_DIR="${OUT_DIR:-$(pwd)/out}"
WORK_DIR="${WORK_DIR:-/tmp/dingdong_ubi_work}"
DROPBEAR_BIN="${DROPBEAR_BIN:-}"
ADB_PUBKEY="${ADB_PUBKEY:-}"
SSH_PUBKEY="${SSH_PUBKEY:-}"
ROOTFS_TREE="${ROOTFS_TREE:-}"

if [ -z "$SRC_TREE" ] || [ ! -d "$SRC_TREE" ]; then
    echo "Usage: SRC_TREE=/path/to/useradata [OUT_DIR=./out] [DROPBEAR_BIN=/path/to/dropbearmulti] [ADB_PUBKEY=/path/to/adbkey.pub] [SSH_PUBKEY=/path/to/id_ed25519.pub] $0" >&2
    exit 1
fi

command -v mkfs.ubifs >/dev/null 2>&1 || { echo "ERROR: mkfs.ubifs not found (install mtd-utils)" >&2; exit 1; }
command -v ubinize >/dev/null 2>&1 || { echo "ERROR: ubinize not found (install mtd-utils)" >&2; exit 1; }

STAGE="$WORK_DIR/usrdata_persistent_tree"
OUT_UBIFS="$WORK_DIR/userdata_persistent.ubifs"
UBINIZE_CFG="$WORK_DIR/ubinize_persistent.cfg"
OUT_UBI="$OUT_DIR/userdata_persistent.ubi"

mkdir -p "$WORK_DIR" "$OUT_DIR"

echo "[1/6] Staging clean copy of stock USRDATA tree..."
rm -rf "$STAGE"
cp -a "$SRC_TREE" "$STAGE"

echo "[2/6] Installing permanent ADB trigger & optional ADB authorized key..."
mkdir -p "$STAGE/dingdong/etc" "$STAGE/misc/adb" "$STAGE/usr/bin"
printf "1\n" > "$STAGE/dingdong/etc/log.txt"
chmod 644 "$STAGE/dingdong/etc/log.txt"

if [ -n "$ADB_PUBKEY" ] && [ -f "$ADB_PUBKEY" ]; then
    cp "$ADB_PUBKEY" "$STAGE/misc/adb/adb_keys"
    chmod 644 "$STAGE/misc/adb/adb_keys"
    echo "      Installed ADB public key from $ADB_PUBKEY"
else
    echo "      ADB_PUBKEY not set; skipping /data/misc/adb/adb_keys"
fi

echo "[3/6] Installing optional static ARM64 Dropbear SSH server..."
mkdir -p "$STAGE/usr/sbin" "$STAGE/etc/dropbear" "$STAGE/etc/boot.d" "$STAGE/root/.ssh"
if [ -n "$DROPBEAR_BIN" ] && [ -f "$DROPBEAR_BIN" ]; then
    cp "$DROPBEAR_BIN" "$STAGE/usr/sbin/dropbearmulti"
    chmod 755 "$STAGE/usr/sbin/dropbearmulti"
    ln -sf dropbearmulti "$STAGE/usr/sbin/dropbear"
    ln -sf dropbearmulti "$STAGE/usr/sbin/dropbearkey"
    ln -sf dropbearmulti "$STAGE/usr/sbin/scp"
    echo "      Installed dropbearmulti (Ed25519 host key will be auto-generated on first boot)"
else
    echo "      DROPBEAR_BIN not set; skipping Dropbear SSH installation"
fi

echo "[4/6] Setting up persistent writable /home/root and /etc/shadow..."
chmod 700 "$STAGE/root" "$STAGE/root/.ssh"
cat > "$STAGE/root/.profile" << 'EOF'
export PATH="/data/usr/sbin:/data/usr/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export PS1='root@dingdong:\w# '
EOF
chmod 644 "$STAGE/root/.profile"

if [ -n "$SSH_PUBKEY" ] && [ -f "$SSH_PUBKEY" ]; then
    cp "$SSH_PUBKEY" "$STAGE/root/.ssh/authorized_keys"
    chmod 600 "$STAGE/root/.ssh/authorized_keys"
    echo "      Installed SSH authorized_keys from $SSH_PUBKEY"
fi

if [ -n "$ROOTFS_TREE" ] && [ -f "$ROOTFS_TREE/etc/shadow" ]; then
    cp -p "$ROOTFS_TREE/etc/shadow" "$STAGE/etc/shadow"
    chmod 400 "$STAGE/etc/shadow"
    echo "      Seeded /data/etc/shadow from ROOTFS_TREE"
else
    echo "      ROOTFS_TREE not set; /data/etc/shadow will be initialized on first boot"
fi

cat > "$STAGE/etc/boot.d/README.txt" << 'EOF'
Drop executable *.sh scripts here to run automatically at boot
after ADB, Dropbear SSH, USB RNDIS, and Wi-Fi initialization.
EOF
chmod 644 "$STAGE/etc/boot.d/README.txt"

echo "[5/6] Writing persistent boot scripts (android-gadget-setup & custom-boot.sh)..."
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
mountpoint -q /dev/usb-ffs/adb || mount -o uid=2000,gid=2000 -t functionfs adb /dev/usb-ffs/adb
echo "adb" > /sys/class/android_usb/android0/f_ffs/aliases

echo "0" > /sys/class/android_usb/android0/enable
echo "0e8d" > /sys/class/android_usb/android0/idVendor
echo "2005" > /sys/class/android_usb/android0/idProduct
echo "rndis,adb" > /sys/class/android_usb/android0/functions
echo "1" > /sys/class/android_usb/android0/enable

# Register independent runtime systemd services (outside adbd's cgroup)
mkdir -p /run/systemd/system

cat > /run/systemd/system/dropbear.service << 'UNIT'
[Unit]
Description=Dropbear SSH Server
After=network.target

[Service]
Type=simple
Environment=PATH=/data/usr/sbin:/data/usr/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/data/usr/sbin/dropbear -F -E -r /data/etc/dropbear/dropbear_ed25519_host_key -B -p 22
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT

cat > /run/systemd/system/custom-boot.service << 'UNIT'
[Unit]
Description=DingDong Custom Boot (Disable Cloud Services & Start SSH/RNDIS)
After=android-tools-adbd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/data/usr/bin/custom-boot.sh
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT

# Trigger asynchronously so ExecStartPre never blocks or deadlocks systemd
(
    sleep 0.2
    systemctl daemon-reload
    systemctl start --no-block custom-boot.service
) >/tmp/boot-trigger.log 2>&1 </dev/null &

sleep 1
exit 0
EOF
chmod 755 "$STAGE/usr/bin/android-gadget-setup"

cat > "$STAGE/usr/bin/custom-boot.sh" << 'EOF'
#!/bin/sh

LOG="/tmp/custom-boot.log"
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG"
}

log "=== DingDong custom-boot.sh starting ==="

# 1. Immediately disable dead JD/Linglong cloud & unused debug services
systemctl stop dingdong.service upgrade_app.service tcpdump.service stp_dump.service >/dev/null 2>&1 || true
killall dingdong daemon.bin upgrade_app tcpdump stp_dump >/dev/null 2>&1 || true
log "Stopped dingdong, upgrade_app, tcpdump, stp_dump services"

# 2. Bind-mount persistent writable /home/root and /etc/shadow
mkdir -p /data/root/.ssh /data/etc/dropbear /data/etc/boot.d
chmod 700 /data/root /data/root/.ssh
if [ ! -f /data/etc/shadow ]; then
    cp -p /etc/shadow /data/etc/shadow
    chmod 400 /data/etc/shadow
fi
mountpoint -q /home/root || mount --bind /data/root /home/root
mountpoint -q /etc/shadow || mount --bind /data/etc/shadow /etc/shadow
log "Bind-mounted /data/root -> /home/root and /data/etc/shadow -> /etc/shadow"

# 3. Ensure Ed25519 host key exists and launch independent Dropbear SSH service
if [ -x /data/usr/sbin/dropbear ]; then
    if [ ! -s /data/etc/dropbear/dropbear_ed25519_host_key ]; then
        /data/usr/sbin/dropbearkey -t ed25519 -f /data/etc/dropbear/dropbear_ed25519_host_key >> "$LOG" 2>&1
        chmod 600 /data/etc/dropbear/dropbear_ed25519_host_key
    fi
    systemctl start --no-block dropbear.service >> "$LOG" 2>&1 || true
    log "Started dropbear.service (TCP port 22)"
else
    log "Dropbear binary not installed; skipping SSH startup"
fi

# 4. Bring up USB RNDIS Ethernet (192.168.7.2/24)
for i in 1 2 3 4 5; do
    if [ -d /sys/class/net/rndis0 ]; then
        ip link set rndis0 up 2>/dev/null || ifconfig rndis0 up 2>/dev/null || true
        ip addr replace 192.168.7.2/24 dev rndis0 2>/dev/null || ifconfig rndis0 192.168.7.2 netmask 255.255.255.0 up 2>/dev/null || true
        log "Configured rndis0 = 192.168.7.2/24"
        break
    fi
    sleep 1
done

# 5. Optional Wi-Fi auto-connect when /data/etc/wpa_supplicant.conf defines a network={}
if [ -r /data/etc/wpa_supplicant.conf ] && grep -q '^[[:space:]]*network[[:space:]]*=' /data/etc/wpa_supplicant.conf; then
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

# 6. Second guard pass: ensure dingdong / daemon.bin did not linger
sleep 2
if pidof dingdong >/dev/null 2>&1 || pidof daemon.bin >/dev/null 2>&1; then
    systemctl stop dingdong.service >/dev/null 2>&1 || true
    killall -9 dingdong daemon.bin >/dev/null 2>&1 || true
    log "Second-pass cleanup stopped lingering dingdong/daemon.bin"
fi

# 7. Run optional user boot hooks in /data/etc/boot.d/*.sh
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

# Ensure no stale CRLF in scripts
sed -i 's/\r$//' "$STAGE/usr/bin/android-gadget-setup" "$STAGE/usr/bin/custom-boot.sh" "$STAGE/root/.profile"

echo "[6/6] Building UBIFS (-F space-fixup) and UBI image (exact factory geometry)..."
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

echo "=== Verification ==="
ls -lh "$OUT_UBIFS" "$OUT_UBI"
sha256sum "$OUT_UBI"
if command -v ubireader_display_info >/dev/null 2>&1; then
    ubireader_display_info "$OUT_UBI" | head -n 45
fi
