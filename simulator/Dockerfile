FROM ubuntu:22.04

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates fonts-dejavu-core imagemagick libasound2 libcurl4 \
        libgl1-mesa-dri libglu1-mesa libjpeg8 libusb-1.0-0 libwebkit2gtk-4.0-37 \
        openjdk-17-jre-headless openssl perl python3 x11-utils xdotool xvfb \
    && rm -rf /var/lib/apt/lists/*

COPY start-headless.sh /usr/local/bin/start-headless
CMD ["bash", "/usr/local/bin/start-headless"]
