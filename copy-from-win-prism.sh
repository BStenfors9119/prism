#!/bin/bash
FILE=$1
PRISM_WIN_IOT_IP=$2

if [ -z "$FILE" ]; then
  echo "Usage: $0 <file-to-transfer>"
  exit 1
fi
sshpass -p 'Zoipdrazz324?' scp -o user="TSR\ Prism" 10.24.3.7:'C:/temp/filter-complex-error.txt' .