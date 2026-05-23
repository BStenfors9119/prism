SERVER_IP=$1
SERVER_PORT=$2
VIDEO_INPUT=$3
QR_CODE=$4
MANUAL=$5
ZMQ_PORT=$6
MEDIA_TYPE=$7
ALSA_DEVICE=$8


LOG_LEVEL=quiet

# Function to determine V4L2 input format
get_v4l2_format() {
    local device="$1"
    local formats

    # Check if v4l2-ctl is installed
    if ! command -v v4l2-ctl >/dev/null 2>&1; then
        echo "Error: v4l2-ctl not found. Install v4l-utils (e.g., sudo apt install v4l-utils)." >&2
        exit 1
    fi

    # Get supported formats
    formats=$(v4l2-ctl -d "$device" --list-formats-ext 2>/dev/null)

    # Check for MJPG or YUYV
    if echo "$formats" | grep -q "'MJPG'"; then
        echo "mjpeg"
    elif echo "$formats" | grep -q "'YUYV'"; then
        echo "yuyv422"
    else
        echo "Error: No supported formats (MJPG or YUYV) found for $device." >&2
        exit 1
    fi
}

# Detect input format
INPUT_FORMAT=$(get_v4l2_format "$VIDEO_INPUT")

if [ "$MANUAL" = "true" ]; then
  SERVER_IP="10.24.3.24"
  SERVER_PORT="1063"
  VIDEO_INPUT="/dev/video0"
fi

echo "TSR PRISM: Streaming to rtmp://$SERVER_IP:$SERVER_PORT"
export PATH=$(echo $PATH | sed -E 's;:*$HOME/bin;;g')
export LIBVA_DRIVER_NAME=iHD


FFMPEG="/home/tsruser/ffmpeg/ffmpeg_build/bin/ffmpeg"
#FFMPEG="/home/tsruser/beta-ffmpeg-version/ffmpeg"

if [[ "$MEDIA_TYPE" == "1" ]]; then
  PIPE="/usr/lib/tsr-prism/_data/ads/ad_pipe_$SERVER_PORT.txt"
  QR_CODE_PATH="/usr/lib/tsr-prism/_data/uploads/$QR_CODE"
  # Check if the pipe exists
  if [ -p "$PIPE" ]; then
    echo "Pipe exists, removing it..."
    rm -f "$PIPE"
  fi

  # Get OS name
  OS_NAME=$(grep -oP '(?<=^ID=).+' /etc/os-release | tr -d '"')

  # Create the pipe
  echo "Creating a new pipe..."

  # Set up pipe based on OS
  if [[ "$OS_NAME" = "linuxmint" || "$OS_NAME" == "debian" ]]; then
    echo "Running on Linux Mint - using named pipe"
    mkfifo $PIPE
    echo "Starting..." > $PIPE &
  elif [ "$OS_NAME" = "fedora" ]; then
    echo "Running on Fedora - using file descriptor"
#    mkfifo $PIPE
#    exec 3<>$PIPE
#    echo "Starting..." >&3
  else
    echo "Unsupported OS: $OS_NAME - defaulting to named pipe"
    mkfifo $PIPE
    echo "Starting..." > $PIPE &
  fi

  echo "Pipe ready at $PIPE"
  echo 'TSR Prism' > $PIPE &
  echo "Adding QR code overlay from $QR_CODE"
  echo "Starting media stick streaming process... on $VIDEO_INPUT and sending to rtmp://$SERVER_IP:$SERVER_PORT/live/beam"
  echo "Detected HDMI capture card - using v4l2 format"
  "$FFMPEG" -loglevel quiet \
          -re \
          -rtbufsize 10M \
          -f v4l2 \
          -input_format $INPUT_FORMAT \
          -video_size 1920x1080 \
          -framerate 30 \
          -i $VIDEO_INPUT \
          -i $QR_CODE_PATH \
          -f alsa -i $ALSA_DEVICE \
          -vaapi_device /dev/dri/renderD128 \
          -filter_complex "[0:v][1:v]overlay=10:10:[ov];[ov]scale=1920:1080,drawbox=y=(ih-h):h=110:w=iw:color=black@0.5:t=fill,drawtext=textfile=$PIPE:fontcolor=white:fontsize=75:y=(h-line_h)+20:x=w-mod(max(t-2.5\,0)*(w+tw)/30\,(w+tw)):shadowx=2:shadowy=2:reload=1,format=nv12,zmq=bind_address=tcp\\\://127.0.0.1\\\:$ZMQ_PORT,hwupload=derive_device=vaapi[inputs]" \
          -map "[inputs]" -map 2:a \
          -c:v h264_vaapi -qp 20 \
          -b:v 8M -maxrate 10M -bufsize 14M -g 60 -bf 2 -threads 4 \
          -profile:v high \
          -c:a aac -b:a 64k -ar 22050 -flags +global_header \
          -f flv rtmp://$SERVER_IP:$SERVER_PORT/live/beam
