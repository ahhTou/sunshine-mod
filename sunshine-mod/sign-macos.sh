#!/bin/sh
# 给 SunshineMod.app 签名：sign-macos.sh <App 路径>
# 默认用本机长期自签名证书，系统按「Bundle ID + 证书」认应用，换版本不用重新授权录屏和辅助功能。
# ad-hoc 签名按代码哈希认，每次构建都会变。SUNSHINE_MOD_CODESIGN_IDENTITY 可指定别的证书（- 为 ad-hoc）。
set -eu
APP="$1"
DEFAULT_IDENTITY="ahhTou Local Code Signing"
IDENTITY="${SUNSHINE_MOD_CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"$DEFAULT_IDENTITY\""; then
    IDENTITY="$DEFAULT_IDENTITY"
  else
    IDENTITY=-
    echo "警告：没有证书「$DEFAULT_IDENTITY」，改用 ad-hoc 签名；换版本后要重新授权录屏和辅助功能。" >&2
  fi
fi
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
codesign -d -r- "$APP" 2>&1 | grep '^designated' || true
