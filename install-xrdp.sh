#!/usr/bin/env bash
# Standalone installer for H.264-enabled xrdp + xorgxrdp .deb packages on Ubuntu 22.04 / 24.04 / 26.04.
# Downloads matching .deb packages directly from GitHub Releases (no git clone needed),
# or installs pre-downloaded packages from a local directory via --debs-dir.
#
# Usage:
#   bash install-xrdp.sh                     # Fetch latest matching release from GitHub & install
#   bash install-xrdp.sh --tag <release-tag> # Fetch a specific release tag & install
#   bash install-xrdp.sh --debs-dir ./debs   # Install local .deb files without downloading
#   bash install-xrdp.sh --download-only     # Download & verify .deb files only (no install)
#   bash install-xrdp.sh --renew-cert        # Also regenerate a 10-year self-signed xrdp cert
#   bash install-xrdp.sh -r                  # Stop, disable and remove xrdp & xorgxrdp (keeps /etc/xrdp certs)
#   bash install-xrdp.sh --purge             # Full cleanup: purge packages, /etc/xrdp, helper rules & local debs
#
# Options:
#   -r, --remove          Stop, disable and remove xrdp & xorgxrdp packages (keeps /etc/xrdp)
#   --purge               Full cleanup (implies -r; removes /etc/xrdp, helper rules, ./debs & ./config-backup)
#   --repo <owner/name>   GitHub repo for releases (default: MmDawN/xrdp-installer)
#   --tag <tag>           Specific GitHub Release tag (default: latest)
#   --os <ver>            Override Ubuntu version suffix (e.g. 22.04, 24.04, 26.04)
#   --gh-proxy <prefix>   Optional GitHub download proxy prefix (e.g. https://gh-proxy.com)
#   --debs-dir <dir>      Use local directory containing .deb files (skips download)
#   --out-dir <dir>       Directory to save downloaded .deb files (default: ./debs)
#   --backup-dir <dir>    Directory to back up existing /etc/xrdp files (default: ./config-backup)
#   --download-only       Download and verify checksums without installing
#   --keep-startwm        Restore previous /etc/xrdp/startwm.sh after install
#   --renew-cert          Regenerate /etc/xrdp/{cert,key}.pem (root:ssl-cert 640)
#   --cert-days <days>    Validity in days when --renew-cert is set (default: 3650)
#   --no-desktop-fixes    Skip grdctl, Xwrapper, Polkit & pam_env fixes
#   --no-non-root         Skip non-root xrdp runtime_user/group setup
#   --no-restart          Do not restart xrdp services after install
#   --fix-theme           Write multi-session warning / Ubuntu 24.04 GNOME workaround
#   --gnome-tweaks        Install gnome-tweaks when GNOME is detected
#
# Matching env overrides:
#   REPO, RELEASE_TAG, OS_VER, GH_PROXY, DEBS_DIR, OUT_DIR, BACKUP_DIR, DOWNLOAD_ONLY,
#   KEEP_STARTWM, RENEW_CERT, CERT_DAYS, DESKTOP_FIXES, NON_ROOT_XRDP,
#   RESTART_SERVICE, FIX_THEME, INSTALL_GNOME_TWEAKS

set -euo pipefail

REPO="${REPO:-MmDawN/xrdp-installer}"
RELEASE_TAG="${RELEASE_TAG:-}"
OS_VER="${OS_VER:-}"
GH_PROXY="${GH_PROXY:-}"
DEBS_DIR="${DEBS_DIR:-}"
OUT_DIR="${OUT_DIR:-$PWD/debs}"
BACKUP_DIR="${BACKUP_DIR:-$PWD/config-backup}"
DOWNLOAD_ONLY="${DOWNLOAD_ONLY:-0}"
KEEP_STARTWM="${KEEP_STARTWM:-0}"
RENEW_CERT="${RENEW_CERT:-0}"
CERT_DAYS="${CERT_DAYS:-3650}"
DESKTOP_FIXES="${DESKTOP_FIXES:-1}"
NON_ROOT_XRDP="${NON_ROOT_XRDP:-1}"
RESTART_SERVICE="${RESTART_SERVICE:-1}"
FIX_THEME="${FIX_THEME:-0}"
INSTALL_GNOME_TWEAKS="${INSTALL_GNOME_TWEAKS:-0}"
REMOVE_MODE="${REMOVE_MODE:-0}"
PURGE_MODE="${PURGE_MODE:-0}"
DesktopVer="${XDG_CURRENT_DESKTOP:-}"

