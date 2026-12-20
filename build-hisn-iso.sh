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
for tool in debootstrap qemu-x86_64-static mksquashfs grub-mkrescue xorriso dpkg-deb; do require "$tool"; done

REUSE_ROOTFS="${HISN_REUSE_ROOTFS:-0}"
if [[ "$REUSE_ROOTFS" == "1" && -x "$ROOTFS/usr/bin/apt-get" ]]; then
  rm -rf "$ISODIR" "$OUT"
else
  rm -rf "$WORK" "$OUT"
  mkdir -p "$ROOTFS"
fi
mkdir -p "$ISODIR/casper" "$ISODIR/boot/grub"

# 1. Create Ubuntu 24.04 (noble) amd64 root filesystem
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

# 2. Configure Ubuntu repositories and install full kernel, casper, KDE Plasma (kubuntu-desktop && chroot "$ROOTFS" apt-get purge -y libreoffice* thunderbird* elisa* kpat* kmahjongg* kmines* ksudoku* && chroot "$ROOTFS" apt-get autoremove -y), and standard drivers
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
cat > "$ROOTFS/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main universe restricted multiverse
deb $MIRROR $SUITE-updates main universe restricted multiverse
deb http://archive.ubuntu.com/ubuntu $SUITE-security main universe restricted multiverse
EOF

chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y \
  linux-image-generic initramfs-tools casper systemd-sysv sudo \
  kubuntu-desktop && chroot "$ROOTFS" apt-get purge -y libreoffice* thunderbird* elisa* kpat* kmahjongg* kmines* ksudoku* && chroot "$ROOTFS" apt-get autoremove -y virtualbox-guest-x11 virtualbox-guest-utils \
  mesa-utils vulkan-tools grub-pc-bin grub-efi-amd64-bin mtools dosfstools \
  calamares curl gnupg ca-certificates python3-pil \
  flatpak plasma-discover-backend-flatpak

# Install Brave Browser from the official Brave APT repository
chroot "$ROOTFS" curl -fsSLo /usr/share/keyrings/brave-browser-archive-keyring.gpg \
  https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg
cat > "$ROOTFS/etc/apt/sources.list.d/brave-browser-release.list" <<'EOF'
deb [signed-by=/usr/share/keyrings/brave-browser-archive-keyring.gpg] https://brave-browser-apt-release.s3.brave.com/ stable main
EOF
chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y brave-browser

# Ensure Brave runs reliably in both virtual machines and real hardware
if [[ -f "$ROOTFS/usr/share/applications/brave-browser.desktop" ]]; then
  if ! grep -q -- '--no-sandbox' "$ROOTFS/usr/share/applications/brave-browser.desktop"; then
    sed -i 's|^Exec=/usr/bin/brave-browser-stable|Exec=/usr/bin/brave-browser-stable --no-sandbox|g' "$ROOTFS/usr/share/applications/brave-browser.desktop"
    sed -i 's|^Exec=/usr/bin/brave-browser|Exec=/usr/bin/brave-browser --no-sandbox|g' "$ROOTFS/usr/share/applications/brave-browser.desktop"
  fi
fi

# Set Brave as the default system web browser
if chroot "$ROOTFS" test -x /usr/bin/brave-browser-stable; then
  chroot "$ROOTFS" update-alternatives --set x-www-browser /usr/bin/brave-browser-stable || true
  chroot "$ROOTFS" update-alternatives --set gnome-www-browser /usr/bin/brave-browser-stable || true
elif chroot "$ROOTFS" test -x /usr/bin/brave-browser; then
  chroot "$ROOTFS" update-alternatives --set x-www-browser /usr/bin/brave-browser || true
  chroot "$ROOTFS" update-alternatives --set gnome-www-browser /usr/bin/brave-browser || true
fi

# Configure Flathub repository so Discover works with the full library
chroot "$ROOTFS" flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo || true

