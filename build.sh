#!/usr/bin/env bash
# 编译 iOS 17+ 非越狱注入版 太阳汉化.dylib
# 用法: ./build.sh ["iPhone Developer: Your Name (TEAMID)"]
set -euo pipefail
cd "$(dirname "$0")"

CERT="${1:-}"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
OUT="太阳汉化.dylib"

echo "==> iOS SDK: $SDK"
xcrun -sdk iphoneos clang \
  -arch arm64 \
  -miphoneos-version-min=15.0 \
  -dynamiclib \
  -fobjc-arc \
  -isysroot "$SDK" \
  -framework UIKit \
  -framework Foundation \
  -framework Network \
  -framework WebKit \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework Vision \
  -framework Metal \
  -framework OpenGLES \
  -o "$OUT" \
  src/*.m

if [ -n "$CERT" ]; then
  echo "==> 签名: $CERT"
  codesign --force --sign "$CERT" --timestamp=none "$OUT"
fi

echo "==> 产物: $(pwd)/$OUT"
codesign -dv "$OUT" 2>&1 | head -n 4 || true
