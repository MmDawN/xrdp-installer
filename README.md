# xrdp-installer (H.264 Build)

基于 [C-Nergy `xrdp-installer-1.6.1.sh`](https://www.c-nergy.be/downloads/xRDP/xrdp-installer-1.6.1.zip) 的编译参数整理，用于在 Ubuntu 22.04 / 24.04 / 26.04（含 LXD 容器）上可复现地编译支持 **H.264（`x264` + `openh264`）** 的 `xrdp` 与 `xorgxrdp`，并与 `lxc-4124` 上验证可用的 `xrdp 0.10.6.1` 编译选项保持一致。

> 结构说明：`xrdp-installer` 为独立 Git 仓库，并已将 `neutrinolabs/xrdp`（`v0.10.8`）与 `neutrinolabs/xorgxrdp`（`v0.10.5`）作为 submodule 引入；克隆时请使用 `git clone --recursive` 或克隆后执行 `git submodule update --init --recursive`。

## 用法

### 1. 仅编译打包 `.deb`（推荐先用，不中断当前 RDP 会话）

```bash
# 如容器内需要通过代理访问 GitHub，先执行 clashctl on
bash build-xrdp-h264.sh --build-only
```

生成的 `.deb` 包位于当前目录下的 `./debs/`（可用 `OUT_DIR` 自定义）。

### 2. 编译并安装（默认使用新版 `/etc/xrdp/startwm.sh`）

```bash
bash build-xrdp-h264.sh --install
```

安装完成后会：
- 自动备份原有 `/etc/xrdp/` 配置到 `$BUILD_DIR/config-backup/`，默认使用 `xrdp` 新版 `/etc/xrdp/startwm.sh`（如需保留旧版可传 `KEEP_STARTWM=1`）；
- 配置非 root `xrdp` 运行用户/组与 `rsakeys.ini` 权限（与 `xrdp-installer-1.6.1.sh` 一致）；
- 重新加载 systemd 并重启 `xrdp-sesman` / `xrdp`（可用 `RESTART_SERVICE=0` 跳过自动重启）。

### 3. 使用本地已拉取的源码离线编译（不重新 clone）

```bash
# 方式 A：直接指定本地源码目录（不会删除或覆盖原目录）
XRDP_SRC_DIR=/path/to/xrdp XORGXRDP_SRC_DIR=/path/to/xorgxrdp \
  bash build-xrdp-h264.sh --build-only

# 方式 B：复用 $BUILD_DIR/xrdp 和 $BUILD_DIR/xorgxrdp
SKIP_CLONE=1 bash build-xrdp-h264.sh --build-only
```

版本号会自动从 `XRDP_TAG` / `XORGXRDP_TAG`、`git describe --tags` 或 `configure.ac` 读取。

### 4. 在其他同版本目标机安装已打包的 `.deb`（免重复编译）

```bash
bash build-xrdp-h264.sh --install-debs ./debs
```

会自动使用 `apt-get install` 补齐运行时依赖，并复用同一套配置备份、非 root `xrdp` 权限、`DESKTOP_FIXES`、`KEEP_STARTWM` 与服务重启逻辑。

## 常用环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `XRDP_TAG` | 最新稳定 release tag | 固定 `neutrinolabs/xrdp` 版本，例如 `v0.10.6.1` |
| `XORGXRDP_TAG` | 最新稳定 release tag | 固定 `neutrinolabs/xorgxrdp` 版本，例如 `v0.10.5` |
| `XRDP_SRC_DIR` | 空 | 使用本地已有 `xrdp` 源码目录，跳过拉取与清理 |
| `XORGXRDP_SRC_DIR` | 空 | 使用本地已有 `xorgxrdp` 源码目录，跳过拉取与清理 |
| `SKIP_CLONE` | `0` | 设为 `1` 时直接复用 `$BUILD_DIR/xrdp` 与 `$BUILD_DIR/xorgxrdp` |
| `BUILD_DIR` | `$PWD`（当前目录） | 源码拉取与编译工作目录 |
| `OUT_DIR` | `$BUILD_DIR/debs` | `.deb` 包输出目录 |
| `JOBS` | `min(nproc, 16)` | `make` 并行度 |
| `NON_ROOT_XRDP` | `1` | 安装时启用非 root `xrdp` 运行账号配置 |
| `KEEP_STARTWM` | `0` | 设为 `1` 时恢复安装前备份的 `/etc/xrdp/startwm.sh` |
| `RENEW_CERT` | `0` | 设为 `1`（或传 `--renew-cert`）在安装时重签 `/etc/xrdp/{cert,key}.pem` 自签名证书并设为 `root:ssl-cert 640` |
| `CERT_DAYS` | `3650` | `RENEW_CERT=1` 时的证书有效天数（默认 10 年） |
| `DESKTOP_FIXES` | `1` | 安装时自动应用 `grdctl`（仅 GNOME）、`Xwrapper`、Polkit（含 `colord`/`flatpak`/KDE）、`pam_env` 修复；在无 GNOME/Polkit 的容器里自动跳过 |
| `FIX_THEME` | `0` | 设为 `1`（或传 `--fix-theme`）写入多会话冲突弹窗及 Ubuntu 24.04 GNOME 黑屏规避脚本 |
| `INSTALL_GNOME_TWEAKS` | `0` | 设为 `1`（或传 `--gnome-tweaks`）在 GNOME 环境下自动安装 `gnome-tweaks` |
| `RESTART_SERVICE` | `1` | 安装完成后是否自动重启 `xrdp` 服务 |
| `SKIP_DEPS` | `0` | 设为 `1` 时跳过 `apt-get install` 依赖安装 |

## 验证 H.264 已编入

```bash
xrdp -v | grep -E 'x264|openh264'
```

应能看到：

```text
--enable-x264
--enable-openh264
```

## 自动构建与 Release（GitHub Actions）

工作流位于 [.github/workflows/build-release.yml](.github/workflows/build-release.yml)：

- 每日定时检查 `neutrinolabs/xrdp` 与 `neutrinolabs/xorgxrdp` 最新稳定 release tag（也支持手动 `workflow_dispatch` 指定 tag 或强制重编）；
- 若对应 `xrdp-<tag>-xorgxrdp-<tag>` Release 尚未存在，自动在 `ubuntu:22.04` / `ubuntu:24.04` / `ubuntu:26.04` 容器中复用 `build-xrdp-h264.sh --build-only` 编译打包；
- 自动生成 `SHA256SUMS.txt` 并发布到 GitHub Releases，文件名附加 `_ubuntu<版本>.deb` 便于按系统下载。
