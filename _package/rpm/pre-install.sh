#!/bin/bash

echo "Pre-Install for TSR Prism..."

sudo dnf install \
    v4l-utils \
    alsa-utils \
    usbutils \
    policycoreutils \
    ImageMagick \
    -y