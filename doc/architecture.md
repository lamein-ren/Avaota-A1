# AvaotaOS 项目实现原理与工程规则

本文档从项目整体架构角度说明 AvaotaOS 的实现方式、目录职责、脚本接口、配置规则、缓存规则和扩展规则。镜像编译流水线的逐步细节见 `doc/build-pipeline.md`，本文更关注这个项目为什么能成立、每个目录应该放什么、后续维护时应遵守什么约定。

## 项目定位

AvaotaOS 不是一个完整 vendor SDK，也不是一个把 kernel、bootloader、rootfs 全部提交进仓库的大型 BSP 包。它更接近一个轻量级 OS 镜像构建框架。

它的基本思想是：

```text
仓库只保存构建规则、板级差异、包列表、补丁和必要二进制组件。
大型源码、rootfs、编译产物、最终镜像都在构建时下载或生成。
```

因此项目本体很小，但构建后会在 `build_dir/` 中产生大量内容，例如：

- Linux 源码树
- U-Boot、ATF 或 SyterKit 源码树
- kernel 编译目录和模块
- kernel deb 包
- rootfs tarball
- 最终 `.img.xz` 镜像

这个设计把“大 SDK”拆成了几个边界清楚的部分：

| 组成 | 当前项目中的表达方式 |
| --- | --- |
| 板级参数 | `boards/<board>.conf` |
| 外部源码 | 构建时由 `scripts/fetch.sh` 拉取 |
| 源码差异 | `patches/kernel/*`、`patches/u-boot/*` |
| rootfs 内容 | `os/<distro>/*.list` |
| rootfs 源配置 | `os/<distro>/apt-list/*` |
| 固件和闭源运行库 | `target/firmware`、`target/packages`、`target/overlays` |
| 构建动作 | `build_all.sh` 和 `scripts/*.sh` |
| 临时产物 | `build_dir/` |
| 最终发布物 | `build_dir/AvaotaOS-*.img.xz` |

## 核心设计原则

### 1. 源码外置

kernel、U-Boot、ATF、SyterKit 不直接放在仓库里，而是在构建时按板级配置下载。

优点：

- 仓库体积小。
- 外部源码可以保持上游历史和分支结构。
- 更新上游版本只需要改 repo、branch、patch。
- 不必维护一个巨大的 vendor 源码快照。

代价：

- 首次构建强依赖网络。
- 外部仓库变动可能影响可复现性。
- 如果上游分支被 force-push 或删除，构建会失败。

维护建议：

- 对生产版本尽量使用 tag、固定 commit 或稳定分支。
- 如果必须使用浮动分支，应在 release note 中记录构建时 commit。
- 重要的厂商补丁不要只保存在外部源码树中，应落到 `patches/`。

### 2. 差异补丁化

平台差异不应该通过提交整份改过的 kernel 或 U-Boot 表达，而应拆成：

```text
patches/<component>/<board-or-version>/patches/*.patch
patches/<component>/<board-or-version>/files/*
```

其中：

- `patches/` 保存可按顺序应用的 patch。
- `files/` 保存直接覆盖或新增到源码树的文件。

这种方式的好处是差异可审查、可迁移、可重放。

适合放进 patch 的内容：

- DTS 新增或修改
- defconfig
- 驱动 backport
- U-Boot 板级支持
- cpufreq、display、wireless 等平台补丁

不适合放进 patch 的内容：

- 构建生成物
- 大型压缩包
- 完整源码树
- 可从上游下载的第三方项目

### 3. rootfs 由包列表生成

rootfs 不以目录树或 tarball 形式长期维护，而是通过 `mmdebstrap` 从 apt 源生成。

项目只维护：

```text
os/<distro>/base-packages.list
os/<distro>/<desktop>-packages.list
os/<distro>/apt-list/*
```

这个规则使 rootfs 的来源清晰：

