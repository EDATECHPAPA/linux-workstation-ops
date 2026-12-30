#!/usr/bin/env bash
set -euo pipefail

UID_NUM="$(id -u)"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${UID_NUM}}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR}/bus}"
export DISPLAY="${DISPLAY:-:0}"
export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-0}"

for cfg in "${XDG_CONFIG_HOME:-$HOME/.config}/linux-workstation-ops/config.env" "$(dirname "$0")/../config.env"; do
  if [ -f "$cfg" ]; then
    # shellcheck disable=SC1090
    source "$cfg"
    break
  fi
done

export DESKFLOW_APP_ID="${DESKFLOW_APP_ID:-org.deskflow.deskflow}"
export DESKFLOW_PORT="${DESKFLOW_PORT:-24800}"
export DESKFLOW_PEER_SSH_HOST="${DESKFLOW_PEER_SSH_HOST:-peer-host}"
export DESKFLOW_PEER_IP="${DESKFLOW_PEER_IP:-192.0.2.10}"

exec python3 - "$@" << 'PY_EOF'
import os
import re
import shutil
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

CACHE_DIR = Path.home() / ".cache" / "deskflow-watch"
STATE_DIR = Path.home() / ".local" / "state"
LOG_FILE = STATE_DIR / "deskflow-watch.log"
APP_ID = os.environ.get("DESKFLOW_APP_ID", "org.deskflow.deskflow")
CONF_FILE = Path.home() / ".var" / "app" / APP_ID / "config" / "Deskflow" / "Deskflow.conf"
AUTOSTART_FILE = Path.home() / ".config" / "autostart" / f"{APP_ID}.desktop"
MAX_LOG_LINES = 200

PEER_HOST = os.environ.get("DESKFLOW_PEER_SSH_HOST", "peer-host")
PEER_IP = os.environ.get("DESKFLOW_PEER_IP", "192.0.2.10")
PORT = int(os.environ.get("DESKFLOW_PORT", "24800"))

CACHE_DIR.mkdir(parents=True, exist_ok=True)
STATE_DIR.mkdir(parents=True, exist_ok=True)

FLAG_WAIT_START = CACHE_DIR / "wait_local_start"
FLAG_PEER_DOWN = CACHE_DIR / "peer_down"
FLAG_PEER_OFFLINE_LOGGED = CACHE_DIR / "peer_offline"


def log_line(msg: str) -> None:
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    line = f"[{ts}] {msg}\n"
    existing = []
    if LOG_FILE.exists():
        existing = LOG_FILE.read_text(encoding="utf-8", errors="replace").splitlines(keepends=True)
    existing.append(line)
    if len(existing) > MAX_LOG_LINES:
        existing = existing[-MAX_LOG_LINES:]
    LOG_FILE.write_text("".join(existing), encoding="utf-8")


def send_notify(title: str, body: str, urgency: str = "normal", icon: str = "network-workgroup") -> bool:
    if shutil.which("notify-send"):
        try:
            res = subprocess.run(
                ["notify-send", "-a", "Deskflow 监控", "-u", urgency, "-i", icon, title, body],
                capture_output=True,
                text=True,
                timeout=5,
            )
            if res.returncode == 0:
                return True
            log_line(f"notify-send failed (rc={res.returncode}): {res.stderr.strip()}")
        except Exception as exc:
            log_line(f"notify-send exception: {exc}")

    if shutil.which("gdbus"):
        urg_byte = {"low": 0, "normal": 1, "critical": 2}.get(urgency, 1)
        try:
            res = subprocess.run(
                [
                    "gdbus", "call", "--session",
                    "--dest", "org.freedesktop.Notifications",
                    "--object-path", "/org/freedesktop/Notifications",
                    "--method", "org.freedesktop.Notifications.Notify",
                    "Deskflow 监控", "0", icon, title, body, "[]",
                    f'{{"urgency": <byte {urg_byte}>}}', "5000",
                ],
                capture_output=True,
                text=True,
                timeout=5,
            )
            if res.returncode == 0:
                return True
        except Exception as exc:
            log_line(f"gdbus notify exception: {exc}")
    return False


