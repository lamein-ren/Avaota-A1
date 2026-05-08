# AvaotaOS 镜像编译实现说明

本文档说明 AvaotaOS 当前镜像是如何从源码、板级配置、rootfs 包列表和目标文件组装成最终可烧录镜像的。

## 总体流程

顶层入口是仓库根目录的 `build_all.sh`。它把完整构建拆成 4 个阶段：

1. 解析构建参数，并读取 `boards/<BOARD>.conf`。
2. 下载或更新外部源码，包括 Linux、U-Boot、ATF 或 SyterKit。
3. 编译 bootloader 和 Linux kernel，并把 kernel 产物封装成 Debian 包。
4. 用 `mmdebstrap` 生成 rootfs，再创建分区镜像、写入 bootloader、压缩成 `.img.xz`。

编译工具链和依赖应在 Docker 镜像中预置，`build_all.sh` 本身不安装宿主依赖。

流程关系如下：

```mermaid
flowchart TD
    A["build_all.sh"] --> B["boards/<BOARD>.conf"]
    A --> C["scripts/fetch.sh"]
    C --> C1["download Linux source"]
    C --> C2["download bootloader source"]
    A --> D["scripts/mkbootloader.sh"]
    D --> D1["scripts/lib/bootloader/*.sh"]
    A --> E["scripts/mklinux.sh"]
    E --> E1["patches/kernel/*"]
    E --> E2["scripts/lib/packages/kernel-deb.sh"]
    A --> F["scripts/mkrootfs.sh"]
    F --> F1["os/<distro>/*.list"]
    F --> F2["target/services/init-resize"]
    A --> G["scripts/pack.sh"]
    G --> G1["target/boot/extlinux.conf"]
    G --> G2["target/firmware"]
    G --> H["AvaotaOS-<version>-<distro>-<type>-<arch>-<board>.img.xz"]
```

## 入口参数

`build_all.sh` 支持非交互参数，也支持不传参数时用 `dialog` 菜单选择。

常用参数如下：

| 参数 | 作用 |
| --- | --- |
| `-b` / `--board` | 选择板卡配置，例如 `avaota-a1`、`avaota-c1`。 |
| `-m` / `--mirror` | 目标 rootfs 使用的 Ubuntu/Debian apt 镜像源。 |
| `-v` / `--version` | 发行版代号，例如 `jammy`、`noble`、`bookworm`。 |
| `-t` / `--type` | 系统类型，例如 `cli`、`xfce`、`gnome`、`kde`、`lxqt`。 |
| `-k` / `--kernelmenuconfig` | 是否进入 kernel `menuconfig`。 |
| `-g` / `--kerneltarget` | kernel 目标分支，例如 `bsp`、`mainline`。 |
| `-u` / `--user` | rootfs 默认普通用户名。 |
| `-p` / `--password` | 普通用户密码。 |
| `-s` / `--supassword` | root 密码。 |
| `-l` / `--local` | 是否跳过源码拉取，使用 `build_dir` 内已有源码。 |
| `-i` / `--githubmirror` | GitHub 代理地址，`no` 表示不用代理。 |
| `-o` / `--kernelonly` | 是否只构建 kernel deb 包。 |
| `-e` / `--ccache` | 是否通过 `ccache make` 加速 kernel 构建。 |

典型非交互构建命令：

```bash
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
```

## 板级配置

板级配置放在 `boards/`：

- `boards/avaota-a1.conf`
- `boards/avaota-c1.conf`
- `boards/dshanpi-a1.conf`

这些文件不是单纯的数据文件，而是 shell 脚本片段，会被 `source` 到当前构建脚本中。

板级配置负责定义：

| 变量或函数 | 作用 |
| --- | --- |
| `BOARD_NAME` | 主机名和标识。 |
| `DEVICE_DTS` | 启动时写入 extlinux 的 dtb 名称。 |
| `ARCH` | 目标架构，目前主要是 `arm64`。 |
| `KERNEL_BRANCH` | 菜单里可选的 kernel target。 |
| `KERNEL_GCC` | 交叉编译前缀，例如 `aarch64-linux-gnu-`。 |
| `BOOTARGS` | 写入启动配置的 kernel cmdline。 |
| `LINUX_REPO` | Linux 源码仓库。 |
| `LINUX_BRANCH` | Linux 源码分支或 tag。 |
| `LINUX_CONFIG` | kernel defconfig 名称。 |
| `LINUX_PATHDIR` | 是否需要套用 `patches/kernel/<path>`。 |
| `BL_CONFIG` | bootloader 后端类型。 |
| `setup_dhcp()` | 不同发行版或板卡的网络初始化逻辑。 |