- 系统基础来自 Debian/Ubuntu 官方包。
- 差异内容来自包列表。
- 源地址由 apt-list 模板和 `-m` 参数决定。
- 板级初始化由 `boards/<board>.conf` 中的函数控制。

维护建议：

- 新增系统组件优先加到包列表，不要手动复制进 rootfs。
- 只有 apt 中没有的固件、闭源库、预编译工具才放入 `target/`。
- 修改包列表后要删除旧的 `build_dir/rootfs-<version>-<type>.tar.gz`。

### 4. 镜像组装脚本化

最终镜像不是预制文件，而是 `scripts/pack.sh` 现场生成：

1. 创建空白 `sdcard.img`。
2. 创建分区表。
3. 格式化 boot/rootfs 分区。
4. 解包 rootfs。
5. chroot 安装 kernel deb。
6. 复制 bootloader、firmware。
7. 创建用户。
8. 写入 bootloader 到镜像固定位置。
9. 压缩成 `.xz`。

这个规则把“镜像格式”变成脚本逻辑。不同 SoC 如果启动布局不同，应扩展 `pack.sh` 或 bootloader 后端的 `write_bootloader()`，而不是手工维护镜像模板。

### 5. 构建阶段解耦

项目把构建拆成多个脚本：

| 脚本 | 职责 |
| --- | --- |
| `build_all.sh` | 总入口，参数解析、菜单、阶段调度、缓存判断、最终命名。 |
| `scripts/fetch.sh` | 根据板级配置下载外部源码。 |
| `scripts/mkbootloader.sh` | 调用 bootloader 后端构建和整理启动文件。 |
| `scripts/mklinux.sh` | 构建 kernel、收集产物、生成 kernel deb 包。 |
| `scripts/mkrootfs.sh` | 生成 Debian/Ubuntu rootfs tarball。 |
| `scripts/pack.sh` | 把 bootloader、kernel、rootfs、firmware 打包成可启动镜像。 |

这个拆分让单阶段调试更容易。例如：

- 只验证源码拉取：单独跑 `scripts/fetch.sh`。
- 只验证 kernel：跑 `build_all.sh -o yes`。
- 只验证 rootfs：删除 rootfs tarball 后重跑。
- 只验证镜像布局：复用已有 bootloader、kernel、rootfs 缓存后跑完整构建。

## 顶层目录规则

### `boards/`

板级配置目录。每个板卡一个 `.conf` 文件。

文件命名规则：

```text
boards/<board>.conf
```

其中 `<board>` 必须与 `build_all.sh -b <board>` 参数一致。

板级配置必须能被 shell `source`，因此里面可以定义变量、函数、case 分支，但要避免执行耗时动作。

典型内容：

```bash
BOARD_NAME="avaota-a1"
DEVICE_DTS="allwinner/sun55i-t527-avaota-a1"
ARCH="arm64"
KERNEL_BRANCH="bsp"
KERNEL_GCC="aarch64-linux-gnu-"
BOOTARGS="..."

case "${KERNEL_TARGET}" in
    bsp)
        LINUX_REPO="..."
        LINUX_BRANCH="..."
        LINUX_CONFIG="..."
        LINUX_PATHDIR="none"
        ;;
esac

setup_dhcp(){
    ...
}

BL_CONFIG="sunxi-syterkit"
...
```

关键规则：

- `ARCH` 影响 rootfs 架构、kernel 架构和输出文件名。
- `KERNEL_GCC` 必须与工具链前缀一致。
- `DEVICE_DTS` 必须能对应 kernel 安装出来的 dtb 路径。
- `BOOTARGS` 会写入 `extlinux.conf`，直接影响启动。
- `KERNEL_TARGET` 的每个可选值都必须在 `case` 中处理。
- `BL_CONFIG` 必须能对应 `scripts/lib/bootloader/bootloader-${BL_CONFIG}.sh`。
- `setup_dhcp()` 会覆盖 `mkrootfs.sh` 里的默认空实现。

### `os/`

发行版 rootfs 规则目录。

