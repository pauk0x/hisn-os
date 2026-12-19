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

REUSE_ROOTFS="${HISN_REUSE_ROOTFS:-0}"
if [[ "$REUSE_ROOTFS" == "1" && -x "$ROOTFS/usr/bin/apt-get" ]]; then
  rm -rf "$ISODIR" "$OUT"
else
  rm -rf "$WORK" "$OUT"
  mkdir -p "$ROOTFS"
fi
mkdir -p "$ISODIR/casper" "$ISODIR/boot/grub"

# 1. Build all Rust GUI applications for amd64
cargo build --workspace --release --target x86_64-unknown-linux-gnu --manifest-path "$ROOT/Cargo.toml"

# 2. Create Ubuntu Minimal amd64 root filesystem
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

# 3. Configure Ubuntu repositories and install kernel + casper + labwc
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
cat > "$ROOTFS/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main universe restricted multiverse
deb $MIRROR $SUITE-updates main universe restricted multiverse
deb http://archive.ubuntu.com/ubuntu $SUITE-security main universe restricted multiverse
EOF

chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y --no-install-recommends \
  linux-image-generic initramfs-tools casper systemd-sysv sudo \
  labwc seatd dbus-x11 network-manager plymouth plymouth-themes \
  mesa-vulkan-drivers libgl1-mesa-dri libegl1 libfontconfig1 libfreetype6 \
  libwayland-client0 libwayland-cursor0 libwayland-egl1 libx11-6 libxkbcommon0 \
  foot fonts-dejavu ca-certificates flatpak xz-utils

# 4. Install compiled Rust GUI binaries and Hisn assets
install -d "$ROOTFS/usr/bin" "$ROOTFS/usr/share/hisn" "$ROOTFS/usr/share/plymouth/themes/hisn"
for bin in hisn-shell hisn-files hisn-runner hisn-store; do
  install -m 0755 "$ROOT/target/x86_64-unknown-linux-gnu/release/$bin" "$ROOTFS/usr/bin/$bin"
done
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/hisn/logo.svg"
install -m 0644 "$ROOT/assets/wallpaper.svg" "$ROOTFS/usr/share/hisn/wallpaper.svg"
install -m 0644 "$ROOT/packaging/plymouth/hisn.plymouth" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.plymouth"
install -m 0644 "$ROOT/packaging/plymouth/hisn.script" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.script"
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/plymouth/themes/hisn/logo.svg"

# 5. Configure automatic login and Labwc + Hisn Shell startup
mkdir -p "$ROOTFS/etc/labwc"
cat > "$ROOTFS/etc/profile" <<'EOF'
LANG=C.UTF-8
LC_ALL=C.UTF-8
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
  export LIBGL_ALWAYS_SOFTWARE=1
  export WLR_RENDERER=pixman
  export WLR_NO_HARDWARE_CURSORS=1
  export WLR_RENDERER_ALLOW_SOFTWARE=1
  export LIBSEAT_BACKEND=seatd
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
export LIBGL_ALWAYS_SOFTWARE=1
export WLR_RENDERER=pixman
export WLR_NO_HARDWARE_CURSORS=1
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

# 6. Build compressed filesystem and GRUB bootloader
cleanup
trap - EXIT
rm -rf "$ROOTFS/var/cache/apt/archives"/* "$ROOTFS/tmp"/*
mksquashfs "$ROOTFS" "$ISODIR/casper/filesystem.squashfs" -noappend >/dev/null
printf $(du -sx --block-size=1 "$ROOTFS" | cut -f1) > "$ISODIR/casper/filesystem.size"

KERNEL="$(find "$ROOTFS/boot" -maxdepth 1 -name 'vmlinuz-*' | sort -V | tail -1)"
INITRD="$(find "$ROOTFS/boot" -maxdepth 1 -name 'initrd.img-*' | sort -V | tail -1)"
[[ -n "$KERNEL" && -n "$INITRD" ]] || { echo "Kernel or initramfs was not produced." >&2; exit 1; }
cp "$KERNEL" "$ISODIR/casper/vmlinuz"
cp "$INITRD" "$ISODIR/casper/initrd"

cat > "$ISODIR/boot/grub/grub.cfg" <<'EOF'
set timeout=3
set default=0
insmod all_video
insmod gfxterm
set gfxmode=1024x768
terminal_output gfxterm

menuentry "Hisn OS" {
  linux /casper/vmlinuz boot=casper username=hisn hostname=hisn-os ---
  initrd /casper/initrd
}

menuentry "Hisn OS (Safe Graphics)" {
  linux /casper/vmlinuz boot=casper username=hisn hostname=hisn-os nomodeset ---
  initrd /casper/initrd
}
EOF

grub-mkrescue -o "$OUT" "$ISODIR" >/dev/null
printf 'Created bootable ISO: %s\n' "$OUT"
file "$OUT"
