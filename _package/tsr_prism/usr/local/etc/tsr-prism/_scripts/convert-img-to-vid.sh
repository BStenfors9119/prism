#!/usr/bin/env bash

# Convert images to video using ffmpeg
# Usage: ./convert-img-to-vid.sh <input_dir> <output_file> <fps>
# Example: ./convert-img-to-vid.sh ./images output.mp4 30
# Check if the correct number of arguments is provided
if [ "$#" -ne 3 ]; then
    echo "Usage: $0 <input_dir> <output_file> <fps>"
    exit 1
fi
# Assign arguments to variables
input_file_path=$1
output_file=$2
fps=$3
# Check if the input directory exists
if [ ! -d "$input_file_path" ]; then
    echo "Error: Input file $input_file_path does not exist."
    exit 1
fi
# Check if the output file already exists
if [ -f "$output_file" ]; then
    echo "Warning: Output file $output_file already exists. It will be overwritten."
fi
# Create the output video using ffmpeg
#ffmpeg -framerate "$fps" -i "$input_file_path" -c:v libx264 -pix_fmt yuv420p "$output_file"
# Start a virtual display
Xvfb :99 -screen 0 1280x720x24 &

# Open HTML file in headless Chromium and record with ffmpeg
DISPLAY=:99 chromium --headless --no-sandbox --window-size=1280,720 file://path/to/your/file.html &
sleep 5  # Give it time to load
ffmpeg -f x11grab -video_size 1280x720 -i :99 -t 10 -r 30 output.mp4