目录命名规则：

```text
os/<distro>/
```

当前支持：

```text
focal
jammy
noble
bullseye
bookworm
trixie
```

每个发行版目录的约定文件：

| 文件 | 作用 |
| --- | --- |
| `base-packages.list` | cli 和所有桌面镜像都会安装的基础包。 |
| `xfce-packages.list` | `-t xfce` 时追加安装。 |
| `gnome-packages.list` | `-t gnome` 时追加安装。 |
| `kde-packages.list` | `-t kde` 时追加安装。 |
| `lxqt-packages.list` | `-t lxqt` 时追加安装。 |
| `apt-list/sources.list` | 传统 apt sources.list 模板。 |
| `apt-list/*.sources` | deb822 格式 apt 源模板。 |

规则：

- 包列表是空格或换行分隔的 apt 包名。
- 包名必须存在于对应发行版和架构的 apt 源中。
- Ubuntu arm64 默认应使用 ports 源，例如 `http://ports.ubuntu.com`。
- Debian arm64 可使用 `http://deb.debian.org/debian`。
- 修改源模板时，应保留 `mkrootfs.sh` 里会替换的默认 URL 或 `VERSION` 占位符。

### `patches/`

源码补丁和覆盖文件目录。

当前主要有：

```text
patches/kernel/
patches/u-boot/
```

kernel 规则：

```text
patches/kernel/<LINUX_PATHDIR>/patches/*.patch
patches/kernel/<LINUX_PATHDIR>/files/*
```

`LINUX_PATHDIR` 来自 `boards/<board>.conf`。如果为 `none`，`mklinux.sh` 不应用 kernel patch。

U-Boot 规则：

```text
patches/u-boot/<BL_PATCHDIR>/*.patch
```

`BL_PATCHDIR` 来自板级配置。

补丁顺序规则：

- 当前脚本通过 `ls` 遍历补丁目录。
- 补丁文件应使用数字前缀保证顺序，例如 `0001-xxx.patch`。
- patch 默认用 `patch -p1` 应用。

维护建议：

- 每个 patch 只做一个清晰主题。
- DTS、defconfig 这类大文件也可以放到 `files/` 直接覆盖。
- 当上游版本升级时，应优先重放并清理旧 patch，而不是叠加更多临时修补。

### `scripts/`

构建逻辑目录。

顶层脚本：

```text
scripts/fetch.sh
scripts/mkbootloader.sh
scripts/mklinux.sh
scripts/mkrootfs.sh
scripts/pack.sh
```

库脚本：

```text
scripts/lib/bootloader/*.sh
scripts/lib/packages/*.sh
```

规则：

- 顶层脚本负责阶段动作。
- `scripts/lib/bootloader` 负责不同 bootloader 后端的差异。
- `scripts/lib/packages` 负责 Debian 包元数据生成。
- 脚本通过 `source` 共享变量，因此变量命名要避免冲突。
- 多数脚本假定当前目录是 `build_dir/`。

重要约定：

```bash
workspace=$(pwd)
```

大多数脚本用 `workspace` 表示当前构建目录，也就是 `build_dir`。因此不要随意从其他目录直接运行子脚本，除非你明确设置了相同目录结构。

### `target/`

目标系统静态文件目录。

主要子目录：

| 目录 | 作用 |
| --- | --- |
| `target/boot` | boot 分区模板和少量预置 boot 文件。 |
| `target/firmware` | 复制到 rootfs `/lib/firmware` 的固件。 |
| `target/overlays` | 可覆盖进 rootfs 的用户态文件集合。 |
| `target/packages` | 预置 Debian 包目录结构，可由脚本打包。 |
| `target/services` | 系统服务，例如首次启动扩容服务。 |

当前 `pack.sh` 明确使用：

- `target/boot/extlinux.conf`
- `target/boot/uInitrd`
- `target/firmware`
- `target/services/init-resize`

