#!/usr/bin/env bash

DEB_PKG=$1

echo $DEB_PKG
echo "getting tsr control file"
CONTROL_FILE="tsr_prism/DEBIAN/control"
echo "Prism $CONTROL_FILE"

echo $CONTROL_FILE
VER=$(grep 'Version:' $CONTROL_FILE | awk -F":" '{print$2}' | tr -d '[:space:]')


echo $VER
dpkg --build $DEB_PKG

mv ${DEB_PKG}.deb ${DEB_PKG}_${VER}_amd64.deb
bash ./repackage-without-zstd.sh ${DEB_PKG}_${VER}_amd64