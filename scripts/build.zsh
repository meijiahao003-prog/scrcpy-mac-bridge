#!/bin/zsh -f
set -euo pipefail
umask 077
if (( $# != 4 )); then
    echo '用法：build.zsh 官方压缩包 手机序列号 网关MAC 构建目录' >&2
    exit 1
fi
src="${0:A:h:h}/macos"
archive=${1:A}
out=${4:A}
app="$out/日曜.app"
[[ ! -e "$app" ]] || { echo '目标 app 已存在，请指定新的构建目录。' >&2; exit 1; }
hash256() { /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}'; }
expected=7b7a3323ab4936bcfee60b4312c58406a8367339f528f5d3a0b871798a8eaa26
[[ "$(hash256 < "$archive")" == "$expected" ]] || { echo '压缩包校验失败' >&2; exit 2; }
[[ -n "$2" && -n "$3" ]] || exit 2
mkdir -p "$out"
tmp=$(/usr/bin/mktemp -d "$out/stage.XXXXXX")
/usr/bin/tar -xzf "$archive" -C "$tmp" --strip-components 1
mac="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$mac" "$res"
/bin/cp "$src/Info.plist" "$app/Contents/Info.plist"
printf '%s' "$2" | hash256 > "$res/Phone.sha256"
printf '%s' "${3:l}" | hash256 > "$res/Router.sha256"
/bin/cp "$tmp"/{adb,scrcpy} "$mac/"
/bin/cp "$tmp"/{scrcpy-server,disconnected.png,LICENSE,scrcpy.1} "$res/"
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
/bin/cp "$ic/icon_128x128@2x.png" "$res/scrcpy.png"
export CLANG_MODULE_CACHE_PATH="$out/ModuleCache"
/usr/bin/xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$out/ModuleCache" -O -o "$mac/Mirror" "$src/main.swift" "$src/VideoQuality.swift" "$src/MirrorKeyboard.swift" "$src/SecurePipe.swift" "$src/SecureLink.swift" "$src/Trust.swift" "$src/DeviceState.swift" "$src/Recovery.swift" "$src/UnlockPanel.swift" "$src/NotificationHub.swift" "$src/NotificationRelay.swift"
if /usr/bin/xattr -p com.apple.FinderInfo "$app" >/dev/null 2>&1; then
  /usr/bin/xattr -d com.apple.FinderInfo "$app"
fi
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict --verbose=2 "$app"
for f in scrcpy adb; do cmp "$mac/$f" "$tmp/$f"; done
cmp "$res/scrcpy-server" "$tmp/scrcpy-server"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
echo "$app"
