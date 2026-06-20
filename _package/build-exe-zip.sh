#!/bin/bash

BUILD=$1
BUILD_TYPE=$2
PRISM_WIN_IOT_IP=$3

if [ -z "$BUILD_TYPE" ]; then
  BUILD_TYPE="debug"
fi
# Build the executable and zip it up for distribution
set -e

# Statically link the MSVC C runtime (libcmt /MT) into core.exe / beam-manager.exe
# so they run on a fresh Windows box with NO Visual C++ redistributable installed.
# Without this the dynamic build needs vcruntime140*.dll and the loader kills the
# process before main() with STATUS_DLL_NOT_FOUND (exit code 0xC0000135 / -1073741515).
# NOTE: verify it took effect with `dumpbin /dependents core.exe` on a Windows box —
# vcruntime140.dll should NOT be listed. If cargo-xwin overrides this, fall back to
# shipping vcruntime140.dll + vcruntime140_1.dll + msvcp140.dll in _deps/.
export RUSTFLAGS="${RUSTFLAGS:+$RUSTFLAGS }-C target-feature=+crt-static"

# Build the executable
if [ "$BUILD" == "y" ]; then
  if [ "$BUILD_TYPE" == "debug" ]; then
      echo "Building debug version..."
      OPUS_NO_PKG_CONFIG=1 OPUS_STATIC=1 cargo xwin build --target x86_64-pc-windows-msvc
    elif [ "$BUILD_TYPE" == "release" ]; then
      echo "Building release version..."
      OPUS_NO_PKG_CONFIG=1 OPUS_STATIC=1 cargo xwin build --target x86_64-pc-windows-msvc --release
    fi
fi

WIN_RELEASE_DIR=_package/exe/release

## resetting the release directory
rm -rf $WIN_RELEASE_DIR/*

mkdir -p $WIN_RELEASE_DIR/_data/uploads
mkdir -p $WIN_RELEASE_DIR/_scripts/
mkdir -p $WIN_RELEASE_DIR/ffmpeg


cp target/x86_64-pc-windows-msvc/$BUILD_TYPE/core.exe $WIN_RELEASE_DIR/
cp target/x86_64-pc-windows-msvc/$BUILD_TYPE/beam-manager.exe $WIN_RELEASE_DIR/
cp core/README.md $WIN_RELEASE_DIR/
cp core/config.toml $WIN_RELEASE_DIR/           # or your config file
cp -r core/_data/uploads/*.* $WIN_RELEASE_DIR/_data/uploads/   # if you have uploads
cp -r core/_scripts/ps/*.* $WIN_RELEASE_DIR/_scripts/   # if you have scripts
cp -r core/ads $WIN_RELEASE_DIR/ads    # if you have ads
cp -r core/_tooling/win_ffmpeg/ffmpeg-8.0.1-essentials_build/bin $WIN_RELEASE_DIR/ffmpeg/bin/   # if you have ffmpeg
cp core/.env $WIN_RELEASE_DIR/                # if you have environment variables
cp _deps/*.* $WIN_RELEASE_DIR/                # if you have dependencies like DLLs, exes, etc


## reset all properties in config.toml
sed -i "s/^installed = true/installed = false/" $WIN_RELEASE_DIR/config.toml
sed -i "s/^cert = .*/cert = \"\"/" $WIN_RELEASE_DIR/config.toml
sed -i "s/^client_name = .*/client_name = \"\"/" $WIN_RELEASE_DIR/config.toml
sed -i "s/^location_name = .*/location_name = \"\"/" $WIN_RELEASE_DIR/config.toml
sed -i "s/^name = .*/name = \"\"/" $WIN_RELEASE_DIR/config.toml
sed -i "s/^sn = .*/sn = \"\"/" $WIN_RELEASE_DIR/config.toml
sed -i "s/^url = .*/url = \"\"/" $WIN_RELEASE_DIR/config.toml

cd $WIN_RELEASE_DIR
zip -r tsr-prism-$BUILD_TYPE.zip .

if [ -z "$PRISM_WIN_IOT_IP" ]; then
  echo "PRISM_WIN_IOT_IP is not set. Skipping file transfer."
else
  echo "Transferring tsr-prism-$BUILD_TYPE.zip to TSR Prism Windows IoT device at $PRISM_WIN_IOT_IP..."
  sshpass -p 'Zoipdrazz324?' scp tsr-prism-$BUILD_TYPE.zip "TSR Prism"@$PRISM_WIN_IOT_IP:C:/temp
fi
