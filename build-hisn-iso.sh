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

# 3. Configure Ubuntu repositories and install kernel + casper + KDE Plasma desktop
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
cat > "$ROOTFS/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main universe restricted multiverse
deb $MIRROR $SUITE-updates main universe restricted multiverse
deb http://archive.ubuntu.com/ubuntu $SUITE-security main universe restricted multiverse
EOF

chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y --no-install-recommends \
  linux-image-generic initramfs-tools casper systemd-sysv sudo \
  kde-plasma-desktop sddm plasma-nm plasma-pa dolphin konsole firefox \
  plasma-discover plasma-discover-backend-flatpak flatpak vlc ark gwenview \
  network-manager systemd-resolved calamares calamares-settings-ubuntu \
  dbus-x11 plymouth plymouth-themes \
  mesa-vulkan-drivers libgl1-mesa-dri libegl1 libfontconfig1 libfreetype6 \
  libwayland-client0 libwayland-cursor0 libwayland-egl1 libx11-6 libxkbcommon0 \
  fonts-dejavu ca-certificates xz-utils

# Configure Flathub repository so Discover works with the full library
chroot "$ROOTFS" flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo || true

# 4. Install compiled Rust GUI binaries, Hisn assets, and .desktop entries
install -d \
  "$ROOTFS/usr/bin" \
  "$ROOTFS/usr/share/hisn" \
  "$ROOTFS/usr/share/applications" \
  "$ROOTFS/usr/share/pixmaps" \
  "$ROOTFS/usr/share/icons/hicolor/scalable/apps" \
  "$ROOTFS/usr/share/wallpapers/Hisn/contents/images" \
  "$ROOTFS/usr/share/plymouth/themes/hisn"

for bin in hisn-shell hisn-files hisn-runner hisn-store; do
  install -m 0755 "$ROOT/target/x86_64-unknown-linux-gnu/release/$bin" "$ROOTFS/usr/bin/$bin"
done

install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/hisn/logo.svg"
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/pixmaps/hisn-os.svg"
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/icons/hicolor/scalable/apps/hisn-os.svg"
install -m 0644 "$ROOT/assets/wallpaper.svg" "$ROOTFS/usr/share/hisn/wallpaper.svg"
install -m 0644 "$ROOT/assets/wallpaper.svg" "$ROOTFS/usr/share/wallpapers/Hisn/contents/images/1920x1080.svg"
install -m 0644 "$ROOT/packaging/plymouth/hisn.plymouth" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.plymouth"
install -m 0644 "$ROOT/packaging/plymouth/hisn.script" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.script"
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/plymouth/themes/hisn/logo.svg"

cat > "$ROOTFS/usr/share/applications/hisn-shell.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Shell
Comment=Hisn OS dark glass shell
Exec=/usr/bin/hisn-shell
Icon=/usr/share/hisn/logo.svg
Terminal=false
Categories=System;Utility;
EOF

cat > "$ROOTFS/usr/share/applications/hisn-files.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Files
Comment=Hisn OS file manager
Exec=/usr/bin/hisn-files
Icon=/usr/share/hisn/logo.svg
Terminal=false
Categories=System;FileManager;
EOF

cat > "$ROOTFS/usr/share/applications/hisn-runner.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Runner
Comment=Hisn OS application launcher
Exec=/usr/bin/hisn-runner
Icon=/usr/share/hisn/logo.svg
Terminal=false
Categories=System;Utility;
EOF

cat > "$ROOTFS/usr/share/applications/hisn-store.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Store
Comment=Hisn OS software center
Exec=/usr/bin/hisn-store
Icon=/usr/share/hisn/logo.svg
Terminal=false
Categories=System;PackageManager;
EOF

chroot "$ROOTFS" gtk-update-icon-cache -f /usr/share/icons/hicolor 2>/dev/null || true

# 5. Full Hisn OS Rebranding
cat > "$ROOTFS/etc/os-release" <<'EOF'
NAME="Hisn OS"
VERSION="1.0"
ID=hisn
ID_LIKE=ubuntu debian
PRETTY_NAME="Hisn OS 1.0"
VERSION_ID="1.0"
VERSION_CODENAME=noble
UBUNTU_CODENAME=noble
HOME_URL="https://github.com/pauk0x/hisn-os"
SUPPORT_URL="https://github.com/pauk0x/hisn-os/issues"
BUG_REPORT_URL="https://github.com/pauk0x/hisn-os/issues"
LOGO=hisn-os
EOF

