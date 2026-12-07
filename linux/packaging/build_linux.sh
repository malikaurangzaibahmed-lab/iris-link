#!/usr/bin/env bash
set -euo pipefail

# IRIS Link Linux Release Builder & Tarball Packager
# Run on Linux (Ubuntu/Debian/Fedora/Arch or WSL2 Linux with Flutter SDK installed).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$PROJECT_DIR"

echo "==> Checking Linux build dependencies..."
for cmd in flutter clang++ cmake ninja pkg-config; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: Required build tool '$cmd' not found on PATH." >&2
    echo "On Ubuntu/Debian: sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev g++" >&2
    exit 1
  fi
done

if ! pkg-config --exists gtk+-3.0; then
  echo "ERROR: GTK+ 3 development headers (gtk+-3.0) not found." >&2
  echo "On Ubuntu/Debian: sudo apt-get install -y libgtk-3-dev" >&2
  exit 1
fi

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64) TARGET_ARCH="x64" ;;
  aarch64|arm64) TARGET_ARCH="arm64" ;;
  *) TARGET_ARCH="$ARCH" ;;
esac

echo "==> Resolving Flutter dependencies..."
flutter pub get

echo "==> Running static analysis & tests..."
flutter analyze --no-fatal-infos
flutter test

echo "==> Building IRIS Link Linux Release ($TARGET_ARCH)..."
flutter build linux --release

BUNDLE_DIR="build/linux/$TARGET_ARCH/release/bundle"
if [ ! -d "$BUNDLE_DIR" ]; then
  echo "ERROR: Expected bundle directory not found at $BUNDLE_DIR" >&2
  exit 1
fi

DIST_DIR="build/linux/dist"
STAGE_NAME="iris-link-linux-$TARGET_ARCH"
STAGE_DIR="$DIST_DIR/$STAGE_NAME"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"

cp -a "$BUNDLE_DIR/." "$STAGE_DIR/"
cp "$PROJECT_DIR/linux/packaging/com.irislink.iris_link.desktop" "$STAGE_DIR/"
if [ -f "$PROJECT_DIR/linux/packaging/iris_link.png" ]; then
  cp "$PROJECT_DIR/linux/packaging/iris_link.png" "$STAGE_DIR/com.irislink.iris_link.png"
fi

cat > "$STAGE_DIR/install.sh" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${HOME}/.local/share/iris-link"
BIN_DIR="${HOME}/.local/bin"
APPS_DIR="${HOME}/.local/share/applications"
ICONS_DIR="${HOME}/.local/share/icons/hicolor/256x256/apps"

mkdir -p "$PREFIX" "$BIN_DIR" "$APPS_DIR" "$ICONS_DIR"
rm -rf "${PREFIX:?}/"*
cp -a "$APP_DIR/." "$PREFIX/"
ln -sf "$PREFIX/iris_link" "$BIN_DIR/iris_link"
sed "s|^Exec=.*|Exec=$PREFIX/iris_link %F|" \
  "$APP_DIR/com.irislink.iris_link.desktop" > "$APPS_DIR/com.irislink.iris_link.desktop"
if [ -f "$APP_DIR/com.irislink.iris_link.png" ]; then
  cp "$APP_DIR/com.irislink.iris_link.png" "$ICONS_DIR/com.irislink.iris_link.png"
fi
chmod +x "$PREFIX/iris_link" "$APPS_DIR/com.irislink.iris_link.desktop"
echo "Installed IRIS Link to $PREFIX"
echo "Ensure $BIN_DIR is on PATH or launch IRIS Link from your desktop menu."
EOF
chmod +x "$STAGE_DIR/install.sh"

ARCHIVE_PATH="$DIST_DIR/$STAGE_NAME.tar.gz"
tar -C "$DIST_DIR" -czf "$ARCHIVE_PATH" "$STAGE_NAME"

echo ""
echo "Build complete:"
echo "  Executable bundle : $BUNDLE_DIR/iris_link"
echo "  Tarball package   : $ARCHIVE_PATH"
echo "  Runtime OCR note  : install tesseract-ocr (and optionally xclip/wl-clipboard, gnome-screenshot/grim+slurp, xdotool/wtype)"
