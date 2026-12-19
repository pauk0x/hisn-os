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

# 3. Configure Ubuntu repositories and install kernel + casper + full KDE Plasma desktop
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
cat > "$ROOTFS/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main universe restricted multiverse
deb $MIRROR $SUITE-updates main universe restricted multiverse
deb http://archive.ubuntu.com/ubuntu $SUITE-security main universe restricted multiverse
EOF

chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y --no-install-recommends \
  linux-image-generic initramfs-tools casper systemd-sysv sudo \
  kde-standard kwin-x11 kwin-wayland plasma-desktop plasma-workspace systemsettings sddm \
  plasma-nm plasma-pa powerdevil upower \
  dolphin konsole ark gwenview kate vlc \
  plasma-discover plasma-discover-backend-flatpak flatpak \
  papirus-icon-theme curl gnupg ca-certificates \
  libwayland-client0 libwayland-cursor0 libwayland-egl1 \
  libgl1 libgl1-mesa-dri libglx-mesa0 libegl1 mesa-vulkan-drivers \
  libfontconfig1 libfreetype6 libx11-6 libxkbcommon0 \
  network-manager systemd-resolved calamares \
  dbus-x11 plymouth plymouth-themes fonts-dejavu xz-utils \
  python3-pil

# Install libgl1-mesa-glx on suites where the transitional package still exists
if chroot "$ROOTFS" apt-cache show libgl1-mesa-glx >/dev/null 2>&1; then
  chroot "$ROOTFS" apt-get install -y --no-install-recommends libgl1-mesa-glx || true
fi

# Install Brave Browser from the official Brave APT repository
chroot "$ROOTFS" curl -fsSLo /usr/share/keyrings/brave-browser-archive-keyring.gpg \
  https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg
cat > "$ROOTFS/etc/apt/sources.list.d/brave-browser-release.list" <<'EOF'
deb [signed-by=/usr/share/keyrings/brave-browser-archive-keyring.gpg] https://brave-browser-apt-release.s3.brave.com/ stable main
EOF
chroot "$ROOTFS" apt-get update
chroot "$ROOTFS" apt-get install -y --no-install-recommends brave-browser

# Configure Flathub repository so Discover works with the full library
chroot "$ROOTFS" flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo || true

# 4. Install compiled Rust GUI binaries, Hisn 3D logo, generated 1920x1080 wallpaper, and .desktop entries
install -d \
  "$ROOTFS/usr/bin" \
  "$ROOTFS/usr/share/hisn" \
  "$ROOTFS/usr/share/applications" \
  "$ROOTFS/usr/share/pixmaps" \
  "$ROOTFS/usr/share/icons/hicolor/256x256/apps" \
  "$ROOTFS/usr/share/icons/hicolor/scalable/apps" \
  "$ROOTFS/usr/share/wallpapers/HisnOS/contents/images" \
  "$ROOTFS/usr/share/plymouth/themes/hisn"

for bin in hisn-shell hisn-files hisn-runner hisn-store; do
  install -m 0755 "$ROOT/target/x86_64-unknown-linux-gnu/release/$bin" "$ROOTFS/usr/bin/$bin"
done

install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/hisn/logo.svg"
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/icons/hicolor/scalable/apps/hisn-os.svg"
install -m 0644 "$ROOT/assets/hisn-logo-3d.png" "$ROOTFS/usr/share/hisn/hisn-logo-3d-raw.png"
install -m 0644 "$ROOT/assets/wallpaper.svg" "$ROOTFS/usr/share/hisn/wallpaper.svg"
install -m 0644 "$ROOT/packaging/plymouth/hisn.plymouth" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.plymouth"
install -m 0644 "$ROOT/packaging/plymouth/hisn.script" "$ROOTFS/usr/share/plymouth/themes/hisn/hisn.script"
install -m 0644 "$ROOT/assets/logo.svg" "$ROOTFS/usr/share/plymouth/themes/hisn/logo.svg"

# Generate transparent 3D logo icon and 1920x1080 navy/midnight gradient desktop wallpaper using python3-pil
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

# Crop tight around visible logo content with slight padding
bbox = logo_raw.getbbox()
if bbox:
    logo_clean = logo_raw.crop(bbox)
else:
    logo_clean = logo_raw

# Make square transparent icon (256x256) for Start Menu / System Settings / app icons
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

# Build 1920x1080 smooth navy / midnight-black gradient wallpaper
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
        # Smooth radial vignette from deep midnight navy to dark slate-black
        r = int(20 * (1.0 - d) + 7 * d + 4 * (1.0 - ty))
        g = int(27 * (1.0 - d) + 10 * d + 3 * (1.0 - ty))
        b = int(52 * (1.0 - d) + 18 * d + 8 * (1.0 - ty))
        wall_px[x, y] = (min(255, r), min(255, g), min(255, b), 255)