# Build and install official hisn-os-branding .deb package (identity, repo, NetworkManager tuning)
DEB_OUT_DIR="${WORK}/deb"
mkdir -p "$DEB_OUT_DIR"
bash "$ROOT/packaging/hisn-os-branding/build.sh" "$DEB_OUT_DIR"
cp "$DEB_OUT_DIR"/hisn-os-branding_*.deb "$ROOTFS/tmp/"
chroot "$ROOTFS" dpkg -i --force-overwrite /tmp/hisn-os-branding_*.deb || chroot "$ROOTFS" apt-get install -f -y
rm -f "$ROOTFS/tmp"/hisn-os-branding_*.deb

# 3. Generate Hisn OS logo icon and 1920x1080 wallpaper from assets/hisn-logo-3d.png
install -d \
  "$ROOTFS/usr/share/hisn" \
  "$ROOTFS/usr/share/pixmaps" \
  "$ROOTFS/usr/share/icons/hicolor/256x256/apps" \
  "$ROOTFS/usr/share/wallpapers/HisnOS/contents/images"

install -m 0644 "$ROOT/assets/hisn-logo-3d.png" "$ROOTFS/usr/share/hisn/hisn-logo-3d-raw.png"

chroot "$ROOTFS" python3 - <<'PY'
import math
from PIL import Image, ImageDraw, ImageFilter

RAW_LOGO = "/usr/share/hisn/hisn-logo-3d-raw.png"
OUT_ICON = "/usr/share/hisn/hisn-logo-3d.png"
OUT_WALL = "/usr/share/wallpapers/HisnOS/contents/images/1920x1080.png"

logo_raw = Image.open(RAW_LOGO).convert("RGBA")
w, h = logo_raw.size

# Sample background color from image corners
corners = [
    logo_raw.getpixel((4, 4)),
    logo_raw.getpixel((w - 5, 4)),
    logo_raw.getpixel((4, h - 5)),
    logo_raw.getpixel((w - 5, h - 5)),
]
bg_r = sum(c[0] for c in corners) / 4.0
bg_g = sum(c[1] for c in corners) / 4.0
bg_b = sum(c[2] for c in corners) / 4.0

# Smoothly remove the dark background around the 3D logo
px = logo_raw.load()
min_dist, max_dist = 18.0, 58.0
for y in range(h):
    for x in range(w):
        r, g, b, a = px[x, y]
        dist = math.sqrt((r - bg_r) ** 2 + (g - bg_g) ** 2 + (b - bg_b) ** 2)
        if dist <= min_dist:
            px[x, y] = (r, g, b, 0)
        elif dist < max_dist:
            alpha = int(a * (dist - min_dist) / (max_dist - min_dist))
            px[x, y] = (r, g, b, alpha)

bbox = logo_raw.getbbox()
logo_clean = logo_raw.crop(bbox) if bbox else logo_raw