`target/packages` 和 `target/overlays` 当前在部分逻辑中存在，但不是所有路径都会主动打包或安装。使用前需要确认对应脚本是否调用。

规则：

- 无法从 apt 获取的固件放 `target/firmware`。
- 无法源码构建或暂时只能二进制分发的库可放 `target/packages`。
- rootfs 初始化脚本或 systemd service 放 `target/services`。
- bootloader 阶段需要复制进 boot 分区的模板放 `target/boot`。

### `doc/`

项目文档目录。

当前文档：

```text
doc/docker.md
doc/build-pipeline.md
doc/architecture.md
```

规则：

- Docker 编译环境使用说明放 `docker.md`。
- 编译流程细节放 `build-pipeline.md`。
- 项目架构、规则、扩展约定放本文档。
- 面向用户的简短命令可继续放 `README.md`。

### `build_dir/`

构建产物目录，不应提交。

`build_all.sh` 会自动创建。

典型内容：

```text
build_dir/linux
build_dir/atf
build_dir/sunxi-uboot
build_dir/sunxi-syterkit
build_dir/bootloader-<board>
build_dir/<board>-kernel-pkgs
build_dir/deb-data
build_dir/rootfs-<version>-<type>.tar.gz
build_dir/sdcard.img.xz
build_dir/AvaotaOS-*.img.xz
```

规则：

- 这是缓存和输出目录。
- 清理构建问题时优先清理这里。
- 不要把 `build_dir/` 里的源码改动当成长期维护方式，长期改动应转成 `patches/`。

## 脚本接口规则

### `build_all.sh`

职责：

- 解析 CLI 参数。
- 交互模式下显示 `dialog` 菜单。
- 读取板级配置。
- 打印当前配置。
- 创建并进入 `build_dir`。
- 按顺序调度 fetch、bootloader、kernel、rootfs、pack。
- 根据缓存判断是否跳过阶段。
- 最终重命名镜像。

规则：

- 所有非交互构建都应传完整参数，避免 CI 或 Docker 中卡在 `dialog`。
- `-b`、`-v`、`-t`、`-k`、`-g`、`-o` 建议总是显式传。
- `GITHUB_MIRROR` 不使用代理时传 `-i no`。
- 第一次构建不要传 `-l yes`。

### `scripts/fetch.sh`

职责：

- 根据 `BL_CONFIG` 下载 bootloader 相关源码。
- 根据 `LINUX_REPO`、`LINUX_BRANCH` 下载 Linux。
- 如果源码目录已存在，尝试更新或重建。

规则：

- 该脚本假定当前目录是 `build_dir`。
- GitHub 代理是简单 URL 前缀拼接，不是 git config 代理。
- Linux 目录固定为 `build_dir/linux`。
- bootloader 目录名称由 `BL_CONFIG` 决定。

### `scripts/mkbootloader.sh`

职责：

- 加载板级配置。
- 加载 bootloader 后端。
- 调用 `build_bootloader` 和 `apply_bootloader`。

bootloader 后端必须实现：

```bash
build_bootloader(){
    ...
}

apply_bootloader(){
    ...
}

write_bootloader(){
    ...
}
```

其中：

- `build_bootloader` 负责真正编译。
- `apply_bootloader` 负责整理 boot 分区需要的文件。
- `write_bootloader` 负责把平台启动二进制写进磁盘镜像。

### `scripts/mklinux.sh`

职责：

- 应用 kernel patch。
- 编译 kernel。
- 安装 dtb、Image、modules、headers、libc headers。
- 生成 kernel deb 包。

规则：

- `LINUX_CONFIG` 必须是 kernel 源码中可用的 defconfig。
- 如果 `build_dir/user_defconfig` 存在，会优先使用它。
- `USE_CCACHE=yes` 时，`MAKE` 会变成 `ccache make`。
- `.done` 只记录 `LINUX_CONFIG`，不记录 commit 或 patch hash。

### `scripts/mkrootfs.sh`

职责：

