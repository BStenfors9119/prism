#!/bin/bash


SERVICE_NAME=$1

sudo systemctl stop $SERVICE_NAME
sudo systemctl disable $SERVICE_NAME

sudo rm /etc/systemd/system/$SERVICE_NAME