def local_processes() -> tuple[bool, bool]:
    try:
        out = subprocess.check_output(["ps", "-eo", "pid,args"], text=True, errors="replace")
    except Exception:
        return (False, False)
    gui, core = False, False
    for line in out.splitlines():
        if "deskflow-watch" in line:
            continue
        if re.search(r"(/app/bin/deskflow-core|deskflow-core)\s+server", line):
            core = True
        if re.search(r"(\bdeskflow\b|org\.deskflow\.deskflow)", line):
            gui = True
    return (gui, core)


def port_state() -> tuple[bool, bool]:
    listening, estab = False, False
    try:
        if subprocess.check_output(["ss", "-tlnH", f"sport = :{PORT}"], text=True, errors="replace").strip():
            listening = True
    except Exception:
        pass
    try:
        out_e = subprocess.check_output(
            ["ss", "-tnH", "state", "established", f"sport = :{PORT}"], text=True, errors="replace"
        )
        for line in out_e.splitlines():
            if PEER_IP in line:
                estab = True
                break
    except Exception:
        pass
    return (listening, estab)


def check_start_core_with_gui() -> str:
    if not CONF_FILE.exists():
        return "未找到 Deskflow.conf"
    txt = CONF_FILE.read_text(encoding="utf-8", errors="replace")
    m = re.search(r"^\s*startCoreWithGui\s*=\s*(\S+)", txt, re.MULTILINE)
    return m.group(1) if m else "未配置"


def is_peer_online() -> bool:
    try:
        p = subprocess.run(["ping", "-c", "1", "-W", "1", PEER_IP], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3)
        if p.returncode != 0:
            return False
    except Exception:
        return False
    try:
        s = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", PEER_HOST, "true"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
        return s.returncode == 0
    except Exception:
        return False


def launch_local_deskflow() -> None:
    subprocess.Popen(
        ["flatpak", "run", APP_ID],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        env=os.environ.copy(),
    )


def recover_peer() -> tuple[bool, str]:
    remote_cmd = (
        "set -e; "
        "pkill -x deskflow-core 2>/dev/null || true; "
        "pkill -x deskflow 2>/dev/null || true; "
        "sleep 1; "
        "if systemctl --user is-active app-deskflow@autostart.service >/dev/null 2>&1; then "
        "  systemctl --user restart app-deskflow@autostart.service; "
        "else "
        "  systemd-run --user --collect --unit=deskflow-watch-client /usr/bin/deskflow >/dev/null 2>&1 || "
        "  (nohup /usr/bin/deskflow >/dev/null 2>&1 </dev/null &); "
        "fi"
    )
    try:
        res = subprocess.run(
            ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", PEER_HOST, remote_cmd],
            capture_output=True,
            text=True,
            timeout=15,
        )
        if res.returncode != 0:
            return (False, res.stderr.strip() or f"ssh rc={res.returncode}")
        return (True, "restarted")
    except Exception as exc:
        return (False, str(exc))


def clear_alert_flags() -> list[str]:
    cleared = []
    for f in (FLAG_WAIT_START, FLAG_PEER_DOWN):
        if f.exists():
            f.unlink(missing_ok=True)
            cleared.append(f.name)
    FLAG_PEER_OFFLINE_LOGGED.unlink(missing_ok=True)
    return cleared


def print_status() -> None:
    gui, core = local_processes()
    listening, estab = port_state()
    peer_ok = True if estab else is_peer_online()
    alerts = [f.name for f in (FLAG_WAIT_START, FLAG_PEER_DOWN) if f.exists()]
    print(f"Deskflow 实时状态（本机 ↔ {PEER_HOST} / {PEER_IP}）：")
    print(f"- 本机 GUI ({APP_ID})             : {'运行中' if gui else '未运行'}")
    print(f"- 本机 Core Server                : {'运行中' if core else '未运行'}")
    print(f"- 本机 TCP {PORT} 监听            : {'LISTEN' if listening else '未监听'}")
    print(f"- 对端 ({PEER_IP}) 连接状态       : {'ESTABLISHED (已连通)' if estab else ('未连通 (对端在线)' if peer_ok else '未连通 (对端离线/关机)')}")
    print(f"- 开机自启配置 (~/.config/autostart): {'已配置' if AUTOSTART_FILE.exists() else '缺失'}")
    print(f"- 启动自动开启服务 (startCoreWithGui): {check_start_core_with_gui()}")
    print(f"- 当前去重告警标记                : {', '.join(alerts) if alerts else '无'}")