- 根据发行版和系统类型组合 apt 包列表。
- 用 `mmdebstrap` 创建 rootfs。
- 写 apt 源。
- bind mount `/dev`、`/proc`、`/sys`。
- 调用板级 `setup_dhcp()`。
- 安装首次启动扩容服务。
- 设置 hostname、fstab、sudoers。
- 打包成 `rootfs-<version>-<type>.tar.gz`。

规则：

- 需要 root 权限。
- 需要可用 apt 源。
- 目标架构由板级 `ARCH` 决定。
- chroot 阶段失败时要确保挂载点被卸载。

### `scripts/pack.sh`

职责：

- 创建最终磁盘镜像。
- 分区并格式化。
- 解包 rootfs。
- 安装 kernel deb。
- 复制 bootloader 和 firmware。
- 创建用户。
- 调用 bootloader 后端写启动代码。
- 压缩镜像。

规则：

- 需要 root 权限和 loop/device mapper 能力。
- Docker 中必须使用 `--privileged`。
- 镜像大小估算依赖 rootfs tarball、kernel deb data 和固定冗余空间。
- bootloader 写入位置由后端决定。

## 配置变量规则

板级配置中的变量可以分为 5 类。

### 基本板卡变量

| 变量 | 必填 | 说明 |
| --- | --- | --- |
| `BOARD_NAME` | 是 | 板卡名称，常用于 hostname。 |
| `DEVICE_DTS` | 是 | extlinux 中使用的 dtb 路径，不含 `.dtb` 后缀。 |
| `ARCH` | 是 | 目标架构，例如 `arm64`。 |
| `BOOTARGS` | 是 | kernel cmdline。 |

### Kernel 变量

| 变量 | 必填 | 说明 |
| --- | --- | --- |
| `KERNEL_BRANCH` | 是 | 可选 kernel target 列表，逗号分隔。 |
| `KERNEL_GCC` | 是 | 交叉编译工具链前缀。 |
| `LINUX_REPO` | 是 | Linux 源码仓库。 |
| `LINUX_BRANCH` | 是 | Linux 分支或 tag。 |
| `LINUX_CONFIG` | 是 | kernel defconfig。 |
| `LINUX_PATHDIR` | 是 | kernel patch 目录名，或 `none`。 |

### Bootloader 变量

| 变量 | 说明 |
| --- | --- |
| `BL_CONFIG` | bootloader 后端名，例如 `sunxi-syterkit`。 |
| `SYTERKIT_REPO` | SyterKit 仓库。 |
| `SYTERKIT_BRANCH` | SyterKit 分支。 |
| `SYTERKIT_TYPE` | SyterKit 输出类型。 |
| `UBOOT_REPO` | U-Boot 仓库。 |
| `UBOOT_BRANCH` | U-Boot 分支。 |
| `ATF_REPO` | ATF 仓库。 |
| `ATF_BRANCH` | ATF 分支。 |
| `BL_CONF` | U-Boot defconfig。 |
| `BL_PATCHDIR` | U-Boot patch 目录。 |

### Rootfs 变量和函数

| 名称 | 说明 |
| --- | --- |
| `setup_dhcp()` | 在 rootfs chroot 阶段配置网络。 |

`setup_dhcp()` 是函数，不是变量。因为不同发行版网络系统差异较大，当前项目通过 shell 函数让每个板卡自己处理。

### 输出命名变量

| 变量 | 来源 | 用途 |
| --- | --- | --- |
| `AVA_VERSION` | 根目录 `VERSION` | 最终镜像名。 |
| `VERSION` | `-v` 参数 | 发行版代号。 |
| `TYPE` | `-t` 参数 | 系统类型。 |
| `ARCH` | 板级配置 | 架构字段。 |
| `BOARD` | `-b` 参数 | 板卡字段。 |

最终镜像命名规则：

```text
AvaotaOS-<AVA_VERSION>-<VERSION>-<TYPE>-<ARCH>-<BOARD>.img.xz
```

