#!/bin/zsh -f
set -euo pipefail
umask 077
(( $# == 3 )) || { echo '用法 build.zsh 月涵.apk 月涵通知.apk 构建目录' >&2; exit 2; }
src="${0:A:h:h}/macos"
out=${3:A}
app="$out/日曜.app"
[[ ! -e "$app" && -s "$1" && -s "$2" ]] || exit 2
mkdir -p "$out"
tmp=$(/usr/bin/mktemp -d "$out/stage.XXXXXX")
mac="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$mac" "$res"
/bin/cp -X "$src/Info.plist" "$app/Contents/Info.plist"
/bin/cp -X "$1" "$res/Yuehan.apk"
/bin/cp -X "$2" "$res/Yuehan-Notifications.apk"
/bin/cp -X "$src/../LICENSE" "$res/LICENSE"
ic="$tmp/Sun.iconset"
mkdir "$ic"
for n in 16 32 128 256 512; do
  for s in 1 2; do
    suffix=''
    if [[ $s = 2 ]]; then suffix='@2x'; fi
    /usr/bin/sips -z $((s*n)) $((s*n)) "$src/assets/Sun.png" --out "$ic/icon_${n}x${n}${suffix}.png" >/dev/null
  done
done
/usr/bin/iconutil -c icns "$ic" -o "$res/Sun.icns"
/bin/cp -X "$ic/icon_128x128@2x.png" "$res/scrcpy.png"
export CLANG_MODULE_CACHE_PATH="$out/ModuleCache"
/usr/bin/xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$out/ModuleCache" -O -Xfrontend -no-serialize-debugging-options -file-prefix-map "$src=macos" -o "$mac/Mirror" "$src"/*.swift
/usr/bin/strip -x "$mac/Mirror"
/bin/chmod -R u+rwX,go+rX "$app"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict --deep "$app"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
echo "$app"
