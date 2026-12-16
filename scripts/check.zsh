#!/bin/zsh -f
# Offline checks. No real phone, pairing files, signing keys or network required.
set -euo pipefail
cd "${0:A:h:h}"
scratch="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/mirror-check.XXXXXXXX")"
trap '/bin/rm -rf -- "$scratch"' EXIT
for f in scripts/*.zsh; do /bin/zsh -n "$f"; done
/usr/bin/plutil -lint macos/Info.plist
opts=(-swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$scratch/cache")
/usr/bin/xcrun swiftc "${opts[@]}" -typecheck macos/*.swift
/usr/bin/xcrun swiftc "${opts[@]}" -typecheck macos/Trust.swift macos/Runtime.swift macos/SecurePipe.swift tests/tls/main.swift
/usr/bin/xcrun swiftc "${opts[@]}" macos/Trust.swift macos/Enrollment.swift tests/enrollment/main.swift -o "$scratch/enrollment"
"$scratch/enrollment"
/usr/bin/xcrun swiftc "${opts[@]}" macos/DeviceState.swift macos/Recovery.swift tests/main.swift -o "$scratch/states"
"$scratch/states"
/usr/bin/xcrun swiftc "${opts[@]}" macos/VideoQuality.swift macos/MirrorKeyboard.swift tests/menus/main.swift -o "$scratch/menus"
"$scratch/menus"
