#!/usr/bin/env bash
# Package an existing Flutter Linux x64 release. See app/README.md.
set -euo pipefail

app=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
bundle="$app/build/linux/x64/release/bundle"
dist="$app/build/distributions"
name=universal_file_transfer
desktop=com.jeerovan.universal_file_transfer
export ARCH=x86_64 VERSION=0.1.2
tool=${APPIMAGETOOL:-appimagetool}
runtime=${APPIMAGE_RUNTIME:?Set APPIMAGE_RUNTIME to the x86_64 type 2 runtime file}
output="$dist/GlobalSend-$VERSION-Linux-$ARCH.AppImage"

check_x64() {
    if ! LC_ALL=C readelf -h "$1" | grep -q 'Machine:.*X86-64'; then
        echo "Expected an x86-64 ELF binary at $1" >&2
        exit 1
    fi
}

check_type2() {
    check_x64 "$1"
    if [[ $(od -An -j8 -N3 -tx1 "$1" | tr -d '[:space:]') != 414902 ]]; then
        echo "Expected an AppImage type 2 runtime at $1" >&2
        exit 1
    fi
}

test -x "$bundle/$name"
test -f "$bundle/lib/libapp.so"
test -f "$bundle/lib/libflutter_linux_gtk.so"
test -f "$bundle/data/icudtl.dat"
test -f "$bundle/data/flutter_assets/NOTICES.Z"
check_type2 "$runtime"
for file in "$bundle/$name" "$bundle"/lib/*.so; do
    check_x64 "$file"
done

mkdir -p "$dist"
staging=$(mktemp -d "$dist/.appimage.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT
dir="$staging/GlobalSend.AppDir"
mkdir -p "$dir/usr/bin" "$dir/usr/share/applications" "$dir/usr/share/icons/hicolor/256x256/apps"
cp -a "$bundle/." "$dir/usr/bin/"
install -m 644 "$bundle/data/flutter_assets/assets/logo.png" "$dir/usr/share/icons/hicolor/256x256/apps/$desktop.png"
ln -s "usr/share/icons/hicolor/256x256/apps/$desktop.png" "$dir/$desktop.png"
ln -s "$desktop.png" "$dir/.DirIcon"
cat > "$dir/usr/share/applications/$desktop.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=GlobalSend
Comment=Transfer files directly between devices
Exec=$name
Icon=$desktop
Terminal=false
Categories=Network;FileTransfer;
StartupWMClass=$desktop
EOF
ln -s "usr/share/applications/$desktop.desktop" "$dir/$desktop.desktop"
desktop-file-validate "$dir/$desktop.desktop"
ln -s "usr/bin/$name" "$dir/AppRun"
# A private build host may have used umask 077. The image is mounted by
# the end user, so its directories and executables must be accessible.
chmod -R a+rX "$dir"

# appimagetool also rewrites the top-level desktop entry.
umask 022
# Pass a local runtime so packaging never fetches a different one.
"$tool" --runtime-file "$runtime" "$dir" "$staging/output.AppImage"
check_type2 "$staging/output.AppImage"
chmod 755 "$staging/output.AppImage"
mv -f -- "$staging/output.AppImage" "$output"
sha256sum "$output"
