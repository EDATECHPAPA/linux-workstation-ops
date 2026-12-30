#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/linux-workstation-ops"
BIN_DIR="${HOME}/.local/bin"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
AUTOSTART_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/autostart"

usage() {
  cat << USAGE
Usage: ./install.sh [OPTIONS]

Modular, sudo-free installer for linux-workstation-ops.

Options:
  --usb-watch       Install usb-speed-watch.sh and enable systemd user timer
  --deskflow-watch  Install deskflow-watch.sh and enable systemd user timer
  --proxy-tunnel    Install clash-tunnel-remote.service (not auto-enabled until config.env is edited)
  --proxy-helpers   Install shell/proxy-helpers.sh into ~/.config/linux-workstation-ops/
  --desktop         Install Deskflow autostart .desktop template
  --all             Install all modules above
  -h, --help        Show this help message
USAGE
}

ensure_config() {
  mkdir -p "$CFG_DIR"
  if [ ! -f "$CFG_DIR/config.env" ]; then
    cp "$REPO_DIR/config.env.example" "$CFG_DIR/config.env"
    echo "[init] Created $CFG_DIR/config.env from template (edit it for your machine)."
  else
    echo "[keep] Existing $CFG_DIR/config.env preserved."
  fi
}

install_usb_watch() {
  ensure_config
  mkdir -p "$BIN_DIR" "$UNIT_DIR"
  install -m 0755 "$REPO_DIR/scripts/usb-speed-watch.sh" "$BIN_DIR/usb-speed-watch.sh"
  install -m 0644 "$REPO_DIR/systemd/user/usb-speed-watch.service" "$UNIT_DIR/usb-speed-watch.service"
  install -m 0644 "$REPO_DIR/systemd/user/usb-speed-watch.timer" "$UNIT_DIR/usb-speed-watch.timer"
  systemctl --user daemon-reload
  systemctl --user enable --now usb-speed-watch.timer
  echo "[ok] Installed & enabled usb-speed-watch.timer"
}

install_deskflow_watch() {
  ensure_config
  mkdir -p "$BIN_DIR" "$UNIT_DIR"
  install -m 0755 "$REPO_DIR/scripts/deskflow-watch.sh" "$BIN_DIR/deskflow-watch.sh"
  install -m 0644 "$REPO_DIR/systemd/user/deskflow-watch.service" "$UNIT_DIR/deskflow-watch.service"
  install -m 0644 "$REPO_DIR/systemd/user/deskflow-watch.timer" "$UNIT_DIR/deskflow-watch.timer"
  systemctl --user daemon-reload
  systemctl --user enable --now deskflow-watch.timer
  echo "[ok] Installed & enabled deskflow-watch.timer"
}

install_proxy_tunnel() {
  ensure_config
  mkdir -p "$UNIT_DIR"
  install -m 0644 "$REPO_DIR/systemd/user/clash-tunnel-remote.service" "$UNIT_DIR/clash-tunnel-remote.service"
  systemctl --user daemon-reload
  echo "[ok] Installed clash-tunnel-remote.service (edit $CFG_DIR/config.env, then run: systemctl --user enable --now clash-tunnel-remote.service)"
}

install_proxy_helpers() {
  ensure_config
  install -m 0644 "$REPO_DIR/shell/proxy-helpers.sh" "$CFG_DIR/proxy-helpers.sh"
  echo "[ok] Installed $CFG_DIR/proxy-helpers.sh"
  echo "     Add to ~/.bashrc or ~/.zshrc:"
  echo "       [ -f \"$CFG_DIR/proxy-helpers.sh\" ] && source \"$CFG_DIR/proxy-helpers.sh\""
}

install_desktop() {
  mkdir -p "$AUTOSTART_DIR"
  if [ ! -f "$AUTOSTART_DIR/org.deskflow.deskflow.desktop" ]; then
    install -m 0644 "$REPO_DIR/desktop/org.deskflow.deskflow.desktop" "$AUTOSTART_DIR/org.deskflow.deskflow.desktop"
    echo "[ok] Installed Deskflow autostart entry into $AUTOSTART_DIR/"
  else
    echo "[keep] Existing $AUTOSTART_DIR/org.deskflow.deskflow.desktop preserved."
  fi
}

if [ $# -eq 0 ]; then
  usage
  exit 0
fi

DO_USB=0; DO_DESKFLOW=0; DO_TUNNEL=0; DO_PROXY=0; DO_DESKTOP=0
for arg in "$@"; do
  case "$arg" in
    --usb-watch) DO_USB=1 ;;
    --deskflow-watch) DO_DESKFLOW=1 ;;
    --proxy-tunnel) DO_TUNNEL=1 ;;
    --proxy-helpers) DO_PROXY=1 ;;
    --desktop) DO_DESKTOP=1 ;;
    --all) DO_USB=1; DO_DESKFLOW=1; DO_TUNNEL=1; DO_PROXY=1; DO_DESKTOP=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
  esac
done

[ "$DO_USB" -eq 1 ] && install_usb_watch
[ "$DO_DESKFLOW" -eq 1 ] && install_deskflow_watch
[ "$DO_TUNNEL" -eq 1 ] && install_proxy_tunnel
[ "$DO_PROXY" -eq 1 ] && install_proxy_helpers
[ "$DO_DESKTOP" -eq 1 ] && install_desktop