#"$FFMPEG" -loglevel quiet \
#        -re \
#        -rtbufsize 50M \
#        -f v4l2 \
#        -input_format mjpeg \
#        -video_size 1920x1080 \
#        -framerate 30 \
#        -thread_queue_size 8192 \
#        -use_wallclock_as_timestamps 1 \
#        -i $VIDEO_INPUT \
#        -thread_queue_size 8192 \
#        -i $QR_CODE_PATH \
#        -f alsa -thread_queue_size 8192 \
#        -use_wallclock_as_timestamps 1 \
#        -i $ALSA_DEVICE \
#        -filter_complex "[0:v][1:v]overlay=10:10:[ov];[ov]scale=1920:1080,drawbox=y=(ih-h):h=110:w=iw:color=black@0.5:t=fill,drawtext=textfile=$PIPE:fontcolor=white:fontsize=75:y=(h-line_h)+20:x=w-mod(max(t-2.5\,0)*(w+tw)/30\,(w+tw)):shadowx=2:shadowy=2:reload=1,format=yuv420p,zmq=bind_address=tcp\\\://127.0.0.1\\\:$ZMQ_PORT[inputs];[2:a]aresample=async=1:min_comp=0.001:max_soft_comp=0.1[aout]" \
#        -map "[inputs]" -map "[aout]" \
#        -c:v libx264 -preset ultrafast -tune zerolatency \
#        -b:v 6M -maxrate 7M -bufsize 14M -g 20 -bf 0 -threads 0 \
#        -c:a aac -b:a 64k -ar 22050 -flags +global_header \
#        -fflags +genpts \
#        -f flv rtmp://$SERVER_IP:$SERVER_PORT/live/beam
#    "$FFMPEG" -loglevel debug \
#        -re \
#        -rtbufsize 10M \
#        -f v4l2 \
#        -input_format yuyv422 \
#        -video_size 1920x1080 \
#        -framerate 30 \
#        -i "$VIDEO_INPUT" \
#        -vaapi_device /dev/dri/renderD128 \
#        -c:v h264_vaapi -qp 20 \
#        -b:v 6M -maxrate 7M -bufsize 14M -g 60 -bf 2 -threads 4 \
#        -profile:v high \
#        -f flv rtmp://$SERVER_IP:$SERVER_PORT/live/beam
else
  echo "Starting media file streaming process... on $VIDEO_INPUT and sending to rtmp://$SERVER_IP:$SERVER_PORT/live/beam"
  # shellcheck disable=SC2076
  if [[ "$VIDEO_INPUT" =~ .png ]]; then
#    echo "Input is a PNG file, using image2 format $VIDEO_INPUT"
    JPG_OUTPUT="${VIDEO_INPUT%.png}.jpg"

    # Convert PNG to JPEG using ImageMagick
    convert "$VIDEO_INPUT" -colorspace RGB "$JPG_OUTPUT"

    "$FFMPEG" -loglevel quiet \
          -re -y \
          -f image2 \
          -loop 1 \
          -i "$VIDEO_INPUT" \
          -c:v libx264 -r 30 -s 1280x720 -b:v 3000k -minrate 3000k -maxrate 3000k \
          -bufsize 6000k -g 30 -keyint_min 30 -pix_fmt yuv420p -preset ultrafast -tune stillimage \
          -flvflags no_duration_filesize \
          -f flv rtmp://$SERVER_IP:$SERVER_PORT/live/beam
  else
    "$FFMPEG" -loglevel quiet \
              -re -y \
              -stream_loop -1 \
              -i "$VIDEO_INPUT" \
              -c:v libx264 -r 30 -s 1280x720 -b:v 3000k -minrate 3000k -maxrate 3000k \
              -bufsize 6000k -g 30 -keyint_min 30 -pix_fmt yuv420p -preset ultrafast \
              -c:a aac -b:a 128k \
              -flvflags no_duration_filesize \
              -f flv rtmp://$SERVER_IP:$SERVER_PORT/live/beam
  fi
fi