while [ $# -gt 0 ]; do
  case "$1" in
    -r|--remove|--uninstall)
      REMOVE_MODE=1
      shift
      ;;
    --purge)
      REMOVE_MODE=1
      PURGE_MODE=1
      shift
      ;;
    --repo)
      REPO="$2"
      shift 2
      ;;
    --tag)
      RELEASE_TAG="$2"
      shift 2
      ;;
    --os)
      OS_VER="$2"
      shift 2
      ;;
    --gh-proxy)
      GH_PROXY="$2"
      shift 2
      ;;
    --debs-dir)
      DEBS_DIR="$2"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="$2"
      shift 2
      ;;
    --backup-dir)
      BACKUP_DIR="$2"
      shift 2
      ;;
    --download-only)
      DOWNLOAD_ONLY=1
      shift
      ;;
    --keep-startwm)
      KEEP_STARTWM=1
      shift
      ;;
    --renew-cert)
      RENEW_CERT=1
      shift
      ;;
    --cert-days)
      CERT_DAYS="$2"
      shift 2
      ;;
    --no-desktop-fixes)
      DESKTOP_FIXES=0
      shift
      ;;
    --no-non-root)
      NON_ROOT_XRDP=0
      shift
      ;;
    --no-restart)
      RESTART_SERVICE=0
      shift
      ;;
    --fix-theme)
      FIX_THEME=1
      shift
      ;;
    --gnome-tweaks)
      INSTALL_GNOME_TWEAKS=1
      shift
      ;;
    -h|--help)
      sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument: $1" >&2
      echo "Run with --help for usage." >&2
      exit 1
      ;;
  esac
done

log() { echo "[$(date '+%H:%M:%S')] $*"; }

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: Required command not found: $1" >&2
    exit 1
  fi
}

detect_os() {
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_DESC="${PRETTY_NAME:-unknown}"
    if [ -z "$OS_VER" ]; then
      OS_VER="${VERSION_ID:-}"
    fi
  elif command -v lsb_release >/dev/null 2>&1; then
    OS_DESC="$(lsb_release -sd)"
    if [ -z "$OS_VER" ]; then
      OS_VER="$(lsb_release -sr)"
    fi
  else
    echo "ERROR: Unable to detect OS version. Pass --os 22.04|24.04|26.04." >&2
    exit 1
  fi

  case "$OS_VER" in
    22.04|24.04|26.04)
      log "Detected supported Ubuntu version: $OS_VER ($OS_DESC)"
      ;;
    *)
      log "WARNING: OS version '$OS_VER' ($OS_DESC) is not in the standard release matrix (22.04/24.04/26.04)."
      ;;
  esac
}

