#!/bin/zsh -f
# Build the four public assets in a fresh directory. Never package a development checkout.
set -euo pipefail
umask 077
(( $# == 2 )) || { echo '用法 release.zsh SDK目录 新建输出目录' >&2; exit 2; }
scripts=${0:A:h}
sdk=${1:A}
out=${2:A}
[[ ! -e "$out" ]] || { echo '目标已存在，请选新目录' >&2; exit 2; }
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$scripts/../macos/Info.plist")
stage=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/riyao-release.XXXXXXXX")
trap '/bin/rm -rf -- "$stage"' EXIT
export COPYFILE_DISABLE=1
"$scripts/build-secure.zsh" "$sdk" "$stage/secure"
"$scripts/build-phone.zsh" "$sdk" "$stage/phone"
export JAVA_HOME="$sdk/java/Contents/Home"
bt="$sdk/tools/android-15"
certDigest() { "$bt/apksigner" verify --print-certs "$1" | /usr/bin/awk '/certificate SHA-256 digest:/ {print $NF}'; }
tunnel="$stage/secure/Yuehan.apk"
notice="$stage/phone/Yuehan-Notifications.apk"
fingerprint=$(certDigest "$tunnel")
[[ ${#fingerprint} == 64 && "$fingerprint" == "$(certDigest "$notice")" ]]
for apk in "$tunnel" "$notice"; do
  "$bt/aapt" dump badging "$apk" > "$apk.badging"
  /usr/bin/grep -q "versionName='$version'" "$apk.badging"
done
[[ $(/usr/bin/grep -c '^launchable-activity:' "$tunnel.badging") == 1 ]]
if /usr/bin/grep -qE '^launchable-activity:|android.permission.INTERNET' "$notice.badging"; then exit 1; fi
"$scripts/build.zsh" "$tunnel" "$notice" "$stage/mac"
mkdir "$stage/volume" "$stage/artifacts"
mv "$stage/mac/日曜.app" "$stage/volume/"
ln -s /Applications "$stage/volume/Applications"
cp -X "$scripts/../LICENSE" "$stage/volume/LICENSE.txt"
cat > "$stage/volume/安装说明.txt" <<'GUIDE'
日曜与月涵  ·  首次使用

1. 把「日曜」拖到 Applications，然后从应用程序打开。此版未经过 Apple 公证，请先核实来源和校验值。
2. 点击「下载并校验」准备官方 scrcpy 工具，或选择本地的 scrcpy-macos-aarch64-v5.1.tar.gz。
3. 将两端连到同一可信 Wi-Fi。只用数据线接一部自己的手机，开启 USB 调试，解锁后确认 Mac 授权。
4. 点击「安装并配对」，按手机提示确认。日曜将安装月涵和月涵通知，手机桌面只显示月涵。
5. 在手机打开月涵，点击「启动加密连接」。在 Mac 点击「继续连接」。需要提醒时再授权月涵通知。
6. 无线模式会开放手机的传统 ADB 5555 端口。仅在可信私网使用，确认加密连接后再拔线。离开前选「退出日曜并关闭无线调试」。

适用于 Apple Silicon Mac 及具备 APK 安装和调试能力的鸿蒙 4.2.0 系列或 Android 10 及以上手机。若已在使用自签版，请勿覆盖或卸载。

安装与安全说明
https://github.com/meijiahao003-prog/scrcpy-mac-bridge/blob/v1.10.0/docs/INSTALL.md
GUIDE
chmod 755 "$stage/volume"
chmod 644 "$stage/volume/"*.txt
dmg="Riyao-$version-arm64.dmg"
cd "$stage/artifacts"
cp "$tunnel" "Yuehan-$version.apk"
cp "$notice" "Yuehan-Notifications-$version.apk"
/usr/bin/hdiutil create -quiet -fs HFS+ -volname "日曜 $version" -format UDZO -srcfolder "$stage/volume" "$dmg"
/usr/bin/hdiutil verify "$dmg" -quiet
/usr/bin/shasum -a 256 "$dmg" *.apk > SHA256SUMS.txt
/usr/bin/shasum -a 256 -c SHA256SUMS.txt
mkdir -p "${out:h}"
mv "$stage/artifacts" "$out"
echo "发行文件已生成于 $out"
