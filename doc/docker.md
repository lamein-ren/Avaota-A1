# Docker 编译环境使用说明

编译工具链和 avaota-a1 所需源码已预置在镜像内，只需把项目目录挂载进容器即可启动编译，不污染本地环境。

## 镜像内容

镜像基于 Ubuntu 22.04，包含：

- ARM64/ARM 交叉编译工具链（`gcc-aarch64-linux-gnu`、`gcc-arm-none-eabi` 等）
- Kernel 和 bootloader 编译依赖（bison、flex、libssl-dev、device-tree-compiler 等）
- rootfs 生成工具（mmdebstrap、qemu-user-static、ubuntu-keyring 等）
- 镜像打包工具（parted、kpartx、dosfstools、pixz 等）
- avaota-a1 预置源码（位于 `/opt/avaotaos-sources`）：
  - Linux 5.15（约 1.6 GB）
  - SyterKit（约 20 MB）

整个镜像约 4.1 GB。

## 构建 Docker 镜像

在项目根目录执行：

```bash
docker build -t avaotaos-builder:latest .
```

如果 Docker build 阶段拉取 GitHub 源码需要代理，使用 `--network=host` 并传入代理参数：

```bash
docker build --network=host \
  --build-arg HTTP_PROXY=http://<代理地址>:<端口> \
  --build-arg HTTPS_PROXY=http://<代理地址>:<端口> \
  -t avaotaos-builder:latest .
```

修改以下文件后需要重新构建镜像：

- `Dockerfile`
- `entrypoint.sh`
- `.dockerignore`

## 进入编译环境

在项目根目录执行：

```bash
./shell.sh
```

这会启动容器并进入 bash，工作目录是 `/workspace/AvaotaOS`，与宿主机项目目录完全同步。在容器里的操作方式和之前在宿主机上一样：

```bash
# 完整构建（交互菜单选择配置）
bash build_all.sh

# 完整构建（非交互，指定所有参数）
bash build_all.sh \
  -b avaota-a1 \
  -m https://mirrors.ustc.edu.cn/ubuntu-ports \
  -v jammy \
  -t cli \
  -u avaota \
  -p avaota \
  -s avaota \
  -k no \
  -g bsp \
  -l no \
  -i no \
  -o no \
  -e no

# 单独调试某个阶段
cd build_dir
bash ../scripts/fetch.sh -b avaota-a1 -i no -g bsp
bash ../scripts/mkbootloader.sh -b avaota-a1
bash ../scripts/mklinux.sh -b avaota-a1 -k no -g bsp -e no
```

容器启动时 `entrypoint.sh` 会自动把 avaota-a1 的 Linux 和 SyterKit 源码从镜像内的 `/opt/avaotaos-sources` 种入 `build_dir/`（仅在 `build_dir/linux` 不存在时执行一次）。编译产物写入本地 `build_dir/`，退出容器后仍然保留。

如果容器内需要访问 GitHub（例如源码未预置的板卡），在 `shell.sh` 里加上代理环境变量：

```bash
docker run --rm -it --privileged \
  -e HTTP_PROXY=http://<代理地址>:<端口> \
  -e HTTPS_PROXY=http://<代理地址>:<端口> \
  -v "$PWD":/workspace/AvaotaOS \
  -v "$PWD/build_dir":/workspace/AvaotaOS/build_dir \
  avaotaos-builder
```

参数含义见 [doc/build-pipeline.md](build-pipeline.md) 的「入口参数」章节。

## build_dir 缓存

`build_dir/` 保存所有编译中间产物，跨次构建复用：

- kernel deb 包、rootfs tarball 缓存在 `build_dir/` 内，下次构建自动跳过已完成阶段。
- `build_dir/` 在宿主机上，删除容器不会丢失缓存。

注意：缓存不检查源码 commit、补丁内容或包列表变动。如果改了这些内容但编译结果没有变化，说明命中了旧缓存，需要手动清理。

## 清理构建缓存

在项目根目录直接执行：

```bash
# 清理 bootloader 缓存
rm -rf build_dir/bootloader-avaota-a1

# 清理 kernel 缓存
rm -rf build_dir/avaota-a1-kernel-pkgs build_dir/deb-data

# 清理 rootfs 缓存
rm -f build_dir/rootfs-jammy-cli.tar.gz

# 完全删除缓存（下次从头重新编译）
rm -rf build_dir/
```

## 输出文件

编译完成后，镜像保存在项目目录下的 `build_dir/` 中，文件名格式：

```text
AvaotaOS-<版本>-<发行版>-<类型>-<架构>-<板卡>.img.xz
```

例如：

```text
AvaotaOS-0.0.1-jammy-cli-arm64-avaota-a1.img.xz
```

版本号来自项目根目录的 `VERSION` 文件。

## 为什么必须使用 --privileged

镜像打包时，`scripts/mkrootfs.sh` 和 `scripts/pack.sh` 需要用到：

- `mmdebstrap`、`chroot`、`mount --bind`
- `losetup`、`kpartx`、`parted`
- `mkfs.vfat`、`mkfs.ext4`、`dd`

这些操作需要访问宿主内核的 loop 设备、device mapper 和 mount 能力，普通容器没有这些权限，不加 `--privileged` 通常会在分区映射或格式化阶段失败。

## 常见问题

### 构建卡在 dialog 菜单

参数没有传完整，自动构建时所有参数都应显式传入：

```text
-b -m -v -t -u -p -s -k -g -l -i -o -e
```

### rootfs 构建失败

常见原因：

- apt 镜像源不可用，换国内镜像：`-m https://mirrors.ustc.edu.cn/ubuntu-ports`
- 容器没有加 `--privileged`
- 容器内 DNS 或网络不通

### bootloader 或 kernel 没有重新编译

可能命中了 `.done` 缓存，手动删除对应目录后重新构建：

```bash
rm -rf build_dir/bootloader-avaota-a1
rm -rf build_dir/avaota-a1-kernel-pkgs
```

### 想完全重新开始

```bash
rm -rf build_dir/
```

删除后下次构建会重新种入源码、重新生成 rootfs、重新编译。