当前两个主要板卡的差异：

| 板卡 | SoC/平台 | Bootloader | Kernel |
| --- | --- | --- | --- |
| `avaota-a1` | Allwinner T527 | SyterKit | AvaotaSBC linux `linux-5.15`，`sun55i_t527_bsp_defconfig` |
| `avaota-c1` | Allwinner H618 | U-Boot + ATF | BSP `linux-5.15` 或 mainline `v6.6` |

## 源码获取

源码获取由 `scripts/fetch.sh` 实现。该脚本在 `build_dir/` 内执行，因此源码和中间产物都落在 `build_dir` 下。

源码获取逻辑：

1. 读取 `../boards/<BOARD>.conf`。
2. 根据 `BL_CONFIG` 判断 bootloader 后端。
3. 下载 bootloader 相关源码。
4. 下载 Linux 源码。
5. 如果 `LINUX_REPO` 是 GitHub 地址，且 `-i` 不是 `no`，会把 GitHub 代理前缀拼到仓库 URL 前面。

不同 bootloader 后端：

| `BL_CONFIG` | 获取内容 |
| --- | --- |
| `sunxi-syterkit` | clone `SYTERKIT_REPO` 到 `build_dir/sunxi-syterkit`。 |
| `sunxi-uboot` | clone ATF 到 `build_dir/atf`，clone U-Boot 到 `build_dir/sunxi-uboot`。 |
| `rockchip-uboot` | clone rkbin 和 U-Boot。 |

`-l yes` 会跳过 `fetch.sh`，直接使用 `build_dir` 里已有的源码。第一次构建不能用 `-l yes`，因为源码还不存在。

## Bootloader 构建

`build_all.sh` 调用：

```bash
bash ../scripts/mkbootloader.sh -b ${BOARD}
```

`mkbootloader.sh` 本身只做分发：

1. 读取 `boards/<BOARD>.conf`。
2. 根据 `BL_CONFIG` 加载 `scripts/lib/bootloader/bootloader-${BL_CONFIG}.sh`。
3. 调用 `build_bootloader ${BOARD}`。
4. 调用 `apply_bootloader ${BOARD}`。

### SyterKit 路径

`avaota-a1` 使用 `sunxi-syterkit`。

构建动作：

```bash
cmake -DCMAKE_BOARD_FILE=${BOARD}.cmake -DCMAKE_BUILD_TYPE=Release ..
make -j$(nproc)
```

应用动作：

1. 创建 `build_dir/bootloader-${BOARD}/extlinux`。
2. 复制 `target/boot/uInitrd`。
3. 复制 `target/boot/extlinux.conf` 模板。
4. 把模板里的 `DTB_NAME` 替换成 `DEVICE_DTS`。
5. 把模板里的 `BOOTARGS` 替换成板级配置里的 `BOOTARGS`。
6. 复制 SyterKit 生成的 card boot bin 到 `build_dir/bootloader-syterkit.bin`。
7. 复制 `bl31.bin`、`scp.bin`、`splash.bin` 到 boot 分区文件目录。
8. 写入 `.done`，后续构建可跳过 bootloader。

写入镜像时，`write_bootloader()` 会执行：

```bash
dd if=${workspace}/bootloader-syterkit.bin of=$1 bs=1024 seek=8 status=noxfer
```

### U-Boot + ATF 路径

`avaota-c1` 使用 `sunxi-uboot`。

构建动作：

1. 在 `build_dir/atf` 中构建 BL31：

```bash
make CROSS_COMPILE=${KERNEL_GCC} PLAT=sun50i_h616 DEBUG=1 bl31
```

2. 对 U-Boot 源码套用 `patches/u-boot/<BL_PATCHDIR>` 下的补丁。

3. 编译 U-Boot：

```bash
make CROSS_COMPILE=${KERNEL_GCC} BL31=${workspace}/atf/build/sun50i_h616/debug/bl31.bin ${BL_CONF}
make CROSS_COMPILE=${KERNEL_GCC} BL31=${workspace}/atf/build/sun50i_h616/debug/bl31.bin -j$(nproc)
```

