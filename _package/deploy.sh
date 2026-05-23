#!/bin/bash
TSR_RECEIVER_IP=$1
RECENCY=$2

## Getting root of project path
SCRIPT_DIR=$(cd $(dirname "${BASH_SOURCE[0]}") && pwd)
PROJECT_ROOT=$(dirname "$SCRIPT_DIR")
# Find the latest .rpm file in the root of the project's target/generate-rpm directory
latest_deb_file=$(ls -t $PROJECT_ROOT/target/debian/*.deb | head -n1 | tail -n 1)
echo "Deploying $latest_deb_file to $TSR_RECEIVER_IP"
lftp -u tsradmin,Zoipdrazz324? sftp://tsradmin@$TSR_RECEIVER_IP <<EOF
cd /home/tsradmin/releases
put $latest_deb_file
exit
EOF