#!/usr/bin/env bash
# Reproducible H.264-enabled xrdp + xorgxrdp builder/packager for Ubuntu 22.04 / 24.04 / 26.04 (including LXC)
# Reference: C-Nergy xrdp-installer-1.6.1.sh (https://www.c-nergy.be/downloads/xRDP/xrdp-installer-1.6.1.zip)
# Matches the working xrdp 0.10.6.1 configure flags on lxc-4124.
#
# Usage:
#   bash build-xrdp-h264.sh                 # Build and install (.deb via checkinstall), preserving startwm.sh
#   bash build-xrdp-h264.sh --build-only    # Build .deb packages only, do NOT replace or restart running xrdp
#
# Optional env overrides:
#   XRDP_TAG=v0.10.6.1        Pin xrdp git tag (default: latest stable release tag)
#   XORGXRDP_TAG=v0.10.5      Pin xorgxrdp git tag (default: latest stable release tag)
#   XRDP_SRC_DIR=/path/xrdp   Use an existing local xrdp source tree (skips clone & delete)
#   XORGXRDP_SRC_DIR=/path/x  Use an existing local xorgxrdp source tree (skips clone & delete)
#   SKIP_CLONE=1              Reuse existing $BUILD_DIR/xrdp and $BUILD_DIR/xorgxrdp
#   BUILD_DIR="$PWD"          Working directory for git clones & build (default: current directory)
#   OUT_DIR="$BUILD_DIR/debs" Output directory for generated .deb packages
#   JOBS=16                   Parallel make jobs (default: min(nproc, 16))
#   NON_ROOT_XRDP=1           Apply non-root xrdp runtime_user/group config on install (default: 1)
#   RESTART_SERVICE=1         Restart xrdp services after install (default: 1)
#   SKIP_DEPS=0               Skip apt-get install of build prerequisites (default: 0)

set -euo pipefail

MODE="install"
for arg in "$@"; do
  case "$arg" in
    --build-only)
      MODE="build-only"
      ;;
    --install)
      MODE="install"
      ;;
    -h|--help)
      sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument: $arg" >&2
      echo "Run with --help for usage." >&2
      exit 1
      ;;
  esac
done

BUILD_DIR="${BUILD_DIR:-$PWD}"
OUT_DIR="${OUT_DIR:-$BUILD_DIR/debs}"
NON_ROOT_XRDP="${NON_ROOT_XRDP:-1}"
RESTART_SERVICE="${RESTART_SERVICE:-1}"
SKIP_DEPS="${SKIP_DEPS:-0}"
SKIP_CLONE="${SKIP_CLONE:-0}"
XRDP_TAG="${XRDP_TAG:-}"
XORGXRDP_TAG="${XORGXRDP_TAG:-}"
XRDP_SRC_DIR="${XRDP_SRC_DIR:-}"
XORGXRDP_SRC_DIR="${XORGXRDP_SRC_DIR:-}"

# Cap default parallelism at 16 to avoid memory spikes on 144/256-core hosts
DETECTED_JOBS="$(nproc 2>/dev/null || echo 4)"
if [ "$DETECTED_JOBS" -gt 16 ]; then
  DEFAULT_JOBS=16
else
  DEFAULT_JOBS="$DETECTED_JOBS"
fi
JOBS="${JOBS:-$DEFAULT_JOBS}"

log() { echo "[$(date '+%H:%M:%S')] $*"; }

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: Required command not found: $1" >&2
    exit 1
  fi
}

check_os() {
  if ! command -v lsb_release >/dev/null 2>&1; then
    echo "ERROR: lsb_release not found. Install lsb-release first." >&2
    exit 1
  fi
  OS_DESC="$(lsb_release -sd)"
  OS_REL="$(lsb_release -sr)"
  case "$OS_DESC" in
    *"Ubuntu 22.04"*|*"Ubuntu 24.04"*|*"Ubuntu 26.04"*|*"Ubuntu 26.10"*)
      log "Detected supported OS: $OS_DESC"
      ;;
    *)
      log "WARNING: $OS_DESC is not explicitly tested (tested target: Ubuntu 22.04/24.04/26.04). Continuing..."
      ;;
  esac
}

