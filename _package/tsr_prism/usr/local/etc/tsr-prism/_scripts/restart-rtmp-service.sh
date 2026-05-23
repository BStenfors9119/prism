#!/bin/bash

SERVICE_NAME=$1

sudo systemctl stop $SERVICE_NAME
sudo systemctl start $SERVICE_NAME