## 缓存规则

项目使用简单文件和目录判断缓存。

| 缓存 | 判断方式 | 跳过内容 |
| --- | --- | --- |
| bootloader | `bootloader-<BOARD>/.done` 内容等于 `BOARD` | 跳过 bootloader 构建。 |
| kernel | `<BOARD>-kernel-pkgs/.done` 内容等于 `LINUX_CONFIG` | 跳过 kernel 构建。 |
| rootfs | `rootfs-<VERSION>-<TYPE>.tar.gz` 存在 | 跳过 rootfs 构建。 |
| source | `-l yes` | 跳过源码拉取。 |

需要注意：

- 缓存不检查源码 commit。
- 缓存不检查 patch 内容。
- 缓存不检查包列表内容。
- 缓存不检查 `BOOTARGS` 或 `DEVICE_DTS`。
- 缓存不检查 `target/firmware` 变化。

因此以下情况建议手动清理缓存：

| 修改内容 | 建议清理 |
| --- | --- |
| bootloader 源码、补丁、bootargs、extlinux 模板 | `build_dir/bootloader-<BOARD>` 和对应 bootloader bin |
| kernel repo、branch、patch、defconfig | `build_dir/<BOARD>-kernel-pkgs`、`build_dir/deb-data`，必要时清理 `build_dir/linux` |
| rootfs 包列表、apt 源模板、首次启动服务 | `build_dir/rootfs-<VERSION>-<TYPE>.tar.gz` |
| firmware | 重新跑 `pack.sh` 阶段，必要时删除最终镜像 |

## 扩展规则

### 新增板卡

新增板卡的最小工作：

1. 新增 `boards/<board>.conf`。
2. 确定 SoC 启动链。
3. 确定 kernel 来源和 defconfig。
4. 确定 dtb 名称。
5. 确定 rootfs 网络配置方式。
6. 确定 bootloader 后端。
7. 补齐补丁和固件。
8. 验证 kernel-only 构建。
9. 验证完整镜像启动。

新增板卡时最容易出错的地方：

- `DEVICE_DTS` 和实际 dtb 安装路径不一致。
- U-Boot 或 SyterKit 输出文件路径不一致。
- bootloader 写入偏移不适合目标 SoC。
- rootfs 的 console 与 `BOOTARGS` 不匹配。
- 网卡命名和网络配置不匹配。

### 新增 kernel target

在现有板卡增加一个 kernel target，需要改：

```bash
KERNEL_BRANCH="bsp,mainline,newtarget"

case "${KERNEL_TARGET}" in
    newtarget)
        LINUX_REPO="..."
        LINUX_BRANCH="..."
        LINUX_CONFIG="..."
        LINUX_PATHDIR="..."
        ;;
esac
```

如果 `LINUX_PATHDIR` 不是 `none`，还要新增：

```text
patches/kernel/<LINUX_PATHDIR>/patches
patches/kernel/<LINUX_PATHDIR>/files
```

规则：

- target 名称要短且稳定。
- defconfig 要随 patch 或 files 一起维护。
- 同一板卡多个 kernel target 输出的 `.done` 只按 `LINUX_CONFIG` 判断，注意缓存冲突。

### 新增 bootloader 后端

新增后端需要创建：

```text
scripts/lib/bootloader/bootloader-<backend>.sh
```

并实现：

```bash
build_bootloader(){
}

apply_bootloader(){
}

write_bootloader(){
}
```

然后在板级配置中设置：

```bash
BL_CONFIG="<backend>"
```

规则：

- `build_bootloader` 只负责编译。
- `apply_bootloader` 只负责整理 boot 分区文件和中间 bootloader bin。
- `write_bootloader` 只负责写入最终镜像，不应重新编译。
- 后端脚本应尽量复用 `DEVICE_DTS`、`BOOTARGS`、`BOARD`。

### 新增发行版

新增发行版需要创建：

