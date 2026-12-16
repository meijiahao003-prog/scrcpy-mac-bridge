#!/bin/zsh -f
# Shared release signer. Never reuse a phone pairing key for signing.
set -euo pipefail
umask 077
(( $# == 3 )) || { echo '用法 build-android.zsh SDK目录 新建输出目录 tunnel或notifications' >&2; exit 2; }
case "$3" in
  tunnel) api=29; name=Yuehan ;;
  notifications) api=28; name=Yuehan-Notifications ;;
  *) exit 2 ;;
esac
src=${0:A:h:h}
android="$src/android/$3"
sdk=${1:A}
out=${2:A}
bt="$sdk/tools/android-15"
jar="$sdk/platforms/android-35/android.jar"
export JAVA_HOME="$sdk/java/Contents/Home"
export PATH="$JAVA_HOME/bin:/usr/bin:/bin"
signing="$HOME/Library/Application Support/local.scrcpy.mirror.release-signing"
[[ ! -e "$out" ]] || { echo '请选择新目录' >&2; exit 2; }
mkdir -p "$out/classes" "$out/dex" "$out/gen"
if [[ ! -e "$signing" ]]; then
  mkdir -p "${signing:h}"
  mkdir -m 700 "$signing"
  /usr/bin/openssl rand -hex 32 > "$signing/sign.pass"
  keytool -genkeypair -keystore "$signing/release.p12" -storetype PKCS12 -storepass:file "$signing/sign.pass" -alias release -keyalg RSA -keysize 3072 -validity 10950 -dname 'CN=Riyao Yuehan Release' -noprompt
fi
[[ -O "$signing" && ! -L "$signing" && "$(/usr/bin/stat -f %Lp "$signing")" == 700 ]] || exit 2
for secret in "$signing/release.p12" "$signing/sign.pass"; do
  [[ -O "$secret" && -s "$secret" && ! -L "$secret" && "$(/usr/bin/stat -f %Lp "$secret")" == 600 ]] || { echo '请核对原发行签名和文件权限。' >&2; exit 2; }
done
"$bt/aapt2" compile --dir "$android/res" -o "$out/res.zip"
"$bt/aapt2" link --manifest "$android/AndroidManifest.xml" -I "$jar" --java "$out/gen" -o "$out/unsigned.apk" "$out/res.zip"
javac -proc:none -encoding UTF-8 --release 8 -cp "$jar" -d "$out/classes" "$android"/*.java "$src/android/common/PairStore.java" "$out"/gen/**/R.java
java -cp "$bt/lib/d8.jar" com.android.tools.r8.D8 --min-api "$api" --lib "$jar" --output "$out/dex" "$out"/classes/**/*.class
(cd "$out/dex" && /usr/bin/zip -q -X -0 "$out/unsigned.apk" classes.dex)
"$bt/zipalign" -f -p 4 "$out/unsigned.apk" "$out/aligned.apk"
"$bt/apksigner" sign --v4-signing-enabled false --ks "$signing/release.p12" --ks-key-alias release --ks-pass "file:$signing/sign.pass" --out "$out/$name.apk" "$out/aligned.apk"
"$bt/apksigner" verify --verbose "$out/$name.apk"
"$bt/aapt" dump permissions "$out/$name.apk"
