#!/bin/zsh -f
# Run on a fresh local build only. Inspect the packaged bits without launching the app.
set -euo pipefail
(( $# == 2 )) || { echo '用法 verify-release.zsh SDK目录 发行文件目录' >&2; exit 2; }
sdk=${1:A}
out=${2:A}
src=${0:A:h:h}
export JAVA_HOME="$sdk/java/Contents/Home"
bt="$sdk/tools/android-15"
v=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$src/macos/Info.plist")
cd "$out"
dmg="Riyao-$v-arm64.dmg"
a="Yuehan-$v.apk"
b="Yuehan-Notifications-$v.apk"
files=(*(DN))
[[ ${#files} == 4 && -f "$dmg" && -f "$a" && -f "$b" && -f SHA256SUMS.txt ]]
/usr/bin/shasum -a 256 "$dmg" "$a" "$b" | cmp - SHA256SUMS.txt
/usr/bin/hdiutil verify -quiet "$dmg"
mount=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/mirror-verify.XXXXXXXX")
/usr/bin/hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$dmg"
trap '/usr/bin/hdiutil detach -quiet "$mount" && rmdir "$mount"' EXIT
app="$mount/日曜.app"
[[ "$(readlink "$mount/Applications")" == /Applications ]]
/usr/bin/codesign --verify --strict --deep "$app"
cmp "$app/Contents/Info.plist" "$src/macos/Info.plist"
cmp "$app/Contents/Resources/LICENSE" "$src/LICENSE"
cmp "$app/Contents/Resources/Yuehan.apk" "$a"
cmp "$app/Contents/Resources/Yuehan-Notifications.apk" "$b"
[[ "$(/usr/bin/lipo -archs "$app/Contents/MacOS/Mirror")" == arm64 ]]
getCert() { "$bt/apksigner" verify --print-certs "$1" | /usr/bin/awk '/certificate SHA-256 digest:/ {print $NF}'; }
cert=$(getCert "$a")
[[ ${#cert} == 64 && "$cert" == "$(getCert "$b")" ]]
/usr/bin/python3 "$src/scripts/verify-package.py" "$mount" "$bt/aapt" "$a" "$b"
echo 'DMG, signatures, APKs, permissions and file inventories verified.'
