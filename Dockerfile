FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive
ENV TZ=Asia/Shanghai
ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        sudo \
        ca-certificates \
        git \
        curl \
        wget \
        xz-utils \
        file \
        patch \
        rsync \
        tar \
        gzip \
        bzip2 \
        unzip \
        vim-tiny \
        tzdata \
        dialog \
        build-essential \
        gcc \
        make \
        cmake \
        pkg-config \
        bc \
        bison \
        flex \
        gawk \
        gettext \
        swig \
        python3 \
        python3-dev \
        python3-pip \
        python3-setuptools \
        python3-pyelftools \
        libssl-dev \
        libelf-dev \
        libncurses-dev \
        libgnutls28-dev \
        uuid-dev \
        device-tree-compiler \
        dwarves \
        kmod \
        libconfuse2 \
        libconfuse-common \
        libconfuse-dev \
        automake \
        autoconf \
        gcc-arm-none-eabi \
        gcc-arm-linux-gnueabi \
        g++-arm-linux-gnueabi \
        binutils-arm-linux-gnueabi \
        gcc-aarch64-linux-gnu \
        binutils-aarch64-linux-gnu \
        libc6-dev-arm64-cross \
        qemu-user-static \
        binfmt-support \
        arch-test \
        mmdebstrap \
        ubuntu-keyring \
        debian-keyring \
        debootstrap \
        dpkg-dev \
        mtools \
        dosfstools \
        e2fsprogs \
        parted \
        kpartx \
        util-linux \
        mount \
        udev \
        pixz \
        ccache && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

ENV LINARO_GCC_721_PATH=/usr/bin
RUN echo 'LINARO_GCC_721_PATH=/usr/bin' >> /etc/environment

ARG PRELOAD_SOURCES=avaota-a1
RUN git config --global http.version HTTP/1.1 && \
    mkdir -p /opt/avaotaos-sources && \
    if [ "${PRELOAD_SOURCES}" = "avaota-a1" ] || [ "${PRELOAD_SOURCES}" = "all" ]; then \
        git clone --depth=1 --progress -b linux-5.15 \
            https://github.com/AvaotaSBC/linux.git \
            /opt/avaotaos-sources/linux-avaota-linux-5.15 && \
        git clone --depth=1 --progress -b main \
            https://github.com/YuzukiHD/SyterKit \
            /opt/avaotaos-sources/sunxi-syterkit-main; \
    fi

WORKDIR /workspace/AvaotaOS

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
