#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p .build
MACOSX_DEPLOYMENT_TARGET=14.0 CGO_CFLAGS="-O2 -g -mmacosx-version-min=14.0" \
    CGO_ENABLED=1 go build -trimpath -buildmode=c-archive -o .build/libblantcore.a ./backend/cmd/blantcore
