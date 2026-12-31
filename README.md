# xrdp-installer

用于在 Ubuntu `22.04` / `24.04` / `26.04`（含 LXC 与物理桌面）上一键安装支持 **H.264（`x264` + `openh264`）** 的 `xrdp` + `xorgxrdp`（参考 C-Nergy `xrdp-installer-1.6.1.sh`）。

## 快速安装（免 `git clone`）

在目标机 SSH 终端中执行（自动识别 Ubuntu 版本，从 GitHub Releases 拉取 `.deb` 并校验 SHA256）：

```bash
# 安装最新 Release（默认保留现有证书、使用新版 /etc/xrdp/startwm.sh）
curl -fsSL https://raw.githubusercontent.com/MmDawN/xrdp-installer/main/install-xrdp.sh | bash

# 同时将自签名证书重签为 10 年期（root:ssl-cert 640）
curl -fsSL https://raw.githubusercontent.com/MmDawN/xrdp-installer/main/install-xrdp.sh | bash -s -- --renew-cert

# 指定 Release tag
curl -fsSL https://raw.githubusercontent.com/MmDawN/xrdp-installer/main/install-xrdp.sh | bash -s -- --tag xrdp-v0.10.8-xorgxrdp-v0.10.5

# 通过 GitHub 加速前缀下载（免本地代理）
curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/MmDawN/xrdp-installer/main/install-xrdp.sh | bash -s -- --gh-proxy https://gh-proxy.com

# 通过本地 HTTP 代理下载（需先 export，确保管道两侧都生效）
export https_proxy=http://127.0.0.1:7890
curl -fsSL https://raw.githubusercontent.com/MmDawN/xrdp-installer/main/install-xrdp.sh | bash
```

使用本地已下载的 `.deb` 安装（不联网）：

```bash
bash install-xrdp.sh --debs-dir ./debs
```

### 常用参数

| 参数 | 说明 |
| --- | --- |
| `-r` / `--remove` | 停用并卸载 `xrdp` 与 `xorgxrdp`（保留 `/etc/xrdp` 证书与配置） |
| `--purge` | 完全清理（含 `-r`、删除 `/etc/xrdp`、脚本写入的规则、`./debs` 与 `./config-backup`） |
| `--renew-cert` | 重签 `/etc/xrdp/{cert,key}.pem`（默认 10 年，可用 `--cert-days` 调整） |
| `--gh-proxy <url>` | 为 Release `.deb` 下载加 GitHub 代理前缀（如 `https://gh-proxy.com`） |
| `--keep-startwm` | 安装后恢复备份的旧版 `/etc/xrdp/startwm.sh` |
| `--download-only` | 仅下载并校验 `.deb`，不安装 |
| `--no-restart` | 安装后不自动重启 `xrdp` 服务 |
| `--no-desktop-fixes` | 跳过 `grdctl`、`Xwrapper`、Polkit、`pam_env` 修复 |
| `--fix-theme` | 写入多会话冲突弹窗及 Ubuntu 24.04 GNOME 黑屏规避脚本 |

完整参数与环境变量见 `bash install-xrdp.sh --help`。

## 验证 H.264

```bash
xrdp -v | grep -E 'x264|openh264'
# 应看到 --enable-x264 和 --enable-openh264
```

## 其他

- **自行编译打包**：`git clone --recursive` 后执行 `SKIP_CLONE=1 bash build-xrdp-h264.sh`（产物在 `./debs/`）。
- **自动构建发布**：[.github/workflows/build-release.yml](.github/workflows/build-release.yml) 每日跟踪 `neutrinolabs/xrdp` 与 `neutrinolabs/xorgxrdp` 最新 tag 并发布 Release。
