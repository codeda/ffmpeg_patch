# Linux build of ffmpeg 6.0 with and without the patches in patches/.
#
#   docker build -t ffmpeg-hevc-patch .
#       image with ffmpeg-patched and ffmpeg-unpatched on the PATH
#
#   docker build --target export --output dist/linux .
#       just the binaries, copied to dist/linux/{unpatched,patched}/
#
# Add --platform linux/amd64 or linux/arm64 to build for another CPU. The
# compiler always runs natively and cross-compiles if needed, because compiling
# under emulation takes hours. Needs BuildKit (DOCKER_BUILDKIT=1 before 23.0).
#
# Keep Debian at bookworm: ffmpeg 6.0 does not assemble on x86 with
# binutils 2.41 or newer, which later releases ship.

FROM --platform=$BUILDPLATFORM debian:bookworm AS build
ARG TARGETARCH
RUN set -e; \
    case "$TARGETARCH" in \
        amd64) triplet=x86_64-linux-gnu;  gcc=gcc-x86-64-linux-gnu ;; \
        arm64) triplet=aarch64-linux-gnu; gcc=gcc-aarch64-linux-gnu ;; \
        *) echo "unsupported CPU: $TARGETARCH"; exit 1 ;; \
    esac; \
    if [ "$TARGETARCH" = "$(dpkg --print-architecture)" ]; then \
        triplet=; gcc=; \
    else \
        dpkg --add-architecture "$TARGETARCH"; \
    fi; \
    echo "export CROSS=$triplet" > /cross; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        build-essential ca-certificates curl git nasm patch pkg-config xz-utils \
        $gcc "zlib1g-dev:$TARGETARCH"; \
    rm -rf /var/lib/apt/lists/*
ENV WORK_DIR=/work DIST_DIR=/dist
WORKDIR /src
COPY build.sh ./
RUN ./build.sh fetch
RUN . /cross && ./build.sh x264
RUN . /cross && ./build.sh unpatched
COPY patches ./patches
RUN . /cross && ./build.sh patched

FROM scratch AS export
COPY --from=build /dist/ /

FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends zlib1g \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build /dist/ /opt/ffmpeg/
RUN for v in patched unpatched; do for t in ffmpeg ffprobe; do \
        ln -s /opt/ffmpeg/$v/$t /usr/local/bin/$t-$v; \
    done; done \
 && ffmpeg-patched -version && ffmpeg-unpatched -version
CMD ["ffmpeg-patched", "-version"]