# Square transparent icon (256x256) for Start Menu and About this System
icon_size = 256
icon_canvas = Image.new("RGBA", (icon_size, icon_size), (0, 0, 0, 0))
icon_thumb = logo_clean.copy()
icon_thumb.thumbnail((224, 224), Image.Resampling.LANCZOS)
icon_canvas.paste(
    icon_thumb,
    ((icon_size - icon_thumb.width) // 2, (icon_size - icon_thumb.height) // 2),
    icon_thumb,
)
icon_canvas.save(OUT_ICON, "PNG")
icon_canvas.save("/usr/share/pixmaps/hisn-os.png", "PNG")
icon_canvas.save("/usr/share/icons/hicolor/256x256/apps/hisn-os.png", "PNG")

# Build 1920x1080 smooth midnight-navy gradient wallpaper with centered logo
W, H = 1920, 1080
wall = Image.new("RGBA", (W, H))
wall_px = wall.load()

cx, cy = W * 0.5, H * 0.46
max_r = math.sqrt(cx ** 2 + cy ** 2)
for y in range(H):
    ty = y / float(H - 1)
    for x in range(W):
        dx = x - cx
        dy = (y - cy) * 1.15
        d = min(1.0, math.sqrt(dx * dx + dy * dy) / max_r)
        r = int(20 * (1.0 - d) + 7 * d + 4 * (1.0 - ty))
        g = int(27 * (1.0 - d) + 10 * d + 3 * (1.0 - ty))
        b = int(52 * (1.0 - d) + 18 * d + 8 * (1.0 - ty))
        wall_px[x, y] = (min(255, r), min(255, g), min(255, b), 255)

glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
gd = ImageDraw.Draw(glow)
gd.ellipse((W // 2 - 220, H // 2 - 220, W // 2 + 220, H // 2 + 220), fill=(98, 72, 210, 52))
glow = glow.filter(ImageFilter.GaussianBlur(radius=110))
wall = Image.alpha_composite(wall, glow)

wall_logo = logo_clean.copy()
wall_logo.thumbnail((240, 240), Image.Resampling.LANCZOS)
lx = (W - wall_logo.width) // 2
ly = (H - wall_logo.height) // 2 - 12

shadow_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
shadow_mask = wall_logo.split()[3]
shadow_fill = Image.new("RGBA", wall_logo.size, (0, 0, 0, 120))
shadow_layer.paste(shadow_fill, (lx, ly + 10), shadow_mask)
shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(radius=18))
wall = Image.alpha_composite(wall, shadow_layer)

wall.paste(wall_logo, (lx, ly), wall_logo)
wall.convert("RGB").save(OUT_WALL, "PNG", optimize=True)
PY
rm -f "$ROOTFS/usr/share/hisn/hisn-logo-3d-raw.png"

cat > "$ROOTFS/usr/share/wallpapers/HisnOS/metadata.json" <<'EOF'
{
    "KPlugin": {
        "Authors": [
            {
                "Name": "Hisn OS"
            }
        ],
        "Id": "HisnOS",
        "License": "MIT",
        "Name": "Hisn OS"
    }
}
EOF

chroot "$ROOTFS" gtk-update-icon-cache -f /usr/share/icons/hicolor 2>/dev/null || true

# 4. System Identity: Hisn OS name & hostname only
echo "hisn-os" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<'EOF'
127.0.0.1 localhost
127.0.1.1 hisn-os
::1       localhost ip6-localhost ip6-loopback
EOF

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

mkdir -p "$ROOTFS/etc/xdg"
cat > "$ROOTFS/etc/xdg/kcm-about-distrorc" <<'EOF'
[General]
LogoPath=/usr/share/hisn/hisn-logo-3d.png
Website=https://github.com/pauk0x/hisn-os
EOF

# 5. Live user, SDDM autologin & wallpaper (keeping all KDE Plasma performance defaults intact)
chroot "$ROOTFS" useradd -m -s /bin/bash hisn || true
chroot "$ROOTFS" usermod -aG audio,video,render,plugdev,sudo,netdev hisn || true
chroot "$ROOTFS" passwd -d hisn

if [[ ! -e "$ROOTFS/usr/share/xsessions/plasmax11.desktop" && -e "$ROOTFS/usr/share/xsessions/plasma.desktop" ]]; then
  ln -s plasma.desktop "$ROOTFS/usr/share/xsessions/plasmax11.desktop"
fi

mkdir -p "$ROOTFS/etc/sddm.conf.d"
cat > "$ROOTFS/etc/sddm.conf.d/autologin.conf" <<'EOF'
[Autologin]
User=hisn
Session=plasmax11.desktop
Relogin=false
EOF

cat > "$ROOTFS/etc/sddm.conf.d/theme.conf" <<'EOF'
[Theme]
Current=breeze
EOF

# Set SDDM login wallpaper on Breeze (and Kubuntu theme if present)
for sddm_theme in breeze kubuntu; do
  if [[ -d "$ROOTFS/usr/share/sddm/themes/$sddm_theme" ]]; then
    cat > "$ROOTFS/usr/share/sddm/themes/$sddm_theme/theme.conf.user" <<'EOF'
[General]
background=/usr/share/wallpapers/HisnOS/contents/images/1920x1080.png
type=image
EOF
  fi
done

# Minimal Plasma first-run update script: only sets wallpaper and Start Menu icon
mkdir -p "$ROOTFS/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates"
cat > "$ROOTFS/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/01-hisn-branding.js" <<'EOF'
var wallpaperPath = "file:///usr/share/wallpapers/HisnOS/contents/images/1920x1080.png";
var iconPath = "/usr/share/hisn/hisn-logo-3d.png";

var allDesktops = desktops();
for (var i = 0; i < allDesktops.length; i++) {
    var d = allDesktops[i];
    d.wallpaperPlugin = "org.kde.image";
    d.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    d.writeConfig("Image", wallpaperPath);
    d.writeConfig("FillMode", 2);
}

var allPanels = panels();
for (var p = 0; p < allPanels.length; p++) {
    var widgets = allPanels[p].widgets("org.kde.plasma.kickoff");
    for (var w = 0; w < widgets.length; w++) {
        widgets[w].currentConfigGroup = ["General"];
        widgets[w].writeConfig("icon", iconPath);
    }
}
EOF

# Default browser & lock screen wallpaper only for /etc/skel and live user hisn
for cfg_dir in "$ROOTFS/etc/skel/.config" "$ROOTFS/home/hisn/.config"; do
  mkdir -p "$cfg_dir"

  cat > "$cfg_dir/kscreenlockerrc" <<'EOF'
[Greeter][Wallpaper][org.kde.image][General]
Image=file:///usr/share/wallpapers/HisnOS/contents/images/1920x1080.png
EOF

  cat > "$cfg_dir/mimeapps.list" <<'EOF'
[Default Applications]
text/html=brave-browser.desktop
x-scheme-handler/http=brave-browser.desktop
x-scheme-handler/https=brave-browser.desktop
x-scheme-handler/about=brave-browser.desktop
x-scheme-handler/unknown=brave-browser.desktop
EOF
done

# Desktop shortcuts for live user hisn (Installer + Brave with --no-sandbox)
mkdir -p "$ROOTFS/home/hisn/Desktop"

cat > "$ROOTFS/home/hisn/Desktop/install-hisn.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Version=1.0
Name=Install Hisn OS
Name[ar]=تثبيت نظام حصن (Hisn OS)
Comment=Install Hisn OS permanently to your computer
Comment[ar]=تثبيت نظام Hisn OS بشكل دائم على جهازك
Exec=pkexec calamares
Icon=hisn-os
Terminal=false
Categories=System;Settings;
StartupNotify=true
EOF
chmod 0755 "$ROOTFS/home/hisn/Desktop/install-hisn.desktop"

cat > "$ROOTFS/home/hisn/Desktop/brave-browser.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Version=1.0
Name=Brave Web Browser
Comment=Access the Internet with Brave
Exec=/usr/bin/brave-browser-stable --no-sandbox %U
Icon=brave-browser
Terminal=false
Categories=Network;WebBrowser;
MimeType=text/html;text/xml;application/xhtml_xml;x-scheme-handler/http;x-scheme-handler/https;
StartupNotify=true
EOF
chmod 0755 "$ROOTFS/home/hisn/Desktop/brave-browser.desktop"

chroot "$ROOTFS" chown -R hisn:hisn /home/hisn

# Enable NetworkManager, systemd-resolved, and SDDM
chroot "$ROOTFS" systemctl enable sddm NetworkManager systemd-resolved || true

chroot "$ROOTFS" apt-get clean
rm -f "$ROOTFS/usr/bin/qemu-x86_64-static"

# 6. Build compressed filesystem and GRUB bootloader
cleanup
trap - EXIT
rm -rf "$ROOTFS/usr/share/doc"/* "$ROOTFS/usr/share/man"/* "$ROOTFS/var/lib/apt/lists"/* "$ROOTFS/var/cache/apt/archives"/* "$ROOTFS/tmp"/*
mksquashfs "$ROOTFS" "$ISODIR/casper/filesystem.squashfs" -comp xz -b 1M -noappend
printf '%s' "$(du -sx --block-size=1 "$ROOTFS" | cut -f1)" > "$ISODIR/casper/filesystem.size"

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

grub-mkrescue -V "HISN_OS" -o "$OUT" "$ISODIR" >/dev/null
printf 'Created dual-boot (BIOS + UEFI) ISO: %s\n' "$OUT"
file "$OUT"
