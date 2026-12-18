#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${ROOT}/Hisn-OS-amd64.iso"
WORK="${ROOT}/.build"
ROOTFS="${WORK}/rootfs"
ISODIR="${WORK}/iso"
MIRROR="${HISN_MIRROR:-http://archive.ubuntu.com/ubuntu}"
SUITE="${HISN_SUITE:-noble}"
export DEBIAN_FRONTEND=noninteractive

require() { command -v "$1" >/dev/null || { echo "Missing dependency: $1" >&2; exit 1; }; }
for tool in cargo debootstrap qemu-x86_64-static mksquashfs grub-mkrescue xorriso; do require "$tool"; done
[[ "$(uname -m)" == "x86_64" || "${HISN_ALLOW_NON_AMD64:-0}" == "1" ]] || {
  echo "This script targets amd64. Set HISN_ALLOW_NON_AMD64=1 only for a cross-build host." >&2; exit 1;
}

if [[ "$(uname -m)" != "x86_64" ]]; then
  echo "Cross-building amd64 image on $(uname -m) using QEMU." >&2
fi

REUSE_ROOTFS="${HISN_REUSE_ROOTFS:-0}"
if [[ "$REUSE_ROOTFS" == "1" && -x "$ROOTFS/usr/bin/apt-get" ]]; then
  echo "Reusing prepared amd64 rootfs: $ROOTFS" >&2
  rm -rf "$ISODIR" "$OUT"
else
  rm -rf "$WORK" "$OUT"
  mkdir -p "$ROOTFS"
fi
mkdir -p "$ISODIR/live" "$ISODIR/boot/grub"

# Build all Rust GUI applications for the architecture of the ISO.
PKG_CONFIG=/usr/bin/x86_64-linux-gnu-pkg-config \
PKG_CONFIG_ALLOW_CROSS=1 \
PKG_CONFIG_PATH=/usr/lib/x86_64-linux-gnu/pkgconfig:/usr/share/pkgconfig \
CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=x86_64-linux-gnu-gcc \
cargo build --workspace --release --target x86_64-unknown-linux-gnu --manifest-path "$ROOT/Cargo.toml"

# Create an Ubuntu Minimal amd64 root filesystem and complete the foreign stage with QEMU.
if [[ "$REUSE_ROOTFS" != "1" ]]; then
  debootstrap --arch=amd64 --foreign --variant=minbase "$SUITE" "$ROOTFS" "$MIRROR"
  cp /usr/bin/qemu-x86_64-static "$ROOTFS/usr/bin/"
  chroot "$ROOTFS" /debootstrap/debootstrap --second-stage
fi

mount --bind /dev "$ROOTFS/dev"
mount --bind /dev/pts "$ROOTFS/dev/pts"
mount -t proc proc "$ROOTFS/proc"
mount -t sysfs sysfs "$ROOTFS/sys"
cleanup() {
  umount -lf "$ROOTFS/dev/pts" 2>/dev/null || true
  umount -lf "$ROOTFS/dev" 2>/dev/null || true
  umount -lf "$ROOTFS/proc" 2>/dev/null || true
  umount -lf "$ROOTFS/sys" 2>/dev/null || true
}
trap cleanup EXIT

cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
cat > "$ROOTFS/etc/apt/sources.list" <<EOF
 deb $MIRROR $SUITE main universe restricted multiverse
 deb $MIRROR $SUITE-updates main universe restricted multiverse
 deb http://security.ubuntu.com/ubuntu $SUITE-security main universe restricted multiverse
EOF
sed -i 's/^ deb/deb/' "$ROOTFS/etc/apt/sources.list"
chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y --no-install-recommends \
  linux-image-generic initramfs-tools live-boot systemd-sysv sudo \
  labwc dbus-x11 network-manager plymouth plymouth-themes \
  mesa-vulkan-drivers libgl1-mesa-dri libegl1 libfontconfig1 libfreetype6 \
  libwayland-client0 libwayland-cursor0 libx11-6 libxkbcommon0 \
  fonts-dejavu ca-certificates flatpak xz-utils