def run_check(force_recover: bool = False) -> None:
    gui, core = local_processes()
    listening, estab = port_state()

    if listening and estab:
        cleared = clear_alert_flags()
        if cleared:
            send_notify("Deskflow 已恢复连通", f"本机 {PORT} 监听正常，{PEER_HOST}（{PEER_IP}）已建立 ESTABLISHED 连接。")
            log_line(f"RECOVER: connected to {PEER_IP}:{PORT} (cleared {', '.join(cleared)})")
        elif force_recover:
            log_line("CHECK(--recover): already healthy (LISTEN + ESTABLISHED)")
        return

    if not gui and not core:
        log_line(f"HEAL[local]: Deskflow not running, launching flatpak {APP_ID}")
        launch_local_deskflow()
        time.sleep(6)
        gui, core = local_processes()
        listening, estab = port_state()
        if listening and estab:
            clear_alert_flags()
            send_notify("Deskflow 已自动拉起并连通", f"本机 Deskflow 已自动启动，且 {PEER_HOST} 已恢复连接。")
            log_line("RECOVER[local]: auto-launch succeeded and peer connected")
            return

    if not listening:
        if not FLAG_WAIT_START.exists() or force_recover:
            if send_notify(
                "Deskflow 需要手动确认启动",
                f"本机 Deskflow 已拉起，但 {PORT} 端口尚未监听；请在窗口中点击 Start 或允许 Wayland 输入共享授权。",
                urgency="normal",
                icon="dialog-information",
            ):
                FLAG_WAIT_START.write_text("wait_local_start\n", encoding="utf-8")
                log_line(f"ALERT[wait_local_start]: local Deskflow running but port {PORT} not listening")
        return

    FLAG_WAIT_START.unlink(missing_ok=True)

    if not is_peer_online():
        if not FLAG_PEER_OFFLINE_LOGGED.exists():
            FLAG_PEER_OFFLINE_LOGGED.write_text("offline\n", encoding="utf-8")
            log_line(f"INFO: peer {PEER_HOST} ({PEER_IP}) offline/unreachable, skipping alert")
        return

    FLAG_PEER_OFFLINE_LOGGED.unlink(missing_ok=True)
    if FLAG_PEER_DOWN.exists() and not force_recover:
        return

    log_line(f"HEAL[peer]: port {PORT} listening and {PEER_HOST} online but not ESTABLISHED; restarting peer client")
    ok, detail = recover_peer()
    if ok:
        time.sleep(5)
        _, estab_after = port_state()
        if estab_after:
            clear_alert_flags()
            send_notify("Deskflow 已恢复连通", f"已自动拉起 {PEER_HOST}（{PEER_IP}）客户端，键鼠共享恢复正常。")
            log_line("RECOVER[peer]: remote client restart restored ESTABLISHED connection")
            return
        detail = "restarted peer client but still no ESTABLISHED after 5s"

    if not FLAG_PEER_DOWN.exists() or force_recover:
        if send_notify(
            f"Deskflow 连接异常（{PEER_HOST} 未连通）",
            f"本机 {PORT} 监听正常且 {PEER_HOST} 在线，但自动恢复客户端失败（{detail}），请检查对端桌面。",
            urgency="critical",
            icon="dialog-warning",
        ):
            FLAG_PEER_DOWN.write_text(detail + "\n", encoding="utf-8")
            log_line(f"ALERT[peer_down]: {detail}")


def main() -> None:
    args = sys.argv[1:]
    if "--status" in args:
        print_status()
        return
    if "--test-notify" in args:
        ok = send_notify("Deskflow 监控已启用", "纯本机监控已就绪（定时巡检，断连自动恢复并按需提醒）。")
        log_line(f"TEST_NOTIFY: {'ok' if ok else 'failed'}")
        print(f"TEST_NOTIFY: {'OK' if ok else 'FAILED'}")
        return
    run_check(force_recover="--recover" in args)


if __name__ == "__main__":
    main()
PY_EOF
