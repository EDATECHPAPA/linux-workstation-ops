#!/usr/bin/env bash
# Reference installer for SiliconForge Studio Linux x86_64 prebuilt release (no sudo required)
set -euo pipefail

VER="${1:-0.25.0}"
TAR="SiliconForge-${VER}-linux-x86_64.tar.gz"
URL_BASE="https://github.com/jianshengchuanchaun/SiliconForge/releases/download/v${VER}"
WORKDIR="${HOME}/tools/SiliconForge-release"

mkdir -p "$WORKDIR" "${HOME}/.local/bin" "${HOME}/.local/share/applications"
cd "$WORKDIR"

echo "Downloading SiliconForge v${VER}..."
curl -fL --retry 2 -o "$TAR" "${URL_BASE}/${TAR}"
curl -fL --retry 2 -o "${TAR}.sha256" "${URL_BASE}/${TAR}.sha256"

EXPECTED="$(awk '{print $1}' "${TAR}.sha256")"
ACTUAL="$(sha256sum "$TAR" | awk '{print $1}')"
if [ "$EXPECTED" != "$ACTUAL" ]; then
  echo "SHA-256 mismatch! Expected=$EXPECTED Actual=$ACTUAL" >&2
  exit 1
fi
echo "SHA-256 verified."

tar -xzf "$TAR"
BIN_DIR="$(dirname "$(find "$WORKDIR" -maxdepth 3 -type f -name 'siliconforge' | head -n 1)")"

for bin in siliconforge siliconforge-viewer rtl2gds rtl2gds-backend; do
  if [ -f "$BIN_DIR/$bin" ]; then
    chmod +x "$BIN_DIR/$bin"
    ln -sf "$BIN_DIR/$bin" "${HOME}/.local/bin/$bin"
  fi
done

cat << DESK_EOF > "${HOME}/.local/share/applications/siliconforge-viewer.desktop"
[Desktop Entry]
Type=Application
Name=SiliconForge Studio
Comment=Digital backend, GDS layout editor and verification studio
Exec=${HOME}/.local/bin/siliconforge-viewer %F
Path=${BIN_DIR}
Terminal=false
Categories=Development;Science;Electronics;
StartupNotify=true
DESK_EOF

update-desktop-database "${HOME}/.local/share/applications" 2>/dev/null || true
echo "Installed SiliconForge v${VER} to ${BIN_DIR} and linked to ~/.local/bin."
