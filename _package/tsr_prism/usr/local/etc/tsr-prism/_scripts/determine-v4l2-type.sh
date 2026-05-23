#!/bin/bash

# Specify the video device to check (e.g., /dev/video0)
VIDEO_DEVICE="$1"
if [ -z "$VIDEO_DEVICE" ]; then
    VIDEO_DEVICE="/dev/video0"
fi

# Check if the device exists
if [ ! -e "$VIDEO_DEVICE" ]; then
    echo "Error: Device $VIDEO_DEVICE does not exist."
    exit 1
fi

# Ensure v4l2-ctl is installed
if ! command -v v4l2-ctl &> /dev/null; then
    echo "Error: v4l2-ctl not found. Install v4l-utils (e.g., sudo apt install v4l-utils)."
    exit 1
fi

# Get device information using v4l2-ctl
DEVICE_INFO=$(v4l2-ctl -d "$VIDEO_DEVICE" --info)
if [ $? -ne 0 ]; then
    echo "Error: Failed to get device information for $VIDEO_DEVICE."
    exit 1
fi

# Extract device name and driver
DEVICE_NAME=$(echo "$DEVICE_INFO" | grep "Card type" | awk -F': ' '{print $2}' | tr -d '\n')
DRIVER=$(echo "$DEVICE_INFO" | grep "Driver name" | awk -F': ' '{print $2}' | tr -d '\n')

# Check if fields are empty
if [ -z "$DEVICE_NAME" ] || [ -z "$DRIVER" ]; then
    echo "Error: Could not retrieve device name or driver for $VIDEO_DEVICE."
    exit 1
fi

echo "Device: $VIDEO_DEVICE"
echo "Name: $DEVICE_NAME"
echo "Driver: $DRIVER"

# Determine device type based on name and driver
# Webcams often have "uvcvideo" driver or names like "USB Camera", "Webcam"
# HDMI capture cards often have names like "HDMI", "Capture" or drivers like "bttv", "v4l2loopback"
if echo "$DRIVER" | grep -qi "uvcvideo" || echo "$DEVICE_NAME" | grep -qi "webcam\|camera\|usb"; then
    echo "Detected: Webcam"
    DEVICE_TYPE="webcam"
elif echo "$DEVICE_NAME" | grep -qi "hdmi\|capture" || echo "$DRIVER" | grep -qi "bttv\|v4l2loopback\|avermedia\|elgato"; then
    echo "Detected: HDMI Capture Card"
    DEVICE_TYPE="hdmi_capture"
else
    echo "Detected: Unknown device type"
    DEVICE_TYPE="unknown"
fi

# Example: Use DEVICE_TYPE in your script
case "$DEVICE_TYPE" in
    "webcam")
        echo "Configuring for webcam..."
        # Add webcam-specific FFmpeg options or logic here
        ;;
    "hdmi_capture")
        echo "Configuring for HDMI capture card..."
        # Add HDMI capture card-specific FFmpeg options or logic here
        ;;
    *)
        echo "Warning: Unknown device type, using default configuration."
        # Add default FFmpeg options or logic here
        ;;
esac

exit 0