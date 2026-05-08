#!/usr/bin/env bash
# If arguments are passed, forward them to build_all.sh; otherwise drop into a shell.
set -e

export AVAOTA_SKIP_SOURCE_UPDATE="${AVAOTA_SKIP_SOURCE_UPDATE:-yes}"
git config --global http.version HTTP/1.1

setup_binfmt() {
    if [ -d /proc/sys/fs/binfmt_misc ] && ! mountpoint -q /proc/sys/fs/binfmt_misc; then
        mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
    fi

    if command -v update-binfmts >/dev/null 2>&1; then
        update-binfmts --enable qemu-aarch64 2>/dev/null || true
        update-binfmts --enable qemu-arm 2>/dev/null || true
    fi
}

seed_preloaded_sources() {
    local cache_dir="/opt/avaotaos-sources"
    local build_dir="/workspace/AvaotaOS/build_dir"

    mkdir -p "${build_dir}"

    if [ -d "${cache_dir}/linux-avaota-linux-5.15/.git" ] && [ ! -d "${build_dir}/linux/.git" ]; then
        echo "Seed preloaded Linux source to build_dir/linux"
        cp -a "${cache_dir}/linux-avaota-linux-5.15" "${build_dir}/linux"
    fi

    if [ -d "${cache_dir}/sunxi-syterkit-main/.git" ] && [ ! -d "${build_dir}/sunxi-syterkit/.git" ]; then
        echo "Seed preloaded SyterKit source to build_dir/sunxi-syterkit"
        cp -a "${cache_dir}/sunxi-syterkit-main" "${build_dir}/sunxi-syterkit"
    fi
}

cd /workspace/AvaotaOS
setup_binfmt
seed_preloaded_sources

if [ "$#" -eq 0 ]; then
    exec /bin/bash
else
    exec bash build_all.sh "$@"
fi