download_release_debs() {
  require_cmd curl
  require_cmd python3

  local api_url
  if [ -n "$RELEASE_TAG" ]; then
    api_url="https://api.github.com/repos/${REPO}/releases/tags/${RELEASE_TAG}"
  else
    api_url="https://api.github.com/repos/${REPO}/releases/latest"
  fi

  log "Querying GitHub Release: $api_url"
  local meta
  meta="$(curl -fsSL "$api_url")"

  local parsed
  parsed="$(printf '%s' "$meta" | python3 -c '
import json, sys
os_ver = sys.argv[1]
data = json.load(sys.stdin)
tag = data.get("tag_name", "")
print("TAG\t" + tag)
for asset in data.get("assets") or []:
    name = asset.get("name", "")
    url = asset.get("browser_download_url", "")
    if name == "SHA256SUMS.txt" or name.endswith(f"_ubuntu{os_ver}.deb"):
        print(f"ASSET\t{name}\t{url}")
' "$OS_VER")"

  local tag_name=""
  local assets=()
  while IFS=$'\t' read -r kind f1 f2; do
    if [ "$kind" = "TAG" ]; then
      tag_name="$f1"
    elif [ "$kind" = "ASSET" ]; then
      assets+=("${f1}"$'\t'"${f2}")
    fi
  done <<< "$parsed"

  if [ -z "$tag_name" ]; then
    echo "ERROR: Could not parse release tag from $api_url" >&2
    exit 1
  fi

  mkdir -p "$OUT_DIR"
  DEBS_DIR="$(cd "$OUT_DIR" && pwd)"
  log "Downloading release $tag_name assets for Ubuntu $OS_VER into $DEBS_DIR ..."

  local downloaded_debs=()
  local has_sums=0
  local proxy_prefix="${GH_PROXY%/}"
  [ -n "$proxy_prefix" ] && log "Using GitHub download proxy prefix: $proxy_prefix"
  for entry in "${assets[@]}"; do
    local name url dl_url
    IFS=$'\t' read -r name url <<< "$entry"
    dl_url="$url"
    if [ -n "$proxy_prefix" ]; then
      dl_url="${proxy_prefix}/${url}"
    fi
    log "  -> $name"
    curl -fL --connect-timeout 15 --retry 2 -o "$DEBS_DIR/$name" "$dl_url"
    if [ "$name" = "SHA256SUMS.txt" ]; then
      has_sums=1
    else
      downloaded_debs+=("$name")
    fi
  done

  if [ "${#downloaded_debs[@]}" -eq 0 ]; then
    echo "ERROR: No matching *_ubuntu${OS_VER}.deb assets found in release $tag_name." >&2
    exit 1
  fi

  if [ "$has_sums" = "1" ] && command -v sha256sum >/dev/null 2>&1; then
    log "Verifying SHA256 checksums..."
    (
      cd "$DEBS_DIR"
      for f in "${downloaded_debs[@]}"; do
        grep -F "  $f" SHA256SUMS.txt
      done | sha256sum -c -
    )
  else
    log "WARNING: SHA256SUMS.txt not found; skipping checksum verification."
  fi
}

backup_config() {
  mkdir -p "$BACKUP_DIR"
  for f in /etc/xrdp/startwm.sh /etc/xrdp/xrdp.ini /etc/xrdp/sesman.ini /etc/xrdp/cert.pem /etc/xrdp/key.pem; do
    if [ -f "$f" ]; then
      sudo cp -a "$f" "$BACKUP_DIR/"
    fi
  done
  log "Backed up existing /etc/xrdp configs to $BACKUP_DIR"
}