应用动作：

1. 复制 `u-boot-sunxi-with-spl.bin` 到 `build_dir/bootloader-u-boot.bin`。
2. 生成 `bootloader-${BOARD}/extlinux/extlinux.conf`。
3. 写入 `.done`。

写入镜像时，`write_bootloader()` 会执行：

```bash
dd if=${workspace}/bootloader-u-boot.bin of=$1 bs=1024 seek=8 status=noxfer
```

## Kernel 构建和 deb 打包

`build_all.sh` 调用：

```bash
bash ../scripts/mklinux.sh \
  -b ${BOARD} \
  -k ${KERNEL_MENUCONFIG} \
  -g ${KERNEL_TARGET} \
  -e ${USE_CCACHE}
```

`mklinux.sh` 的主要阶段：

1. 读取板级配置。
2. 如 `LINUX_PATHDIR != none`，先调用 `patch_kernel`。
3. 编译 Linux。
4. 安装 dtb。
5. 安装 kernel image 和 modules。
6. 安装 headers。
7. 安装 libc headers。
8. 生成 Debian control、maintainer scripts、changelog、md5sums。
9. 用 `dpkg-deb -b` 生成 kernel deb 包。

### Kernel patch 机制

`patch_kernel <patchdev> <targetdir>` 会读取：

```text
patches/kernel/<patchdev>/patches
patches/kernel/<patchdev>/files
```

处理规则：

- `patches/` 下的 `.patch` 文件复制到 Linux 源码目录后执行 `patch -p1`。
- `files/` 下的文件直接复制覆盖到 Linux 源码目录。

例如 `avaota-c1` mainline kernel 使用 `LINUX_PATHDIR="avaota-c1-6.6.0"`，因此会套用 `patches/kernel/avaota-c1-6.6.0`。

### Kernel 编译

如果 `build_dir/user_defconfig` 存在，构建会用它作为 `.config`，再执行：

```bash
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} olddefconfig
```

否则使用板级配置里的 defconfig：

```bash
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} ${LINUX_CONFIG}
```

如果 `-k yes`，会进入：

```bash
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} menuconfig
```

然后把 `.config` 保存成 `build_dir/user_defconfig`，供下次复用。

正式编译：

```bash
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} -j$(nproc)
```

### Kernel 产物收集

dtb：

```bash
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} dtbs_install INSTALL_PATH=${workspace}/deb-data/dtb/boot
```

image 和 modules：

```bash
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} modules_install INSTALL_MOD_PATH=${workspace}/deb-data/image
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} install INSTALL_PATH=${workspace}/deb-data/image/boot
```

libc headers：

```bash
make ARCH=${ARCH} CROSS_COMPILE=${KERNEL_GCC} headers_install INSTALL_HDR_PATH=${workspace}/deb-data/libc-dev/usr
```

headers 包不是直接调用 kernel 的 headers_install，而是由脚本枚举 Linux 源码中 Makefile、Kconfig、include、scripts、tools 等文件，复制到：

```text
build_dir/deb-data/headers/usr/src/linux-headers-<KERNEL_VER>
```

### Kernel deb 包

`scripts/lib/packages/kernel-deb.sh` 负责生成 Debian 包元数据。最终会生成：

```text
build_dir/<BOARD>-kernel-pkgs/linux-dtb-*.deb
build_dir/<BOARD>-kernel-pkgs/linux-image-*.deb
build_dir/<BOARD>-kernel-pkgs/linux-headers-*.deb
build_dir/<BOARD>-kernel-pkgs/linux-libc-dev-*.deb
```

成功后写入：

```text
build_dir/<BOARD>-kernel-pkgs/.done
```

`.done` 内容是当前 `LINUX_CONFIG`。下次构建如果 `.done` 与当前配置一致，`build_all.sh` 会跳过 kernel 构建。

如果传入 `-o yes`，`build_all.sh` 会在 kernel deb 包生成后退出，不继续生成 rootfs 和最终镜像。

## Rootfs 构建

rootfs 由 `scripts/mkrootfs.sh` 生成。

输入来自：

- `boards/<BOARD>.conf`
- `os/<VERSION>/base-packages.list`
- `os/<VERSION>/<TYPE>-packages.list`
- `os/<VERSION>/apt-list/*`
- `target/services/init-resize/*`