```text
os/<distro>/base-packages.list
os/<distro>/xfce-packages.list
os/<distro>/gnome-packages.list
os/<distro>/kde-packages.list
os/<distro>/lxqt-packages.list
os/<distro>/apt-list/*
```

还需要修改 `mkrootfs.sh`：

- 判断该 distro 属于 Ubuntu 还是 Debian。
- 设置 apt components。
- 设置 apt source 模板写入规则。

还需要修改 `build_all.sh` 的交互菜单，让用户能选到该发行版。

### 新增系统类型

新增 `TYPE` 需要：

1. 增加 `os/<distro>/<type>-packages.list`。
2. 修改 `build_all.sh` 交互菜单。
3. 确认 `mkrootfs.sh` 会读取该文件。
4. 评估镜像大小估算是否足够。

例如新增 `server` 类型，应补齐：

```text
os/jammy/server-packages.list
os/noble/server-packages.list
...
```

### 新增预置软件或闭源库

优先级建议：

1. apt 官方包：加到 `os/<distro>/*.list`。
2. 可源码构建的软件：新增构建脚本，并在 rootfs 阶段或 pack 阶段安装。
3. 自制 deb：放到 `target/packages` 并确保脚本会打包和安装。
4. 简单文件覆盖：放到 `target/overlays`，并确保有脚本复制。
5. 固件：放到 `target/firmware`。

不要把大量二进制直接散落在脚本目录或根目录。

## 命名规则

### 板卡名

推荐格式：

```text
vendor-board
```

例如：

```text
avaota-a1
avaota-c1
dshanpi-a1
```

板卡名会同时用于：

- `boards/<board>.conf`
- `bootloader-<board>`
- `<board>-kernel-pkgs`
- 最终镜像文件名

因此板卡名应避免空格、大写、特殊符号。

### patch 目录名

推荐格式：

```text
<board>-<kernel-version>
```

例如：

```text
avaota-c1-6.6.0
```

### patch 文件名

推荐格式：

```text
0001-short-description.patch
0002-short-description.patch
```

数字前缀用于保证应用顺序。

### 输出镜像名

固定规则：

```text
AvaotaOS-<AVA_VERSION>-<VERSION>-<TYPE>-<ARCH>-<BOARD>.img.xz
```

这个名字同时表达：

- 构建框架版本
- 发行版
- 系统类型
- 架构
- 板卡

## 权限和运行环境规则

构建必须具备 root 能力。原因：

- `mmdebstrap` 创建异架构 rootfs。
- `mount --bind /dev`。
- `mount -t proc`、`mount -t sysfs`。
- `chroot` 内执行 apt、systemctl、passwd。
- `losetup` 创建 loop 设备。
- `kpartx` 创建设备映射。
- `mkfs.vfat`、`mkfs.ext4` 格式化分区。
- `dd` 写入 bootloader。

Docker 运行规则：

```bash
docker run --rm -it --privileged \
  -v "$PWD":/workspace/AvaotaOS \
  -v "$PWD/build_dir":/workspace/AvaotaOS/build_dir \
  avaotaos-builder
```

`--privileged` 不是可选项，因为普通容器无法稳定使用 loop、device mapper 和 mount。

## 版本和可复现性规则

当前项目的可复现性由这些因素共同决定：

- 本仓库 commit。
- `VERSION` 文件内容。
- 外部源码仓库和分支。
- apt 镜像源状态。
- `os/<distro>/*.list` 包列表。
- `target/` 中的固件和二进制。
- 构建主机工具版本。

如果要做严格 release，建议记录：

```text
AvaotaOS git commit
Linux git commit
U-Boot git commit
ATF git commit
SyterKit git commit
发行版代号
apt mirror
构建命令
Docker image digest
```

当前脚本只记录最终文件名，不自动记录这些元数据。可以考虑后续在 `build_dir/` 写入 `build-info.txt`。

## 维护注意事项

### 不要把构建产物提交进仓库

