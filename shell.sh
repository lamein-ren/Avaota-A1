#!/usr/bin/env bash
set -e

CONTAINER="avaotaos-dev"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if docker container inspect "$CONTAINER" &>/dev/null; then
    docker start -ai "$CONTAINER"
else
    docker run -it --name "$CONTAINER" --privileged \
      -v "$SCRIPT_DIR":/workspace/AvaotaOS \
      -v "$SCRIPT_DIR/build_dir":/workspace/AvaotaOS/build_dir \
      avaotaos-builder
fi
