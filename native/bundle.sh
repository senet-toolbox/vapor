#!/bin/sh
# Puts a Mac program into an .app. Run by addMacApp in build.zig:
#   bundle.sh <program> <Info.plist> <out, ending in .app> <icon, .icns or .png, or "">
#             <certificate to sign with, or "-"> [<name of a helper> <its program>]...
set -eu
program=$1 plist=$2 app=$3 icon=$4 certificate=$5
shift 5

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$program" "$app/Contents/MacOS/"
cp "$plist" "$app/Contents/Info.plist"

# With "-", signed for this Mac only ("ad hoc"): Apple's chips run nothing
# unsigned. With a certificate, as Apple asks of an app it is to approve: the
# time from its server, and the hardened runtime.
sign() {
    if [ "$certificate" = - ]; then set -- "$1"; else set -- "$1" --timestamp --options runtime; fi
    target=$1
    shift
    # Its own exit code: the linker signed the program too, so a check after
    # a signing that failed would pass.
    if ! said=$(codesign --force "$@" --sign "$certificate" "$target" 2>&1); then
        echo "$said" >&2
        echo "addMacApp: could not sign $(basename "$target")" >&2
        exit 1
    fi
    codesign --verify --strict "$target"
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