### 发行版和包列表

当前支持：

```text
focal
jammy
noble
bullseye
bookworm
trixie
```

每个发行版目录都包含：

```text
base-packages.list
gnome-packages.list
kde-packages.list
lxqt-packages.list
xfce-packages.list
apt-list/*
```

如果 `TYPE=cli`，只安装 `base-packages.list`。

如果 `TYPE` 不是 `cli`，会额外读取对应桌面环境包列表，例如：

```text
os/jammy/xfce-packages.list
```

### mmdebstrap

rootfs 通过 `mmdebstrap` 创建。

`ARCH=arm64` 时使用：

```bash
mmdebstrap --architectures=arm64 \
  --include="${PACKAGES}" \
  ${VERSION} ${ROOTFS} \
  "deb ${MIRROR} ${VERSION} ${LIST}" \
  "deb ${MIRROR} ${VERSION}-updates ${LIST}"
```

`ARCH=arm` 时使用 `armhf`。

Ubuntu 使用组件：

```text
main multiverse restricted universe
```

Debian 使用组件：

```text
main contrib non-free non-free-firmware
```

### apt 源模板

`prepare_apt-list()` 会把 `os/<VERSION>/apt-list` 下的模板写入 rootfs。

规则：

- `focal`、`jammy`：写 `/etc/apt/sources.list`。
- `noble`：写 `/etc/apt/sources.list.d/ubuntu.sources`。
- `bullseye`：写 `/etc/apt/sources.list`。
- `bookworm`、`trixie`：写 `/etc/apt/sources.list.d/debian.sources`。

模板里的默认源会被替换成 `-m` 传入的 `MIRROR`。

### chroot 初始化

rootfs 创建后，脚本会 bind mount：

```bash
mount --bind /dev ${ROOTFS}/dev
mount -t proc /proc ${ROOTFS}/proc
mount -t sysfs /sys ${ROOTFS}/sys
```

然后复制宿主 `/etc/resolv.conf`，保证 chroot 内 apt 能解析 DNS。

随后调用板级配置中的 `setup_dhcp()`，不同板卡和发行版可以写不同网络配置。

### 首次启动扩容

`setup_firstrun()` 会安装：

```text
target/services/init-resize/init-resize.sh
target/services/init-resize/init-resize.service
```

并在 rootfs 内执行：

```bash
systemctl enable init-resize.service
```

这个服务第一次启动时会：

1. 找到根分区。
2. 用 `fdisk` 删除并重建同编号分区，起始扇区保持不变，结束扇区扩到磁盘末尾。
3. 执行 `resize2fs`。
4. 成功后 disable 自己。

这使得烧录到更大 SD 卡或 eMMC 后，根分区可以首次启动自动扩容。

### rootfs 打包缓存

rootfs 初始化完成后会被移动为：

```text
build_dir/rootfs-<VERSION>-<TYPE>
```

然后压缩成：

```text
build_dir/rootfs-<VERSION>-<TYPE>.tar.gz
```

下次构建如果这个 tarball 已存在，`build_all.sh` 会跳过 rootfs 构建，直接进入最终镜像打包。

## 最终镜像打包

最终镜像由 `scripts/pack.sh` 实现。

`pack.sh` 输入：

```text
build_dir/rootfs-<VERSION>-<TYPE>.tar.gz
build_dir/<BOARD>-kernel-pkgs/*.deb
build_dir/bootloader-<BOARD>/*
target/firmware/*
target/boot/extlinux.conf
```

输出：

```text
build_dir/sdcard.img.xz
```

随后 `build_all.sh` 重命名为：

```text
build_dir/AvaotaOS-<AVA_VERSION>-<VERSION>-<TYPE>-<ARCH>-<BOARD>.img.xz
```

其中 `AVA_VERSION` 来自仓库根目录 `VERSION`。

### 镜像大小估算

`pack_sdcard()` 会按下面逻辑估算镜像大小：

```bash
img_size = rootfs_tar_size * 3 + BOOT_SIZE + deb_data_size + 880
```

单位是 MiB。

当前固定参数：

```bash
OFFSET=16
BOOT_SIZE=256
part_table=msdos
```

### 分区布局

脚本创建 `sdcard.img` 后，用 `parted` 创建 MBR 分区表：

