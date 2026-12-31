# xrdp-installer (H.264 Build & Remote Installer)

基于 [C-Nergy `xrdp-installer-1.6.1.sh`](https://www.c-nergy.be/downloads/xRDP/xrdp-installer-1.6.1.zip) 的编译参数整理，拆分为**构建**与**安装**两个独立脚本：

- **[`install-xrdp.sh`](install-xrdp.sh)**：目标机安装脚本。支持**免 `git clone`** 直接按本机 Ubuntu 版本从 GitHub Releases 拉取 `.deb`、校验 `SHA256SUMS.txt` 并完成安装与后置配置；也支持 `--debs-dir` 安装本地包。
- **[`build-xrdp-h264.sh`](build-xrdp-h264.sh)**：纯构建打包脚本，只负责编译生成支持 **H.264（`x264` + `openh264`）** 的 `xrdp` 与 `xorgxrdp` `.deb` 包，不修改本机配置、不重启服务。

> 结构说明：`xrdp-installer` 为独立 Git 仓库，并已将 `neutrinolabs/xrdp`（`v0.10.8`）与 `neutrinolabs/xorgxrdp`（`v0.10.5`）作为 submodule 引入；本地源码构建时请使用 `git clone --recursive`。

## 1. 目标机安装（推荐，免 `git clone`）

```bash
# 自动识别本机 Ubuntu 版本（22.04 / 24.04 / 26.04），拉取最新 Release 并安装
curl -fsSL https://raw.githubusercontent.com/MmDawN/xrdp-installer/main/install-xrdp.sh | bash

# 同时重签 10 年期自签名证书（root:ssl-cert 640）
curl -fsSL https://raw.githubusercontent.com/MmDawN/xrdp-installer/main/install-xrdp.sh | bash -s -- --renew-cert

# 安装指定 Release tag
bash install-xrdp.sh --tag xrdp-v0.10.8-xorgxrdp-v0.10.5

# 安装本地已下载/编译的 .deb 包（不联网拉取）
bash install-xrdp.sh --debs-dir ./debs

# 仅下载并校验 .deb 包，不执行安装
bash install-xrdp.sh --download-only
```

### `install-xrdp.sh` 常用选项

| 选项 | 对应环境变量 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `--repo` | `REPO` | `MmDawN/xrdp-installer` | GitHub Release 仓库 |
| `--tag` | `RELEASE_TAG` | 最新 | 指定 Release tag |
| `--os` | `OS_VER` | 自动识别 | 覆盖 Ubuntu 版本（`22.04` / `24.04` / `26.04`） |
| `--debs-dir` | `DEBS_DIR` | 空 | 使用本地 `.deb` 目录（跳过下载） |
| `--out-dir` | `OUT_DIR` | `$PWD/debs` | 远程下载保存目录 |
| `--backup-dir` | `BACKUP_DIR` | `$PWD/config-backup` | 安装前 `/etc/xrdp/` 备份目录 |
| `--download-only` | `DOWNLOAD_ONLY` | `0` | 仅下载校验，不安装 |
| `--keep-startwm` | `KEEP_STARTWM` | `0` | 保留安装前的旧 `/etc/xrdp/startwm.sh` |
| `--renew-cert` | `RENEW_CERT` | `0` | 重签 `/etc/xrdp/{cert,key}.pem`（默认 10 年） |
| `--cert-days` | `CERT_DAYS` | `3650` | `--renew-cert` 的有效天数 |
| `--no-desktop-fixes` | `DESKTOP_FIXES=0` | 开启 | 跳过 `grdctl`、`Xwrapper`、Polkit、`pam_env` 修复 |
| `--no-non-root` | `NON_ROOT_XRDP=0` | 开启 | 跳过非 root `xrdp` 运行账号配置 |
| `--no-restart` | `RESTART_SERVICE=0` | 重启 | 安装后不自动重启 `xrdp` 服务 |
| `--fix-theme` | `FIX_THEME` | `0` | 写入多会话冲突弹窗及 Ubuntu 24.04 GNOME 规避脚本 |
| `--gnome-tweaks` | `INSTALL_GNOME_TWEAKS` | `0` | 在 GNOME 环境下自动安装 `gnome-tweaks` |

## 2. 本地构建打包（`build-xrdp-h264.sh`）

```bash
# 使用已拉取的 submodule 离线编译（产物位于 ./debs/）
SKIP_CLONE=1 bash build-xrdp-h264.sh

# 指定其他本地源码目录
XRDP_SRC_DIR=/path/to/xrdp XORGXRDP_SRC_DIR=/path/to/xorgxrdp bash build-xrdp-h264.sh

# 自动拉取上游最新稳定 tag 编译
bash build-xrdp-h264.sh
```

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `XRDP_TAG` / `XORGXRDP_TAG` | 最新稳定 release tag | 固定上游源码版本 |
| `XRDP_SRC_DIR` / `XORGXRDP_SRC_DIR` | 空 | 使用本地已有源码目录，跳过 clone 与清理 |
| `SKIP_CLONE` | `0` | 设为 `1` 时直接复用 `$BUILD_DIR/xrdp` 与 `$BUILD_DIR/xorgxrdp` |
| `BUILD_DIR` | `$PWD` | 构建工作目录 |
| `OUT_DIR` | `$BUILD_DIR/debs` | `.deb` 包输出目录 |
| `JOBS` | `min(nproc, 16)` | `make` 并行度 |
| `SKIP_DEPS` | `0` | 设为 `1` 时跳过 `apt-get install` 依赖安装 |

## 3. 验证 H.264 已编入

```bash
xrdp -v | grep -E 'x264|openh264'
```

应能看到：

```text
--enable-x264
--enable-openh264
```

## 4. 自动构建与 Release（GitHub Actions）

工作流位于 [.github/workflows/build-release.yml](.github/workflows/build-release.yml)：

- 每日定时检查 `neutrinolabs/xrdp` 与 `neutrinolabs/xorgxrdp` 最新稳定 release tag（支持手动 `workflow_dispatch` 指定 tag 或强制重编）；
- 若对应 `xrdp-<tag>-xorgxrdp-<tag>` Release 尚未存在，自动在 `ubuntu:22.04` / `ubuntu:24.04` / `ubuntu:26.04` 容器中调用 `build-xrdp-h264.sh` 打包；
- 自动生成 `SHA256SUMS.txt` 并发布到 GitHub Releases，文件名附加 `_ubuntu<版本>.deb`。
