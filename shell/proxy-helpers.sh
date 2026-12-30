# Source this file from ~/.bashrc or ~/.zshrc:
#   [ -f ~/.config/linux-workstation-ops/proxy-helpers.sh ] && source ~/.config/linux-workstation-ops/proxy-helpers.sh

_ops_load_proxy_cfg() {
  local cfg="${XDG_CONFIG_HOME:-$HOME/.config}/linux-workstation-ops/config.env"
  if [ -f "$cfg" ]; then
    # shellcheck disable=SC1090
    source "$cfg"
  fi
}

proxy_on() {
  _ops_load_proxy_cfg
  local host="${PROXY_HOST:-127.0.0.1}"
  local port="${1:-${PROXY_PORT:-7897}}"
  local no_p="${PROXY_NO_PROXY:-localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12}"
  local url="http://${host}:${port}"

  export http_proxy="$url"
  export https_proxy="$url"
  export all_proxy="socks5h://${host}:${port}"
  export HTTP_PROXY="$url"
  export HTTPS_PROXY="$url"
  export ALL_PROXY="socks5h://${host}:${port}"
  export no_proxy="$no_p"
  export NO_PROXY="$no_p"
  echo "Proxy ON -> $url (no_proxy=$no_p)"
}

proxy_off() {
  unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY
  echo "Proxy OFF"
}

proxy_status() {
  if [ -n "${http_proxy:-}${https_proxy:-}${all_proxy:-}" ]; then
    echo "Proxy ACTIVE:"
    echo "  http_proxy  = ${http_proxy:-}"
    echo "  https_proxy = ${https_proxy:-}"
    echo "  all_proxy   = ${all_proxy:-}"
    echo "  no_proxy    = ${no_proxy:-}"
  else
    echo "Proxy OFF"
  fi
}