# Install the cross-compiled GUI binaries and the Hisn visual identity.
install -d "$ROOTFS/usr/bin" "$ROOTFS/usr/share/hisn" "$ROOTFS/usr/share/plymouth/themes/hisn"
for bin in hisn-shell hisn-files hisn-runner hisn-store; do
  install -m 0755 "$ROOT/target/x86_64-unknown-linux-gnu/release/$bin" "$ROOTFS/usr/bin/$bin"
done
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/hisn/logo.svg"
install -m 0644 "$ROOT/packaging/plymouth/hisn.plymouth" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.plymouth"
install -m 0644 "$ROOT/packaging/plymouth/hisn.script" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.script"
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/plymouth/themes/hisn/logo.svg"

# Configure a live desktop session with automatic login and Hisn shell startup.
mkdir -p "$ROOTFS/etc/labwc"
cat > "$ROOTFS/etc/profile" <<'EOF'
LANG=C.UTF-8
LC_ALL=C.UTF-8
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
  export WLR_NO_HARDWARE_CURSORS=1
  export XDG_RUNTIME_DIR="/tmp/runtime-$USER"
  mkdir -p "$XDG_RUNTIME_DIR"
  chmod 0700 "$XDG_RUNTIME_DIR"
  exec labwc
fi
EOF

cat > "$ROOTFS/etc/labwc/autostart" <<'EOF'
#!/bin/sh
export XDG_CURRENT_DESKTOP=Hisn
export XDG_SESSION_DESKTOP=Hisn
export GDK_BACKEND=wayland,x11
/usr/bin/hisn-shell &
EOF
chmod +x "$ROOTFS/etc/labwc/autostart"

mkdir -p "$ROOTFS/etc/systemd/system/getty@tty1.service.d"
cat > "$ROOTFS/etc/systemd/system/getty@tty1.service.d/autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin hisn --noclear %I $TERM
EOF

chroot "$ROOTFS" useradd -m -s /bin/bash hisn || true
chroot "$ROOTFS" usermod -aG audio,video,render,plugdev,sudo,seat hisn || true
chroot "$ROOTFS" passwd -d hisn
chroot "$ROOTFS" systemctl enable seatd NetworkManager || true
























chroot "$ROOTFS" apt-get clean
rm -f "$ROOTFS/usr/bin/qemu-x86_64-static"

# Build the compressed live filesystem and copy the amd64 kernel/initramfs.
cleanup
trap - EXIT
rm -rf "$ROOTFS/var/cache/apt/archives"/* "$ROOTFS/tmp"/*
mksquashfs "$ROOTFS" "$ISODIR/live/filesystem.squashfs" -comp zstd -b 1M -noappend >/dev/null
KERNEL="$(find "$ROOTFS/boot" -maxdepth 1 -name 'vmlinuz-*' | sort -V | tail -1)"
INITRD="$(find "$ROOTFS/boot" -maxdepth 1 -name 'initrd.img-*' | sort -V | tail -1)"
[[ -n "$KERNEL" && -n "$INITRD" ]] || { echo "Kernel or initramfs was not produced." >&2; exit 1; }
cp "$KERNEL" "$ISODIR/live/vmlinuz"
cp "$INITRD" "$ISODIR/live/initrd.img"
cat > "$ISODIR/boot/grub/grub.cfg" <<'EOF'
set timeout=5
set default=0
insmod all_video
insmod gfxterm
set gfxmode=1024x768
terminal_output gfxterm
menuentry "Hisn OS" {
  linux /live/vmlinuz boot=live components quiet splash loglevel=3
  initrd /live/initrd.img
}
menuentry "Hisn OS (safe graphics)" {
  linux /live/vmlinuz boot=live components nomodeset
  initrd /live/initrd.img
}
EOF

# grub-mkrescue creates an ISO bootable through legacy BIOS and UEFI firmware.
grub-mkrescue -o "$OUT" "$ISODIR" >/dev/null
printf 'Created bootable ISO: %s\n' "$OUT"
file "$OUT"