detect_xorg_dev() {
  local hwe_status
  hwe_status="$(dpkg-query -W -f='${Status}\n' "xserver-xorg-core-hwe-${OS_REL}" 2>/dev/null || true)"
  if [[ "$hwe_status" =~ installed$ ]]; then
    XORG_DEV_PKG="xserver-xorg-dev-hwe-${OS_REL}"
  else
    XORG_DEV_PKG="xserver-xorg-dev"
  fi
  log "Using Xorg dev package: $XORG_DEV_PKG"
}

install_prereqs() {
  if [ "$SKIP_DEPS" = "1" ]; then
    log "SKIP_DEPS=1, skipping apt prerequisite installation."
    return
  fi

  log "Installing xrdp H.264 build prerequisites..."
  sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    git curl jq ca-certificates build-essential checkinstall \
    autoconf automake libtool pkg-config nasm intltool \
    flex bison gettext libxml-parser-perl xsltproc python3-libxml2 \
    libssl-dev libpam0g-dev libfuse3-dev libjpeg-dev \
    libx11-dev libxfixes-dev libxrandr-dev \
    libmp3lame-dev libfdk-aac-dev libopus-dev libimlib2-dev \
    libopenh264-dev libx264-dev x264 \
    "$XORG_DEV_PKG"
}

latest_git_tag() {
  local repo_url="$1"
  git ls-remote --tags --refs --sort="v:refname" "$repo_url" \
    | awk -F/ '{print $NF}' \
    | grep -E '^v?[0-9]+\.[0-9]+(\.[0-9]+)*$' \
    | tail -n 1
}

detect_local_pkgver() {
  local src_dir="$1"
  local fallback="$2"
  local ver=""
  if [ -d "$src_dir/.git" ] && command -v git >/dev/null 2>&1; then
    ver="$(git -C "$src_dir" describe --tags --abbrev=0 2>/dev/null || true)"
  fi
  if [ -z "$ver" ] && [ -f "$src_dir/configure.ac" ]; then
    ver="$(sed -n 's/^AC_INIT(\[[^]]*\],[[:space:]]*\[\([^]]*\)\].*/\1/p' "$src_dir/configure.ac" | head -n 1)"
  fi
  if [ -z "$ver" ]; then
    ver="$fallback"
  fi
  printf '%s\n' "$ver"
}

