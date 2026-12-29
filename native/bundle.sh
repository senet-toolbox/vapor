#!/bin/sh
# Puts a Mac program into an .app. Run by addMacApp in build.zig:
#   bundle.sh <program> <Info.plist> <out, ending in .app> <icon, .icns or .png, or "">
#             [<name of a helper> <its program>]...
set -eu
program=$1 plist=$2 app=$3 icon=$4
shift 4

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$program" "$app/Contents/MacOS/"
cp "$plist" "$app/Contents/Info.plist"

# Signed for this Mac only ("ad hoc"): Apple's chips run nothing unsigned.
sign() {
    codesign --force --sign - "$1" 2>&1 | grep -v "replacing existing signature" >&2 || true
    codesign --verify --strict "$1"
}

# What is inside has to be signed before the app is.
while [ $# -gt 0 ]; do
    mkdir -p "$app/Contents/Helpers"
    cp "$2" "$app/Contents/Helpers/$1"
    sign "$app/Contents/Helpers/$1"
    shift 2
done

case $icon in
"") ;;
*.icns) cp "$icon" "$app/Contents/Resources/AppIcon.icns" ;;
*.png)
    set -- $(sips -g pixelWidth -g pixelHeight "$icon" | awk '/pixel/ { print $2 }')
    if [ "$1" != "$2" ] || [ "$1" -lt 1024 ]; then
        echo "addMacApp: the icon is $1 x $2 pixels; it has to be square, and 1024 or more" >&2
        exit 1
    fi
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    mkdir "$work/AppIcon.iconset"
    for size in 16 32 128 256 512; do
        sips -z $size $size "$icon" --out "$work/AppIcon.iconset/icon_${size}x$size.png" >/dev/null
        double=$((size * 2))
        sips -z $double $double "$icon" --out "$work/AppIcon.iconset/icon_${size}x$size@2x.png" >/dev/null
    done
    iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$work/AppIcon.iconset"
    ;;
*)
    echo "addMacApp: the icon has to be a .png or an .icns: $icon" >&2
    exit 1
    ;;
esac

sign "$app"