| 分区 | 文件系统 | 标签 | 起点 | 用途 |
| --- | --- | --- | --- | --- |
| p1 | FAT32 | `boot` | `OFFSET * 2048` sectors | kernel image、dtb、extlinux、bootloader 相关文件 |
| p2 | ext4 | `rootfs` | `BOOT_SIZE * 2048` sectors | Linux rootfs |

具体动作：

```bash
parted sdcard.img mklabel msdos
parted sdcard.img mkpart primary fat32 ...
parted sdcard.img -s set 1 boot on
parted sdcard.img mkpart primary ext4 ...
```

然后：

```bash
device=$(losetup -f --show -P sdcard.img)
kpartx -va ${device}
partprobe ${device}
```

生成 `/dev/mapper/<loopXp1>` 和 `/dev/mapper/<loopXp2>`。

格式化：

```bash
mkfs.vfat -n boot -F 32 ${bootpart}
mkfs.ext4 -L rootfs ${rootpart}
```

### 写入 rootfs

rootfs 分区挂载到：

```text
build_dir/rootfs_dir
```

然后解压：

```bash
tar -zxvf rootfs-<VERSION>-<TYPE>.tar.gz -C rootfs_dir
```

### 安装 kernel deb

脚本把 kernel deb 复制到 rootfs：

```text
rootfs_dir/kernel-deb
```

然后在 chroot 内安装：

```bash
apt-get remove linux-libc-dev -y
dpkg -i /kernel-deb/linux-libc-dev*.deb
apt-get -f install -y
dpkg -i /kernel-deb/linux-dtb*.deb
dpkg -i /kernel-deb/linux-image*.deb
apt-get -f install -y
```

这样 boot 分区和 rootfs 内的 `/lib/modules`、kernel image、dtb 等内容由 deb 包统一落盘。

### 写入 boot 分区

boot 分区挂载到：

```text
rootfs_dir/boot
```

然后复制：

```text
build_dir/bootloader-<BOARD>/*
```

其中 `extlinux.conf` 来自模板：

```text
target/boot/extlinux.conf
```

模板内容：

```text
label AvaotaOS
  kernel /Image
  fdt /dtb/DTB_NAME.dtb
  initrd /uInitrd
  append BOOTARGS
```

`DTB_NAME` 和 `BOOTARGS` 在 bootloader apply 阶段由板级配置替换。

### 固件写入

脚本会复制：

```text
target/firmware
```

到 rootfs：

```text
rootfs_dir/lib/firmware
```

这些文件主要是无线、蓝牙或平台相关 firmware。

### 用户创建

`pack.sh` 在 chroot 内创建普通用户，并设置 root 密码。

用户和密码来自：

```text
-u SYS_USER
-p SYS_PASSWORD
-s ROOT_PASSWORD
```

默认都是 `avaota`。

### bootloader 写入镜像头部

rootfs 和 boot 分区卸载后，`pack.sh` 调用当前 bootloader 后端提供的：

```bash
write_bootloader /dev/mapper/${loopX}
```

不同平台写入位置不同：

- SyterKit / sunxi U-Boot：`seek=8` KiB。
- Rockchip：分别写 `idbloader.img` 和 `u-boot.itb` 到指定 sector。

### 压缩

最后用 `pixz` 压缩：

```bash
pixz sdcard.img
```

得到：

```text
sdcard.img.xz
```

`build_all.sh` 再重命名为发布文件名。

## 缓存和跳过规则

当前构建系统有几个简单缓存点：

| 缓存文件或目录 | 跳过内容 |
| --- | --- |
| `build_dir/bootloader-<BOARD>/.done` | 如果内容等于当前 `BOARD`，跳过 bootloader 编译。 |
| `build_dir/<BOARD>-kernel-pkgs/.done` | 如果内容等于当前 `LINUX_CONFIG`，跳过 kernel 编译。 |
| `build_dir/rootfs-<VERSION>-<TYPE>.tar.gz` | 如果存在，跳过 rootfs 构建。 |
| `-l yes` | 跳过 `fetch.sh`，不更新外部源码。 |
| `-o yes` | kernel deb 包生成后停止，不打完整镜像。 |

注意：这些缓存只检查少量标识，不会检查源码 commit、补丁内容、包列表内容或板级 bootargs 是否变化。如果改了这些内容，建议手动删除对应缓存目录或 tarball。

