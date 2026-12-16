#!/bin/zsh -f
set -euo pipefail
umask 077
base="$HOME/Library/Application Support/local.scrcpy.mirror.wifi"
mkdir -p "$base"
key="$base/link-client.pem"
cert="$base/link-client.der"
if [[ ! -e "$key" && ! -e "$cert" ]]; then
    /usr/bin/openssl ecparam -name prime256v1 -genkey -noout -out "$key"
    /usr/bin/openssl req -x509 -new -sha256 -days 1825 -key "$key" -subj '/CN=Local Mirror Client' -outform DER -out "$cert"
fi
[[ -s "$key" && -s "$cert" ]]
/usr/bin/openssl x509 -in "$cert" -inform DER -noout -checkend 0 >/dev/null
pub=$(/usr/bin/openssl x509 -in "$cert" -inform DER -noout -pubkey)
[[ "$pub" == "$(/usr/bin/openssl ec -in "$key" -pubout 2>/dev/null)" ]]
/usr/bin/shasum -a 256 "$cert" | /usr/bin/cut -c 1-64