cat > "$ROOTFS/etc/lsb-release" <<'EOF'
DISTRIB_ID=Hisn
DISTRIB_RELEASE=1.0
DISTRIB_CODENAME=noble
DISTRIB_DESCRIPTION="Hisn OS 1.0"
EOF

cat > "$ROOTFS/etc/issue" <<'EOF'
Hisn OS 1.0 \n \l

EOF

cat > "$ROOTFS/etc/issue.net" <<'EOF'
Hisn OS 1.0
EOF

# Set Plymouth boot splash theme to Hisn
chroot "$ROOTFS" plymouth-set-default-theme hisn 2>/dev/null || true

# 6. Configure user, SDDM autologin to Plasma, and KDE BreezeDark + Hisn branding
chroot "$ROOTFS" useradd -m -s /bin/bash hisn || true
chroot "$ROOTFS" usermod -aG audio,video,render,plugdev,sudo,netdev hisn || true
chroot "$ROOTFS" passwd -d hisn

mkdir -p "$ROOTFS/etc/sddm.conf.d"
cat > "$ROOTFS/etc/sddm.conf.d/autologin.conf" <<'EOF'
[Autologin]
User=hisn
Session=plasma
EOF

cat > "$ROOTFS/etc/sddm.conf.d/theme.conf" <<'EOF'
[Theme]
Current=breeze
EOF

# Override Breeze SDDM theme background with Hisn wallpaper if installed
if [[ -d "$ROOTFS/usr/share/sddm/themes/breeze" ]]; then
  cat > "$ROOTFS/usr/share/sddm/themes/breeze/theme.conf.user" <<'EOF'
[General]
background=/usr/share/hisn/wallpaper.svg
type=image
EOF
fi

# Configure default KDE Plasma dark theme (BreezeDark), wallpaper, and Hisn start menu icon
for cfg_dir in "$ROOTFS/etc/skel/.config" "$ROOTFS/home/hisn/.config"; do
  mkdir -p "$cfg_dir"
  cat > "$cfg_dir/kdeglobals" <<'EOF'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark

[KDE]
LookAndFeelPackage=org.kde.breezedark.desktop
EOF

  cat > "$cfg_dir/kscreenlockerrc" <<'EOF'
[Greeter][Wallpaper][org.kde.image][General]
Image=file:///usr/share/hisn/wallpaper.svg
EOF

  cat > "$cfg_dir/plasma-org.kde.plasma.desktop-appletsrc" <<'EOF'
[Containments][1]
ItemGeometriesHorizontal=
activityId=
formfactor=0
immutability=1
lastScreen=0
location=0
plugin=org.kde.plasma.folder
wallpaperplugin=org.kde.image

[Containments][1][Wallpaper][org.kde.image][General]
Image=file:///usr/share/hisn/wallpaper.svg

[Containments][2]
activityId=
formfactor=2
immutability=1
lastScreen=0
location=4
plugin=org.kde.panel
wallpaperplugin=org.kde.image

[Containments][2][Applets][3]
immutability=1
plugin=org.kde.plasma.kickoff

[Containments][2][Applets][3][Configuration][General]
icon=/usr/share/hisn/logo.svg
EOF
done

# Ensure KDE system-level defaults also set Hisn logo and BreezeDark
mkdir -p "$ROOTFS/etc/xdg"
cat > "$ROOTFS/etc/xdg/kcm-about-distrorc" <<'EOF'
[General]
LogoPath=/usr/share/hisn/logo.svg
Website=https://github.com/pauk0x/hisn-os
EOF

chroot "$ROOTFS" chown -R hisn:hisn /home/hisn

# Enable SDDM, NetworkManager, and systemd-resolved
chroot "$ROOTFS" systemctl enable sddm NetworkManager systemd-resolved || true

chroot "$ROOTFS" apt-get clean
rm -f "$ROOTFS/usr/bin/qemu-x86_64-static"

# 7. Build compressed filesystem and GRUB bootloader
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
  linux /casper/vmlinuz boot=casper username=hisn hostname=hisn-os quiet splash ---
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