# Subtle ambient violet/indigo glow behind the centered logo
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
gd = ImageDraw.Draw(glow)
gd.ellipse((W // 2 - 220, H // 2 - 220, W // 2 + 220, H // 2 + 220), fill=(98, 72, 210, 52))
glow = glow.filter(ImageFilter.GaussianBlur(radius=110))
wall = Image.alpha_composite(wall, glow)

# Place centered 3D logo (~240x240)
wall_logo = logo_clean.copy()
wall_logo.thumbnail((240, 240), Image.Resampling.LANCZOS)
lx = (W - wall_logo.width) // 2
ly = (H - wall_logo.height) // 2 - 12

# Soft drop shadow under the logo so it sits naturally on the wallpaper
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

# Add KDE Plasma wallpaper metadata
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

# Create .desktop launchers for Rust apps with software GL fallback for broad VM/hardware support
cat > "$ROOTFS/usr/share/applications/hisn-shell.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Shell
Comment=Hisn OS dark glass shell
Exec=env LIBGL_ALWAYS_SOFTWARE=1 /usr/bin/hisn-shell
Icon=/usr/share/hisn/hisn-logo-3d.png
Terminal=false
Categories=System;Utility;
EOF

cat > "$ROOTFS/usr/share/applications/hisn-files.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Files
Comment=Hisn OS file manager
Exec=env LIBGL_ALWAYS_SOFTWARE=1 /usr/bin/hisn-files
Icon=/usr/share/hisn/hisn-logo-3d.png
Terminal=false
Categories=System;FileManager;
EOF

cat > "$ROOTFS/usr/share/applications/hisn-runner.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Runner
Comment=Hisn OS application launcher
Exec=env LIBGL_ALWAYS_SOFTWARE=1 /usr/bin/hisn-runner
Icon=/usr/share/hisn/hisn-logo-3d.png
Terminal=false
Categories=System;Utility;
EOF

cat > "$ROOTFS/usr/share/applications/hisn-store.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hisn Store
Comment=Hisn OS software center
Exec=env LIBGL_ALWAYS_SOFTWARE=1 /usr/bin/hisn-store
Icon=/usr/share/hisn/hisn-logo-3d.png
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

# 6. Configure user, SDDM autologin to plasmax11.desktop, NetworkManager, and KDE Plasma appearance
chroot "$ROOTFS" useradd -m -s /bin/bash hisn || true
chroot "$ROOTFS" usermod -aG audio,video,render,plugdev,sudo,netdev hisn || true
chroot "$ROOTFS" passwd -d hisn

# Ensure plasmax11.desktop exists as a valid X11 session entry on Ubuntu 24.04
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

# Override Breeze SDDM theme background with the generated Hisn OS wallpaper
if [[ -d "$ROOTFS/usr/share/sddm/themes/breeze" ]]; then
  cat > "$ROOTFS/usr/share/sddm/themes/breeze/theme.conf.user" <<'EOF'
[General]
background=/usr/share/wallpapers/HisnOS/contents/images/1920x1080.png
type=image
EOF
fi

# Enable NetworkManager to manage all network devices automatically
mkdir -p "$ROOTFS/etc/NetworkManager/conf.d"
cat > "$ROOTFS/etc/NetworkManager/conf.d/10-globally-managed-devices.conf" <<'EOF'
[keyfile]
unmanaged-devices=none
EOF

# System-level KDE Plasma defaults: BreezeDark, Papirus-Dark icons, Blur, rounded Breeze decorations, Hisn branding
mkdir -p "$ROOTFS/etc/xdg"
cat > "$ROOTFS/etc/xdg/kcm-about-distrorc" <<'EOF'
[General]
LogoPath=/usr/share/hisn/hisn-logo-3d.png
Website=https://github.com/pauk0x/hisn-os
EOF

cat > "$ROOTFS/etc/xdg/kdeglobals" <<'EOF'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark

[Icons]
Theme=Papirus-Dark

[KDE]
LookAndFeelPackage=org.kde.breezedark.desktop
EOF

cat > "$ROOTFS/etc/xdg/kwinrc" <<'EOF'
[Compositing]
Backend=OpenGL
Enabled=true
GLCore=false

[Plugins]
blurEnabled=true
contrastEnabled=true

[org.kde.kdecoration2]
library=org.kde.breeze
theme=Breeze
ButtonsOnLeft=MS
ButtonsOnRight=IAX
EOF

# First-run Plasma desktop script to build the floating translucent bottom panel and set wallpaper
mkdir -p "$ROOTFS/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates"
cat > "$ROOTFS/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/01-hisn-panel.js" <<'EOF'
var wallpaperPath = "file:///usr/share/wallpapers/HisnOS/contents/images/1920x1080.png";

// Apply Hisn OS wallpaper to all desktop activities
var allDesktops = desktops();
for (var i = 0; i < allDesktops.length; i++) {
    var d = allDesktops[i];
    d.wallpaperPlugin = "org.kde.image";
    d.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    d.writeConfig("Image", wallpaperPath);
    d.writeConfig("FillMode", 2);
}

// Replace existing panels with a clean floating bottom dock-style panel
var existingPanels = panels();
for (var p = 0; p < existingPanels.length; p++) {
    existingPanels[p].remove();
}

var panel = new Panel();
panel.location = "bottom";
panel.height = 48;
panel.floating = true;
panel.hiding = "none";

// 1. Start Menu (Kickoff) with Hisn OS 3D logo
var kickoff = panel.addWidget("org.kde.plasma.kickoff");
kickoff.currentConfigGroup = ["General"];
kickoff.writeConfig("icon", "/usr/share/hisn/hisn-logo-3d.png");
kickoff.writeConfig("favoritesPortedToKAstats", true);

// 2. Pinned application icons: Dolphin, Brave, Discover, Konsole
var tasks = panel.addWidget("org.kde.plasma.icontasks");
tasks.currentConfigGroup = ["General"];
tasks.writeConfig("launchers", [
    "applications:org.kde.dolphin.desktop",
    "applications:brave-browser.desktop",
    "applications:org.kde.discover.desktop",
    "applications:org.kde.konsole.desktop"
]);

// 3. Spacer pushing system tray and clock to the right
panel.addWidget("org.kde.plasma.panelspacer");

// 4. System Tray (Network, Volume, Battery)
var tray = panel.addWidget("org.kde.plasma.systemtray");
tray.currentConfigGroup = ["General"];
tray.writeConfig("extraItems", [
    "org.kde.plasma.networkmanagement",
    "org.kde.plasma.volume",
    "org.kde.plasma.battery",
    "org.kde.plasma.notifications"
]);
tray.writeConfig("knownItems", [
    "org.kde.plasma.networkmanagement",
    "org.kde.plasma.volume",
    "org.kde.plasma.battery",
    "org.kde.plasma.notifications"
]);

// 5. Clock & Date
var clock = panel.addWidget("org.kde.plasma.digitalclock");
clock.currentConfigGroup = ["Appearance"];
clock.writeConfig("showDate", true);
clock.writeConfig("dateDisplayFormat", "BesideTime");
EOF

# Default user configs for /etc/skel and live user hisn
for cfg_dir in "$ROOTFS/etc/skel/.config" "$ROOTFS/home/hisn/.config"; do
  mkdir -p "$cfg_dir"
  cp "$ROOTFS/etc/xdg/kdeglobals" "$cfg_dir/kdeglobals"
  cp "$ROOTFS/etc/xdg/kwinrc" "$cfg_dir/kwinrc"

  cat > "$cfg_dir/kscreenlockerrc" <<'EOF'
[Greeter][Wallpaper][org.kde.image][General]
Image=file:///usr/share/wallpapers/HisnOS/contents/images/1920x1080.png
EOF

  cat > "$cfg_dir/plasmashellrc" <<'EOF'
[PlasmaViews][Panel 2]
floating=1
panelVisibility=0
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
Image=file:///usr/share/wallpapers/HisnOS/contents/images/1920x1080.png
FillMode=2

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
icon=/usr/share/hisn/hisn-logo-3d.png

[Containments][2][Applets][4]
immutability=1
plugin=org.kde.plasma.icontasks

[Containments][2][Applets][4][Configuration][General]
launchers=applications:org.kde.dolphin.desktop,applications:brave-browser.desktop,applications:org.kde.discover.desktop,applications:org.kde.konsole.desktop

[Containments][2][Applets][5]
immutability=1
plugin=org.kde.plasma.panelspacer

[Containments][2][Applets][6]
immutability=1
plugin=org.kde.plasma.systemtray

[Containments][2][Applets][7]
immutability=1
plugin=org.kde.plasma.digitalclock

[Containments][2][Applets][7][Configuration][Appearance]
showDate=true
EOF
done

chroot "$ROOTFS" chown -R hisn:hisn /home/hisn

# Enable NetworkManager, systemd-resolved, and SDDM
chroot "$ROOTFS" systemctl enable NetworkManager systemd-resolved sddm || true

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