不应提交：

```text
build_dir/
*.img
*.img.xz
rootfs-*.tar.gz
linux source tree
u-boot source tree
atf source tree
```

例外：

- 明确需要随仓库分发的固件。
- 明确需要随仓库分发的预编译用户态包。
- 无法通过公开方式获取且体积可接受的 boot 文件。

### 避免在脚本中硬编码板卡

通用逻辑应读取：

```bash
BOARD
ARCH
DEVICE_DTS
BOOTARGS
BL_CONFIG
LINUX_CONFIG
```

只有平台后端脚本中才应该出现特定 SoC 写入偏移或构建命令。

### 修改 shell 脚本后要注意 source 关系

很多脚本通过 `source` 共享变量和函数，修改时要注意：

- 变量是否会覆盖上层变量。
- 函数名是否冲突。
- 当前工作目录是否仍然正确。
- `set -e` 是否会让原本允许失败的命令提前退出。

### chroot 和 mount 要有清理路径

`mkrootfs.sh` 和 `pack.sh` 都涉及挂载。失败时如果没有清理，可能留下：

```text
build_dir/rootfs/dev
build_dir/rootfs/proc
build_dir/rootfs/sys
build_dir/rootfs_dir
/dev/mapper/loopXp1
/dev/mapper/loopXp2
/dev/loopX
```

脚本中已有 `trap 'UMOUNT_ALL' EXIT`，后续改动不要破坏这个清理路径。

### 缓存命中可能掩盖问题

如果你修改了配置但构建输出没有变化，优先检查是否命中缓存。

常用清理方式：

```bash
rm -rf build_dir/bootloader-<board>
rm -rf build_dir/<board>-kernel-pkgs
rm -rf build_dir/deb-data
rm -f build_dir/rootfs-<version>-<type>.tar.gz
rm -f build_dir/*.img build_dir/*.img.xz
```

不要盲目删除源码目录，除非确认需要重新拉取。

## 推荐开发流程

### 修改 rootfs 包

1. 修改 `os/<distro>/*.list`。
2. 删除对应 rootfs tarball。
3. 跑完整构建或只跑到 rootfs 阶段。
4. 检查 chroot apt 是否成功。
5. 烧录或挂载镜像验证软件是否存在。

### 修改 kernel

1. 在 `build_dir/linux` 中临时验证修改。
2. 确认可编译后生成 patch 或复制到 `patches/kernel/<path>/files`。
3. 清理 kernel deb 缓存。
4. 跑 `build_all.sh -o yes`。
5. 验证 deb 包内容。
6. 再跑完整镜像。

### 修改 bootloader

1. 在外部源码目录中临时验证。
2. 生成 U-Boot patch 或修改 bootloader 后端。
3. 清理 `bootloader-<board>` 缓存。
4. 重新打完整镜像。
5. 验证串口早期日志。

### 新增 firmware

1. 放入 `target/firmware` 的正确子目录。
2. 重新执行 pack 阶段或完整构建。
3. 启动后检查 `/lib/firmware`。
4. 检查 dmesg 中 firmware 加载日志。

## 项目的核心规则总结

可以把 AvaotaOS 的规则压缩成下面几条：

1. 板卡差异放 `boards/`。
2. 外部源码由 `fetch.sh` 拉取，不进仓库。
3. 源码改动用 `patches/` 表达。
4. rootfs 内容用 `os/` 包列表表达。
5. 固件和无法重建的目标文件放 `target/`。
6. 构建过程只写 `build_dir/`。
7. bootloader 后端必须提供 build、apply、write 三个动作。
8. kernel 产物统一打成 deb，再安装进 rootfs。
9. 最终镜像由脚本现场分区、格式化、安装和压缩。
10. Docker 构建环境必须 privileged 运行。

理解这 10 条，就能理解为什么这个仓库能比官方 SDK 小很多，也能知道后续扩平台、换 kernel、改 rootfs 时应该把改动放在哪里。

