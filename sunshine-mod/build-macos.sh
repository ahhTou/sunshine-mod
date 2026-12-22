#!/bin/sh
# 只构建独立 SunshineMod.app，不触碰正在运行的远控服务。
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD_DIR="${SUNSHINE_MOD_BUILD_DIR:-cmake-build-sunshine-mod}"
git submodule update --init --depth 1 third-party/build-deps third-party/lizardbyte-common \
  third-party/libdisplaydevice third-party/libvirtualhid third-party/moonlight-common-c \
  third-party/Simple-Web-Server third-party/TPCircularBuffer
git -C third-party/moonlight-common-c submodule update --init --depth 1 enet nanors
BRANCH=sunshine-mod BUILD_VERSION=0.1.0 cmake -S . -B "$BUILD_DIR" -G Ninja \
  -DCMAKE_DISABLE_FIND_PACKAGE_Boost=ON \
  -DBUILD_DOCS=OFF -DBUILD_TESTS=OFF -DSUNSHINE_ENABLE_TRAY=OFF -DCMAKE_BUILD_TYPE=Release \
  -DOPENSSL_ROOT_DIR="$(brew --prefix openssl)" \
  -DSUNSHINE_PUBLISHER_NAME=ahhTou -DSUNSHINE_PUBLISHER_WEBSITE=https://ahhtou.wang \
  -DSUNSHINE_PUBLISHER_ISSUE_URL=https://github.com/ahhTou/sunshine-mod/issues "$@"
cmake --build "$BUILD_DIR" --target web-ui
cmake --build "$BUILD_DIR" --target sunshine -j "${SUNSHINE_MOD_BUILD_JOBS:-4}"
sunshine-mod/sign-macos.sh "$BUILD_DIR/SunshineMod.app"
printf '已构建：%s/SunshineMod.app\n' "$BUILD_DIR"
