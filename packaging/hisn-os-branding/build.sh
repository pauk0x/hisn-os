#!/usr/bin/env bash
set -Eeuo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${PKG_DIR}/../.." && pwd)"
OUT_DIR="${1:-${REPO_ROOT}/build-deb}"
VERSION="1.0.0"
PKG_NAME="hisn-os-branding_${VERSION}_all"
STAGE_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

mkdir -p "$OUT_DIR" "$STAGE_DIR/$PKG_NAME"

# Copy package skeleton (excluding build.sh)
cp -a "$PKG_DIR/DEBIAN" "$STAGE_DIR/$PKG_NAME/"
cp -a "$PKG_DIR/etc" "$STAGE_DIR/$PKG_NAME/"
cp -a "$PKG_DIR/usr" "$STAGE_DIR/$PKG_NAME/"

# Ensure official logo and wallpaper directories exist with assets/hisn-logo-3d.png
mkdir -p \
  "$STAGE_DIR/$PKG_NAME/usr/share/wallpapers/HisnOS/contents/images" \
  "$STAGE_DIR/$PKG_NAME/usr/share/pixmaps" \
  "$STAGE_DIR/$PKG_NAME/usr/share/hisn"

LOGO_SRC="${REPO_ROOT}/assets/hisn-logo-3d.png"
if [[ -f "$LOGO_SRC" ]]; then
  install -m 0644 "$LOGO_SRC" "$STAGE_DIR/$PKG_NAME/usr/share/wallpapers/HisnOS/hisn-logo-3d.png"
  install -m 0644 "$LOGO_SRC" "$STAGE_DIR/$PKG_NAME/usr/share/pixmaps/hisn-os.png"
  install -m 0644 "$LOGO_SRC" "$STAGE_DIR/$PKG_NAME/usr/share/pixmaps/hisn-logo-3d.png"
  install -m 0644 "$LOGO_SRC" "$STAGE_DIR/$PKG_NAME/usr/share/hisn/hisn-logo-3d.png"
fi

# Ensure strict Debian permissions
find "$STAGE_DIR/$PKG_NAME" -type d -exec chmod 0755 {} +
find "$STAGE_DIR/$PKG_NAME/etc" "$STAGE_DIR/$PKG_NAME/usr" -type f -exec chmod 0644 {} +
chmod 0644 "$STAGE_DIR/$PKG_NAME/DEBIAN/control"
chmod 0755 "$STAGE_DIR/$PKG_NAME/DEBIAN/postinst"

OUT_DEB="${OUT_DIR}/${PKG_NAME}.deb"
dpkg-deb --root-owner-group --build "$STAGE_DIR/$PKG_NAME" "$OUT_DEB"
echo "Built package: $OUT_DEB"