## 运行环境要求

这套构建不是普通用户态编译，它会做挂载、chroot 和 loop 设备映射，因此需要 root 权限。

主机或容器至少需要：

- 交叉编译：`gcc-aarch64-linux-gnu`、`gcc-arm-none-eabi`
- 通用编译：`build-essential`、`make`、`cmake`、`bc`、`pkg-config`
- kernel/U-Boot：`bison`、`flex`、`libssl-dev`、`libelf-dev`、`device-tree-compiler`
- rootfs：`mmdebstrap`、`qemu-user-static`、`ubuntu-keyring`、`debian-keyring`
- 镜像打包：`parted`、`kpartx`、`losetup`、`dosfstools`、`e2fsprogs`、`mtools`
- 压缩：`pixz`

如果使用 Docker，需要 `--privileged`，原因是：

- `losetup` 需要 loop 设备。
- `kpartx` 需要 device mapper。
- `mount` 和 bind mount 需要额外权限。
- `chroot` 内安装包和启用 systemd 服务需要 rootfs 可挂载。

## 如何新增一个板卡

新增板卡时，通常需要做这些事：

1. 新增 `boards/<new-board>.conf`。
2. 定义 `BOARD_NAME`、`DEVICE_DTS`、`ARCH`、`KERNEL_GCC`、`BOOTARGS`。
3. 在 `case "${KERNEL_TARGET}"` 中定义 kernel repo、branch、defconfig 和 patch path。
4. 选择或新增 bootloader 后端 `BL_CONFIG`。
5. 如果使用 U-Boot，准备 `BL_CONF` 和 `patches/u-boot/<board>`。
6. 如果使用 mainline kernel，准备 `patches/kernel/<board-kernel-version>`。
7. 根据系统启动要求实现 `setup_dhcp()`。
8. 确认 `target/boot/extlinux.conf` 模板是否适配。
9. 跑一次 `-o yes` 验证 kernel deb，再跑完整镜像。

## 如何修改 rootfs 内容

rootfs 内容由包列表控制：

- 基础系统：`os/<VERSION>/base-packages.list`
- 桌面系统：`os/<VERSION>/<TYPE>-packages.list`
- apt 源模板：`os/<VERSION>/apt-list/*`
- 首次启动服务：`target/services/init-resize/*`
- 固件：`target/firmware/*`

修改包列表后，需要删除旧 rootfs 缓存：

```bash
rm -f build_dir/rootfs-<VERSION>-<TYPE>.tar.gz
```

否则 `build_all.sh` 会直接复用旧 tarball。

## 如何修改 kernel

如果是 BSP kernel，通常修改：

- 对应 `boards/<BOARD>.conf` 中的 `LINUX_REPO`、`LINUX_BRANCH`、`LINUX_CONFIG`。
- 或直接修改 `build_dir/linux` 后使用 `-l yes`。

如果是 mainline kernel，建议把改动放到：

```text
patches/kernel/<LINUX_PATHDIR>/patches
patches/kernel/<LINUX_PATHDIR>/files
```

修改 kernel 配置后，需要删除：

```text
build_dir/<BOARD>-kernel-pkgs
build_dir/deb-data
```

或者修改 `.done` 对应的判断条件。

## 如何定位失败

常见失败点：

| 阶段 | 常见原因 |
| --- | --- |
| `fetch.sh` | 网络无法访问 GitHub，或代理前缀配置不正确。 |
| `mkbootloader.sh` | bootloader defconfig、补丁或交叉编译器缺失。 |
| `mklinux.sh` | kernel defconfig 不存在、补丁冲突、缺少 kernel 编译依赖。 |
| `mkrootfs.sh` | apt 源不可用、包名在该发行版不存在、DNS 不通。 |
| `pack.sh` | 没有 root/privileged 权限、loop 设备不可用、`kpartx` 或 mount 失败。 |

建议排查顺序：

1. 确认命令参数完整，不走 `dialog` 交互。
2. 第一次构建使用 `-l no`，确保源码能拉到。
3. 单独跑 `-o yes`，先确认 kernel deb 能生成。
4. 删除 `rootfs-*.tar.gz` 后重跑，确认 rootfs 是新生成的。
5. Docker 中确认使用了 `--privileged`。

