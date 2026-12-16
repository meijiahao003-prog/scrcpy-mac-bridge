#!/bin/zsh -f
set -euo pipefail
exec "${0:A:h}/build-android.zsh" "$@" notifications