clone_sources() {
  mkdir -p "$BUILD_DIR" "$OUT_DIR"

  # 1. Resolve xrdp source directory
  if [ -n "$XRDP_SRC_DIR" ]; then
    if [ ! -d "$XRDP_SRC_DIR" ]; then
      echo "ERROR: XRDP_SRC_DIR does not exist: $XRDP_SRC_DIR" >&2
      exit 1
    fi
    log "Using local xrdp source: $XRDP_SRC_DIR"
    [ -z "$XRDP_TAG" ] && XRDP_TAG="$(detect_local_pkgver "$XRDP_SRC_DIR" "0.0.0")"
  elif [ "$SKIP_CLONE" = "1" ]; then
    XRDP_SRC_DIR="$BUILD_DIR/xrdp"
    if [ ! -d "$XRDP_SRC_DIR" ]; then
      echo "ERROR: SKIP_CLONE=1 but $XRDP_SRC_DIR does not exist." >&2
      exit 1
    fi
    log "SKIP_CLONE=1, reusing existing xrdp source: $XRDP_SRC_DIR"
    [ -z "$XRDP_TAG" ] && XRDP_TAG="$(detect_local_pkgver "$XRDP_SRC_DIR" "0.0.0")"
  else
    XRDP_SRC_DIR="$BUILD_DIR/xrdp"
    if [ -z "$XRDP_TAG" ]; then
      XRDP_TAG="$(latest_git_tag https://github.com/neutrinolabs/xrdp.git)"
    fi
    if [ -z "$XRDP_TAG" ]; then
      echo "ERROR: Failed to resolve latest xrdp release tag from GitHub." >&2
      echo "Check network/proxy (e.g. clashctl on) or set XRDP_SRC_DIR / XRDP_TAG." >&2
      exit 1
    fi
    log "Cloning neutrinolabs/xrdp ($XRDP_TAG) ..."
    rm -rf "$XRDP_SRC_DIR"
    git clone --depth 1 --branch "$XRDP_TAG" --recursive \
      https://github.com/neutrinolabs/xrdp.git "$XRDP_SRC_DIR"
  fi

  # 2. Resolve xorgxrdp source directory
  if [ -n "$XORGXRDP_SRC_DIR" ]; then
    if [ ! -d "$XORGXRDP_SRC_DIR" ]; then
      echo "ERROR: XORGXRDP_SRC_DIR does not exist: $XORGXRDP_SRC_DIR" >&2
      exit 1
    fi
    log "Using local xorgxrdp source: $XORGXRDP_SRC_DIR"
    [ -z "$XORGXRDP_TAG" ] && XORGXRDP_TAG="$(detect_local_pkgver "$XORGXRDP_SRC_DIR" "0.0.0")"
  elif [ "$SKIP_CLONE" = "1" ]; then
    XORGXRDP_SRC_DIR="$BUILD_DIR/xorgxrdp"
    if [ ! -d "$XORGXRDP_SRC_DIR" ]; then
      echo "ERROR: SKIP_CLONE=1 but $XORGXRDP_SRC_DIR does not exist." >&2
      exit 1
    fi
    log "SKIP_CLONE=1, reusing existing xorgxrdp source: $XORGXRDP_SRC_DIR"
    [ -z "$XORGXRDP_TAG" ] && XORGXRDP_TAG="$(detect_local_pkgver "$XORGXRDP_SRC_DIR" "0.0.0")"
  else
    XORGXRDP_SRC_DIR="$BUILD_DIR/xorgxrdp"
    if [ -z "$XORGXRDP_TAG" ]; then
      XORGXRDP_TAG="$(latest_git_tag https://github.com/neutrinolabs/xorgxrdp.git)"
    fi
    if [ -z "$XORGXRDP_TAG" ]; then
      echo "ERROR: Failed to resolve latest xorgxrdp release tag from GitHub." >&2
      echo "Check network/proxy (e.g. clashctl on) or set XORGXRDP_SRC_DIR / XORGXRDP_TAG." >&2
      exit 1
    fi
    log "Cloning neutrinolabs/xorgxrdp ($XORGXRDP_TAG) ..."
    rm -rf "$XORGXRDP_SRC_DIR"
    git clone --depth 1 --branch "$XORGXRDP_TAG" --recursive \
      https://github.com/neutrinolabs/xorgxrdp.git "$XORGXRDP_SRC_DIR"
  fi
}

build_xrdp() {
  local pkgver="${XRDP_TAG#v}"
  local install_flag="--install=yes"
  [ "$MODE" = "build-only" ] && install_flag="--install=no"

  log "Configuring xrdp $pkgver (H.264: x264 + openh264)..."
  pushd "$XRDP_SRC_DIR" >/dev/null
  ./bootstrap
  ./configure \
    --with-systemdsystemunitdir=/usr/lib/systemd/system \
    --enable-ibus \
    --enable-jpeg \
    --enable-fuse \
    --enable-mp3lame \
    --enable-fdkaac \
    --enable-opus \
    --enable-rfxcodec \
    --enable-painter \
    --enable-pixman \
    --enable-utmp \
    --with-imlib2 \
    --with-freetype2 \
    --enable-x264 \
    --enable-openh264 \
    --enable-vsock

  log "Building xrdp with -j$JOBS ..."
  make -j"$JOBS"

  log "Packaging xrdp ($install_flag) with checkinstall..."
  sudo checkinstall --fstrans=0 "$install_flag" \
    --pkgname=xrdp \
    --pkgversion="$pkgver" \
    --pkgrelease=1 \
    --pakdir="$OUT_DIR" \
    --backup=no \
    --default
  popd >/dev/null
}

