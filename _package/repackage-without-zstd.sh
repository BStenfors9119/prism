#!/usr/bin/env bash

PACKAGE_NAME=$1
echo "Repackaging $PACKAGE_NAME"
echo "Copying package....$PACKAGE_NAME.deb"
#cp deb/$PACKAGE_NAME.deb ./$PACKAGE_NAME.deb
echo "Extracting package....$PACKAGE_NAME.deb"
ar x ./$PACKAGE_NAME.deb
zstd -d < control.tar.zst | xz > control.tar.xz
zstd -d < data.tar.zst | xz > data.tar.xz
echo "Repackaging....."
ar -m -c -a sdsd ${PACKAGE_NAME}_repackaged.deb debian-binary control.tar.xz data.tar.xz
echo "Renaming repackaged package....${PACKAGE_NAME}_repackaged.deb"
mv ./${PACKAGE_NAME}_repackaged.deb ./deb/$PACKAGE_NAME.deb
echo "Cleaning up...."
rm ./${PACKAGE_NAME}.deb
rm ./control.tar.*
rm ./data.tar.*
rm ./debian-binary
ls