install_debs() {
  if [ ! -d "$DEBS_DIR" ]; then
    echo "ERROR: DEBS_DIR does not exist: $DEBS_DIR" >&2
    exit 1
  fi
  local abs_dir
  abs_dir="$(cd "$DEBS_DIR" && pwd)"
  local debs=("$abs_dir"/*.deb)
  if [ ! -e "${debs[0]}" ]; then
    echo "ERROR: No .deb packages found in $abs_dir" >&2
    exit 1
  fi
  log "Installing packages from $abs_dir ..."
  sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
  # Prevent dpkg conffile prompts (fatal when piped via `curl ... | bash`)
  # and ensure ssl-cert / xserver-xorg-core are marked manual so autoremove keeps them
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    -o Dpkg::Options::="--force-confdef" \
    -o Dpkg::Options::="--force-confold" \
    "${debs[@]}"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    ssl-cert xserver-xorg-core >/dev/null || true
}

renew_xrdp_cert() {
  if [ "$RENEW_CERT" != "1" ]; then
    if [ -f /etc/xrdp/cert.pem ] && [ -f /etc/xrdp/key.pem ]; then
      return
    fi
    log "Missing /etc/xrdp/cert.pem or key.pem; generating a fallback self-signed certificate..."
  else
    log "Regenerating self-signed xrdp certificate (CN=$(hostname), ${CERT_DAYS} days)..."
  fi
  require_cmd openssl
  sudo mkdir -p /etc/xrdp
  sudo openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout /etc/xrdp/key.pem \
    -out /etc/xrdp/cert.pem \
    -days "$CERT_DAYS" \
    -subj "/CN=$(hostname)"
  sudo chown root:ssl-cert /etc/xrdp/key.pem
  sudo chmod 640 /etc/xrdp/key.pem
  sudo chmod 644 /etc/xrdp/cert.pem
}

check_grdctl() {
  if command -v grdctl >/dev/null 2>&1 && systemctl list-unit-files gnome-remote-desktop.service >/dev/null 2>&1; then
    log "GNOME Remote Desktop detected; moving its RDP ports to 3390/3391 and disabling..."
    sudo grdctl --system rdp disable || true
    sudo grdctl --system rdp set-port 3390 || true
    grdctl rdp disable || true
    grdctl rdp set-port 3391 || true
  fi
}

allow_console() {
  log "Configuring /etc/X11/Xwrapper.config (allowed_users=anybody)..."
  if [ -f /etc/X11/Xwrapper.config ]; then
    sudo sed -i 's/^allowed_users=console/allowed_users=anybody/' /etc/X11/Xwrapper.config
  else
    sudo tee /etc/X11/Xwrapper.config >/dev/null <<'EOF'
allowed_users=anybody
EOF
  fi
}

create_polkit() {
  if ! command -v pkaction >/dev/null 2>&1; then
    return
  fi
  local pkver
  pkver="$(pkaction --version | awk '{print $3}')"
  log "Configuring Polkit rules (pkaction version: $pkver)..."

  if [ "$(printf '%s\n' "0.106" "$pkver" | sort -V | head -n1)" = "0.106" ] && [ "$pkver" != "0.106" ]; then
    sudo mkdir -p /etc/polkit-1/rules.d
    if [ ! -f /etc/polkit-1/rules.d/45-allow-colord.rules ]; then
      sudo tee /etc/polkit-1/rules.d/45-allow-colord.rules >/dev/null <<'EOF'
polkit.addRule(function(action, subject) {
  if ((action.id == "org.freedesktop.color-manager.create-device" ||
       action.id == "org.freedesktop.color-manager.create-profile" ||
       action.id == "org.freedesktop.color-manager.delete-device" ||
       action.id == "org.freedesktop.color-manager.delete-profile" ||
       action.id == "org.freedesktop.color-manager.modify-device" ||
       action.id == "org.freedesktop.color-manager.modify-profile") &&
      (subject.isInGroup("users") || subject.isInGroup("sudo"))) {
    return polkit.Result.YES;
  }
});
EOF
    fi
    sudo tee /etc/polkit-1/rules.d/48-allow-flatpak.rules >/dev/null <<'EOF'
polkit.addRule(function(action, subject) {
  if (action.id == "org.freedesktop.Flatpak.modify-repo" &&
      subject.isInGroup("sudo")) {
    return polkit.Result.YES;
  }
});
EOF
    if [[ "$DesktopVer" == *"KDE"* ]]; then
      sudo tee /etc/polkit-1/rules.d/49-allow-KDE-Power.rules >/dev/null <<'EOF'
polkit.addRule(function(action, subject) {
  if (["org.freedesktop.login1.power-off",
       "org.freedesktop.login1.power-off-multiple-sessions",
       "org.freedesktop.login1.reboot",
       "org.freedesktop.login1.reboot-multiple-sessions"].indexOf(action.id) >= 0) {
    return polkit.Result.YES;
  }
});
EOF
      sudo tee /etc/polkit-1/rules.d/45-allow-networkmanager-xrdp.rules >/dev/null <<'EOF'
polkit.addRule(function(action, subject) {
  if ((action.id == "org.freedesktop.NetworkManager.network-control" ||
       action.id == "org.freedesktop.NetworkManager.wifi.scan") &&
      subject.isInGroup("sudo")) {
    return polkit.Result.YES;
  }
});
EOF
    fi
  else
    sudo mkdir -p /etc/polkit-1/localauthority/50-local.d
    sudo tee /etc/polkit-1/localauthority/50-local.d/45-allow-colord.pkla >/dev/null <<'EOF'
[Allow Colord all Users]
Identity=unix-user:*
Action=org.freedesktop.color-manager.create-device;org.freedesktop.color-manager.create-profile;org.freedesktop.color-manager.delete-device;org.freedesktop.color-manager.delete-profile;org.freedesktop.color-manager.modify-device;org.freedesktop.color-manager.modify-profile
ResultAny=no
ResultInactive=no
ResultActive=yes
EOF
    sudo tee /etc/polkit-1/localauthority/50-local.d/46-allow-update-repo.pkla >/dev/null <<'EOF'
[Allow Package Management all Users]
Identity=unix-user:*
Action=org.freedesktop.packagekit.system-sources-refresh;org.freedesktop.packagekit.system-network-proxy-configure
ResultAny=yes
ResultInactive=yes
ResultActive=yes
EOF
    sudo tee /etc/polkit-1/localauthority/50-local.d/48-allow-flatpak.pkla >/dev/null <<'EOF'
[Allow Flatpak Repo Modify]
Identity=unix-user:*
Action=org.freedesktop.Flatpak.modify-repo
ResultAny=yes
ResultInactive=yes
ResultActive=yes
EOF
    sudo tee /etc/polkit-1/localauthority/50-local.d/47-allow-networkd.pkla >/dev/null <<'EOF'
[Allow Network Control all Users]
Identity=unix-user:*
Action=org.freedesktop.NetworkManager.network-control
ResultAny=no
ResultInactive=no
ResultActive=yes
EOF
  fi
}

fix_env() {
  if [ -f /etc/pam.d/xrdp-sesman ]; then
    if ! grep -Fxq "session required pam_env.so readenv=1 user_readenv=0" /etc/pam.d/xrdp-sesman; then
      log "Adding pam_env.so to /etc/pam.d/xrdp-sesman..."
      sudo sed -i '1 a session required pam_env.so readenv=1 user_readenv=0' /etc/pam.d/xrdp-sesman
    fi
  fi
}

apply_fix_theme() {
  if [ "$FIX_THEME" != "1" ]; then
    return
  fi
  log "Applying multi-session warning & GNOME workaround..."
  sudo tee /etc/profile.d/90-xrdp-default-desktop.sh >/dev/null <<EOF
if [ -n "\$XRDP_SESSION" -a -z "\$DESKTOP_SESSION" ]; then
  if loginctl session-status \$(loginctl show-user \$USER | sed -n -e "s/Sessions=//p") 2>/dev/null | grep Leader: | grep -sqE "gdm|sddm|lightdm"; then
    if command -v xmessage >/dev/null 2>&1; then
      printf "You are locally logged on.\nTo Remote Connect, logout from local session first." | xmessage -title Warning -buttons Exit -default Exit:1 -center -fg gold -bg black -file -
    fi
    exit 1
  fi
  export DESKTOP_SESSION="${DESKTOP_SESSION:-}"
fi
EOF
  if [ "$OS_VER" = "24.04" ] && [[ "$DesktopVer" == *"GNOME"* ]]; then
    sudo mkdir -p /etc/xdg/autostart
    sudo tee /etc/xdg/autostart/workaround-xrdp.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=workaround for xrdp
Exec=sh -c 'if [ -n "$XRDP_SESSION" -a "$XDG_SESSION_TYPE" = "x11" ]; then sleep 2; timeout 0.5 xmessage -iconic x; fi'
EOF
  fi
}

install_gnome_tweaks() {
  if [ "$INSTALL_GNOME_TWEAKS" = "1" ] && [[ "$DesktopVer" == *"GNOME"* ]]; then
    log "Installing gnome-tweaks..."
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y gnome-tweaks
  fi
}

post_install_config() {
  if [ "$KEEP_STARTWM" = "1" ] && [ -f "$BACKUP_DIR/startwm.sh" ]; then
    log "KEEP_STARTWM=1, restoring previous /etc/xrdp/startwm.sh ..."
    sudo cp -a "$BACKUP_DIR/startwm.sh" /etc/xrdp/startwm.sh
    sudo chmod 755 /etc/xrdp/startwm.sh
  else
    log "Keeping new /etc/xrdp/startwm.sh from xrdp package (old copy backed up in $BACKUP_DIR)."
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

  renew_xrdp_cert

  if [ "$DESKTOP_FIXES" = "1" ]; then
    check_grdctl
    allow_console
    create_polkit
    fix_env
  fi
  apply_fix_theme
  install_gnome_tweaks

  sudo systemctl daemon-reload
  sudo systemctl enable xrdp.service xrdp-sesman.service >/dev/null

  if [ "$RESTART_SERVICE" = "1" ]; then
    log "Restarting xrdp services (existing RDP sessions may briefly disconnect)..."
    sudo systemctl restart xrdp-sesman.service xrdp.service
  else
    log "RESTART_SERVICE=0, skipping service restart."
  fi
}

remove_xrdp() {
  log "Stopping and disabling xrdp services..."
  sudo systemctl disable --now xrdp.service xrdp-sesman.service >/dev/null 2>&1 || true

  if [ "$PURGE_MODE" = "1" ]; then
    log "Purging xrdp and xorgxrdp packages..."
    sudo DEBIAN_FRONTEND=noninteractive apt-get purge -y xrdp xorgxrdp || true
    log "Removing /etc/xrdp and helper rule files created by this installer..."
    sudo rm -rf /etc/xrdp
    sudo rm -f \
      /etc/polkit-1/rules.d/48-allow-flatpak.rules \
      /etc/polkit-1/rules.d/49-allow-KDE-Power.rules \
      /etc/polkit-1/rules.d/45-allow-networkmanager-xrdp.rules \
      /etc/polkit-1/localauthority/50-local.d/45-allow-colord.pkla \
      /etc/polkit-1/localauthority/50-local.d/46-allow-update-repo.pkla \
      /etc/polkit-1/localauthority/50-local.d/47-allow-networkd.pkla \
      /etc/polkit-1/localauthority/50-local.d/48-allow-flatpak.pkla \
      /etc/profile.d/90-xrdp-default-desktop.sh \
      /etc/xdg/autostart/workaround-xrdp.desktop
    rm -rf "$OUT_DIR" "$BACKUP_DIR"
    sudo systemctl daemon-reload
    log "Done! xrdp has been purged (system user 'xrdp', 45-allow-colord.rules, Xwrapper.config and shared deps kept)."
  else
    log "Removing xrdp and xorgxrdp packages (preserving /etc/xrdp configs and certs)..."
    sudo DEBIAN_FRONTEND=noninteractive apt-get remove -y xrdp xorgxrdp || true
    sudo systemctl daemon-reload
    log "Done! xrdp and xorgxrdp have been removed. Use --purge for full cleanup."
  fi
}

main() {
  if [ "$REMOVE_MODE" = "1" ]; then
    remove_xrdp
    return
  fi

  detect_os

  if [ -z "$DEBS_DIR" ]; then
    download_release_debs
  fi

  if [ "$DOWNLOAD_ONLY" = "1" ]; then
    log "DOWNLOAD_ONLY=1, packages ready in $DEBS_DIR:"
    ls -lh "$DEBS_DIR"/*.deb 2>/dev/null || true
    return
  fi

  backup_config
  install_debs
  post_install_config

  echo
  log "Done! Verification:"
  xrdp -v | head -n 25 || true
}

main "$@"