build_xorgxrdp() {
  local pkgver="${XORGXRDP_TAG#v}"
  local install_flag="--install=yes"
  [ "$MODE" = "build-only" ] && install_flag="--install=no"

  log "Configuring xorgxrdp $pkgver ..."
  pushd "$XORGXRDP_SRC_DIR" >/dev/null
  ./bootstrap
  ./configure

  log "Building xorgxrdp with -j$JOBS ..."
  make -j"$JOBS"

  log "Packaging xorgxrdp ($install_flag) with checkinstall..."
  sudo checkinstall --fstrans=0 "$install_flag" \
    --pkgname=xorgxrdp \
    --pkgversion="1:${pkgver}" \
    --pkgrelease=1 \
    --pakdir="$OUT_DIR" \
    --backup=no \
    --default
  popd >/dev/null
}

backup_config() {
  if [ "$MODE" != "install" ]; then
    return
  fi
  CONFIG_BACKUP="$BUILD_DIR/config-backup"
  mkdir -p "$CONFIG_BACKUP"
  for f in /etc/xrdp/startwm.sh /etc/xrdp/xrdp.ini /etc/xrdp/sesman.ini; do
    if [ -f "$f" ]; then
      sudo cp -a "$f" "$CONFIG_BACKUP/"
    fi
  done
  log "Backed up existing /etc/xrdp configs to $CONFIG_BACKUP"
}

post_install_config() {
  if [ "$MODE" != "install" ]; then
    return
  fi

  # Preserve clean existing startwm.sh (especially important on LXC XFCE setups)
  if [ -f "$BUILD_DIR/config-backup/startwm.sh" ]; then
    log "Restoring previous /etc/xrdp/startwm.sh ..."
    sudo cp -a "$BUILD_DIR/config-backup/startwm.sh" /etc/xrdp/startwm.sh
    sudo chmod 755 /etc/xrdp/startwm.sh
  fi

  if [ "$NON_ROOT_XRDP" = "1" ]; then
    log "Applying non-root xrdp runtime configuration..."
    if ! id -u xrdp >/dev/null 2>&1; then
      sudo adduser --system --group --no-create-home --disabled-password --disabled-login --home /run/xrdp xrdp
    fi
    sudo usermod -aG ssl-cert xrdp >/dev/null 2>&1 || true

    if [ -f /etc/xrdp/xrdp.ini ]; then
      sudo sed -i 's/^#runtime_user=xrdp/runtime_user=xrdp/' /etc/xrdp/xrdp.ini
      sudo sed -i 's/^#runtime_group=xrdp/runtime_group=xrdp/' /etc/xrdp/xrdp.ini
    fi
    if [ -f /etc/xrdp/sesman.ini ]; then
      sudo sed -i 's/^#SessionSockdirGroup=xrdp/SessionSockdirGroup=xrdp/' /etc/xrdp/sesman.ini
    fi
    if [ -f /etc/xrdp/rsakeys.ini ]; then
      sudo chmod 640 /etc/xrdp/rsakeys.ini
      sudo chown root:xrdp /etc/xrdp/rsakeys.ini
    fi
  fi

  sudo systemctl daemon-reload
  sudo systemctl enable xrdp.service xrdp-sesman.service >/dev/null

  if [ "$RESTART_SERVICE" = "1" ]; then
    log "Restarting xrdp services (existing RDP sessions may briefly disconnect)..."
    sudo systemctl restart xrdp-sesman.service xrdp.service
  else
    log "RESTART_SERVICE=0, skipping service restart."
  fi
}

main() {
  check_os
  require_cmd dpkg-query
  detect_xorg_dev
  install_prereqs
  require_cmd git
  require_cmd make
  require_cmd checkinstall

  backup_config
  clone_sources
  build_xrdp
  build_xorgxrdp
  post_install_config

  echo
  log "Done! Mode: $MODE"
  log "Generated packages in $OUT_DIR:"
  ls -lh "$OUT_DIR"/*.deb 2>/dev/null || true

  if [ "$MODE" = "install" ]; then
    echo
    log "Verification:"
    xrdp -v | head -n 25 || true
  fi
}

main "$@"
