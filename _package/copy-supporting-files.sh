#!/bin/bash
cd ~/dev/rustic-tsr-prism

PKG_SUPPORTING_FILES_PATH=_package/tsr_prism/usr/local/etc/tsr-prism
PKG_SUPPORTING_SCRIPT_FILES_PATH=_package/tsr_prism/usr/local/etc/tsr-prism/_scripts

echo "Copying supporting files to ${PKG_SUPPORTING_FILES_PATH} and scripts to ${PKG_SUPPORTING_SCRIPT_FILES_PATH}"
## Copying scripts needed for TSR
TSR_SCRIPTS=(
".bash_aliases"
"ffmpeg-muxer.sh"
"ffmpeg-streamer.sh"
"ffmpeg-streamer-with-ad-space.sh"
"filter-complex.txt"
"convert-img-to-vid.sh"
"convert-pdf-to-img.sh"
"systemd-daemon-reload.sh"
"determine-v4l2-type.sh"
"enable-start-service.sh"
"restart-rtmp-service.sh"
"stop-rtmp-service.sh"
"remove-rtmp-service.sh")

for script in "${TSR_SCRIPTS[@]}"; do
    cp "_scripts/${script}" "${PKG_SUPPORTING_SCRIPT_FILES_PATH}/${script}"
done


## Copying and setting config file to default values
cp ./config.toml $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^installed = true/installed = false/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^cert = .*/cert = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^client_name = .*/client_name = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^location_name = .*/location_name = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^name = .*/name = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^sn = .*/sn = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^url = .*/url = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml

cp ./.env $PKG_SUPPORTING_FILES_PATH/.env
sed -i "s/^ENV=dev/ENV=prod/" $PKG_SUPPORTING_FILES_PATH/.env
sed -i "s/^HTTP_ONLY=true/HTTP_ONLY=false/" $PKG_SUPPORTING_FILES_PATH/.env