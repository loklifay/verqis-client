# Ubuntu 22.04 sets the oldest glibc (2.35) the packages run on.
FROM ubuntu:22.04

ARG TARGETARCH

ARG FLUTTER_VERSION=3.50.4
ARG GO_VERSION=1.27.5
ARG NFPM_VERSION=2.49.0

# Jammy's clang 14 cannot compile the C++20 of zxing-cpp.
ARG LLVM_VERSION=22
ARG LLVM_KEY=6084F3CF814B57C1CF12EFD515CF4D18AF4F7421

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    PUB_CACHE=/opt/pub-cache \
    GOPATH=/opt/go-path \
    GOTOOLCHAIN=local \
    PATH=/usr/lib/llvm-${LLVM_VERSION}/bin:/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:/usr/local/go/bin:/opt/go-path/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip xz-utils zip zstd file gnupg \
      cmake ninja-build pkg-config \
      libgtk-3-dev liblzma-dev libstdc++-12-dev \
      libsecret-1-dev libjsoncpp-dev \
      libayatana-appindicator3-dev \
      xvfb xauth dbus-x11 gnome-keyring \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key -o /tmp/llvm.asc \
    && gpg --show-keys --with-colons /tmp/llvm.asc \
      | grep -q "^fpr:::::::::${LLVM_KEY}:" \
    && install -m 0644 /tmp/llvm.asc /etc/apt/trusted.gpg.d/apt.llvm.org.asc \
    && echo "deb http://apt.llvm.org/jammy/ llvm-toolchain-jammy-${LLVM_VERSION} main" \
      > /etc/apt/sources.list.d/llvm.list \
    && apt-get update && apt-get install -y --no-install-recommends \
      clang-${LLVM_VERSION} llvm-${LLVM_VERSION} \
    && rm -rf /var/lib/apt/lists/* /tmp/llvm.asc

RUN curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-${TARGETARCH}.tar.gz" \
      | tar -xz -C /usr/local

# Flutter publishes an SDK archive for x64 hosts alone.
RUN if [ "$TARGETARCH" = amd64 ]; then \
      curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
        | tar -xJ -C /opt; \
    else \
      git clone --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git /opt/flutter; \
    fi \
    && git config --global --add safe.directory '*' \
    && flutter config --no-analytics --enable-linux-desktop \
    && flutter precache --linux --no-android --no-ios --no-web \
    && chmod -R a+rwX /opt/flutter

RUN nfpm_arch="$(case "$TARGETARCH" in amd64) echo x86_64 ;; *) echo "$TARGETARCH" ;; esac)" \
    && curl -fsSL "https://github.com/goreleaser/nfpm/releases/download/v${NFPM_VERSION}/nfpm_${NFPM_VERSION}_Linux_${nfpm_arch}.tar.gz" \
      | tar -xz -C /usr/local/bin nfpm

RUN mkdir -p "$PUB_CACHE" "$GOPATH" && chmod -R a+rwX "$PUB_CACHE" "$GOPATH"

RUN apt-get update && apt-get install -y --no-install-recommends \
      openbox xdotool x11-apps imagemagick \
      libgles2 libegl1 libgl1-mesa-dri \
    && rm -rf /var/lib/apt/lists/*

RUN apt-get update && apt-get install -y --no-install-recommends libarchive-tools \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
