#!/bin/zsh -f
# Provision only the hash of the verified phone certificate. Do not replace a trust record.
set -euo pipefail
umask 077
src=${0:A:h}
(( $# == 2 )) || { echo '用法 ./enroll-usb.zsh 已安装的投屏程序.app 已安装的加密助手.apk' >&2; exit 1; }
app=${1:A}
apk=${2:A}
adb="$app/Contents/MacOS/adb"
base="$HOME/Library/Application Support/local.scrcpy.mirror.wifi"
serial=$("$adb" -d get-serialno)
hash=$(printf '%s' "$serial" | /usr/bin/shasum -a 256 | /usr/bin/cut -c1-64)
[[ -n "$serial" && "$hash" == "$(cat "$app/Contents/Resources/Phone.sha256")" ]]
[[ "$("$adb" -d shell getprop ro.serialno)" == "$serial" ]]
filehash=$(/usr/bin/shasum -a 256 "$apk" | /usr/bin/cut -c1-64)
devicehash=$("$adb" -s "$serial" shell 'p=$(pm path --user 0 local.scrcpy.secure | head -1 | cut -d: -f2); if [ -f "$p" ]; then sha256sum "$p" | cut -c 1-64; fi')
[[ "$filehash" == "$devicehash" ]]
pin=$("$adb" -s "$serial" shell am broadcast --user 0 -a local.scrcpy.secure.PIN -n local.scrcpy.secure/.IdentityReceiver | /usr/bin/sed -nE 's/.*result=-1, data="([0-9a-f]{64})".*/\1/p')
[[ ${#pin} == 64 && -s "$base/link-client.der" && -s "$base/link-client.pem" ]]
if [[ -e "$base/link-phone.sha256" ]]; then
    [[ "$(cat "$base/link-phone.sha256")" == "$pin" ]] || { echo "已绑定证书发生变化，未覆盖原有信任记录。" >&2; exit 2; }
else
    set -o noclobber
    printf '%s\n' "$pin" > "$base/link-phone.sha256"
fi
echo "手机证书已绑定。"
