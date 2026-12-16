#!/bin/zsh -f
set -euo pipefail
umask 077
src=${0:A:h}
android="${src:h}/android/notifications"
if (( $# != 2 )); then echo '构建需要工具目录与新的输出目录。' >&2; exit 2; fi
sdk=${1:A}
out=${2:A}
bt="$sdk/tools/android-15"
jar="$sdk/platforms/android-35/android.jar"
export JAVA_HOME="$sdk/java/Contents/Home"
export PATH="$JAVA_HOME/bin:$PATH"
secrets="$HOME/Library/Application Support/local.scrcpy.mirror.wifi"
[[ ! -e "$out" ]] || { echo "请选择尚不存在的输出目录" >&2; exit 2; }
mkdir -p "$out/classes" "$out/dex" "$out/gen" "$secrets"
/usr/bin/xcrun swiftc -module-cache-path "${out:h}/ModuleCache" "$src/Pair.swift" -o "$out/pair"
"$out/pair" "$secrets" > "$out/MacIdentity.java"
if [[ ! -e "$secrets/helper.p12" ]]; then
  if [[ ! -e "$secrets/sign.pass" ]]; then /usr/bin/openssl rand -hex 28 > "$secrets/sign.pass"; fi
  keytool -genkeypair -keystore "$secrets/helper.p12" -storetype PKCS12 -storepass:file "$secrets/sign.pass" -alias mirror -keyalg RSA -keysize 3072 -validity 9125 -dname 'CN=Local Phone Notifications' -noprompt
fi
"$bt/aapt2" compile --dir "$android/res" -o "$out/res.zip"
"$bt/aapt2" link --manifest "$android/AndroidManifest.xml" -I "$jar" --java "$out/gen" -o "$out/unsigned.apk" "$out/res.zip"
javac -proc:none -encoding UTF-8 --release 8 -cp "$jar" -d "$out/classes" "$android"/*.java "$out/MacIdentity.java" "$out"/gen/**/R.java
java -cp "$bt/lib/d8.jar" com.android.tools.r8.D8 --min-api 28 --lib "$jar" --output "$out/dex" "$out"/classes/**/*.class
(cd "$out/dex" && /usr/bin/zip -q -0 "$out/unsigned.apk" classes.dex)
"$bt/zipalign" -f -p 4 "$out/unsigned.apk" "$out/aligned.apk"
"$bt/apksigner" sign --ks "$secrets/helper.p12" --ks-key-alias mirror --ks-pass "file:$secrets/sign.pass" --out "$out/helper.apk" "$out/aligned.apk"
"$bt/apksigner" verify --verbose "$out/helper.apk"
"$bt/aapt" dump permissions "$out/helper.apk"
/usr/bin/shasum -a 256 "$out/helper.apk"
