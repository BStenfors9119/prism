#!/bin/bash

echo "Post-Install for TSR Prism..."
DATA_DIR="/usr/lib/tsr-prism/_data"
STREAMS_DATA_DIR="/usr/lib/tsr-prism/_data/streams"
ADS_DATA_DIR="/usr/lib/tsr-prism/_data/ads"
UPLOADS_DATA_DIR="/usr/lib/tsr-prism/_data/uploads"

## Check if ffmpeg has been downloaded and built
#if [ ! -d "/usr/local/bin/ffmpeg" ]; then
#    echo "FFmpeg not found in /usr/local/bin/ffmpeg. Please run the FFmpeg build script first."
#    sudo bash /usr/lib/tsr-prism/_tooling/download-build-ffmpeg-fedora-42.sh
#fi


if [ ! -d "$DATA_DIR" ]; then
    echo "Creating data directory: $DATA_DIR"
    mkdir -p "$DATA_DIR"
    mkdir -p "$STREAMS_DATA_DIR"
    mkdir -p "$ADS_DATA_DIR"
    mkdir -p "$UPLOADS_DATA_DIR"
    chmod 755 "$DATA_DIR"
else
    echo "Data directory already exists: $DATA_DIR"
    if [ ! -d "$STREAMS_DATA_DIR" ]; then
        echo "Creating streams data directory: $STREAMS_DATA_DIR"
        mkdir -p "$STREAMS_DATA_DIR"
        chmod 755 "$STREAMS_DATA_DIR"
    else
        echo "Streams data directory already exists: $STREAMS_DATA_DIR"
    fi
    if [ ! -d "$ADS_DATA_DIR" ]; then
        echo "Creating ads data directory: $ADS_DATA_DIR"
        mkdir -p "$ADS_DATA_DIR"
        chmod 755 "$ADS_DATA_DIR"
    else
        echo "Ads data directory already exists: $ADS_DATA_DIR"
    fi
    if [ ! -d "$UPLOADS_DATA_DIR" ]; then
        echo "Creating uploads data directory: $UPLOADS_DATA_DIR"
        mkdir -p "$UPLOADS_DATA_DIR"
        chmod 755 "$UPLOADS_DATA_DIR"
    else
        echo "Uploads data directory already exists: $UPLOADS_DATA_DIR"
    fi
fi

#if [ -f "/etc/systemd/system/tsr-prism.service" ]; then
#    SERVICE_STATUS=$(systemctl is-active tsr-prism.service)
#    if [ "$SERVICE_STATUS" == "active" ]; then
#        echo "TSR Prism service is already running."
#        sudo systemctl stop tsr-prism.service
#        sudo systemctl start tsr-prism.service
#    else
#        echo "TSR Prism service is not running, but the service file exists."
#        sudo systemctl enable tsr-prism.service
#        sudo systemctl start tsr-prism.service
#    fi
#    echo "Systemd service file already exists, skipping creation."
#fi

#cp /usr/lib/tsr-prism/_scripts/.bash_aliases /home/tsradmin/
#chmod 644 /home/tsradmin/.bash_aliases


#echo "Adding .bash_aliases to .bashrc"
#SEARCH_STRING="~/.bash_aliases"
#FILE_PATH="/home/tsradmin/.bashrc"
#MATCH_COUNT=$(grep -c "$SEARCH_STRING" "$FILE_PATH")
#
#if [ "$MATCH_COUNT" -gt 0 ]; then
#  echo "Content found $MATCH_COUNT time(s) in $FILE_PATH."
#else
#  echo "Bash aliases not found in $FILE_PATH."
#    # Append the lines
#    cat << 'EOF' >> /home/tsradmin/.bashrc
#
#if [ -f ~/.bash_aliases ]; then
#    . ~/.bash_aliases
#fi
#EOF
#fi

#source /home/tsradmin/.bashrc

echo "Post-Install for TSR Prism completed successfully."

