## drawing text on the screen
## ,drawtext=textfile=/home/bstenfors/dev/rustic-tsr-prism/ads/ad.txt:fontcolor=white:fontsize=100:boxcolor=black:boxborderw=5:y=h-line_h-10:x=w-mod(max(t-2.5\,0)*(w+tw)/30\,(w+tw)):shadowx=2:shadowy=2:reload=1
RTMP_SERVER=$1

#export LIBVA_DRIVER_NAME=iHD

echo "Starting ffmpeg muxer with RTMP server: $RTMP_SERVER"
## Pi Zero 2 W
#ffmpeg -loglevel debug \
#-nostdin \
#-i $RTMP_SERVER/live/beam \
#-codec:v mpeg2video \
#-vf 'yadif=1,scale=1920:1080' \
#-b:v 8M -maxrate 10M -bufsize 6M \
#-c:a copy \
#-r 30 \
#-f mpegts \
#pipe:1
#git s
# Pi Zero W
## Working for live streaming
#LOG_LEVEL=quiet
#
#if [[ "$RTMP_SERVER" =~ 2222 ]]; then
#  # Pi Zero W
#  LOG_LEVEL=debug
#fi

FFMPEG="/home/tsruser/ffmpeg/ffmpeg_build/bin/ffmpeg"

"$FFMPEG" -loglevel quiet \
-nostdin \
-rtbufsize 10M \
-hwaccel vaapi -hwaccel_device /dev/dri/renderD128 \
-i $RTMP_SERVER/live/beam \
-codec:v libx264 \
-b:v 2M -maxrate 2.5M -bufsize 5M \
-c:a copy \
-r 30 \
-crf 25 \
-f mpegts \
pipe:1