#!/usr/bin/env bash
set -euo pipefail

UID_NUM="$(id -u)"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${UID_NUM}}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR}/bus}"

# Load optional user config
for cfg in "${XDG_CONFIG_HOME:-$HOME/.config}/linux-workstation-ops/config.env" "$(dirname "$0")/../config.env"; do
  if [ -f "$cfg" ]; then
    # shellcheck disable=SC1090
    source "$cfg"
    break
  fi
done

export MEDIA_ROOT="${MEDIA_ROOT:-/run/media/${USER}}"
export USB_MIN_GIB="${USB_MIN_GIB:-16}"
export USB_MIN_SPEED_MBPS="${USB_MIN_SPEED_MBPS:-5000}"

exec python3 - "$@" << 'PY_EOF'
import json
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime
from pathlib import Path

CACHE_DIR = Path.home() / ".cache" / "usb-speed-watch"
STATE_DIR = Path.home() / ".local" / "state"
LOG_FILE = STATE_DIR / "usb-speed-watch.log"
MAX_LOG_LINES = 200

MEDIA_ROOT = os.environ.get("MEDIA_ROOT", f"/run/media/{os.environ.get('USER', '')}").rstrip("/") + "/"
MIN_GIB = int(os.environ.get("USB_MIN_GIB", "16"))
MIN_SPEED = int(os.environ.get("USB_MIN_SPEED_MBPS", "5000"))
MIN_SECTORS = MIN_GIB * 1024 * 1024 * 1024 // 512

CACHE_DIR.mkdir(parents=True, exist_ok=True)
STATE_DIR.mkdir(parents=True, exist_ok=True)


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


def send_notify(title: str, body: str, urgency: str = "normal", icon: str = "drive-harddisk-usb") -> bool:
    if shutil.which("notify-send"):
        try:
            res = subprocess.run(
                ["notify-send", "-a", "USB 速率监控", "-u", urgency, "-i", icon, title, body],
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
                    "USB 速率监控", "0", icon, title, body, "[]",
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


def read_mounts() -> dict:
    mounts = {}
    try:
        with open("/proc/mounts", "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                parts = line.split()
                if len(parts) < 4:
                    continue
                dev, mp, _fstype, opts = parts[0], parts[1], parts[2], parts[3]
                mp = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), mp)
                if dev.startswith("/dev/"):
                    mounts[os.path.realpath(dev)] = (mp, opts.split(","))
    except Exception:
        pass
    return mounts


def get_usb_sysfs_info(devname: str) -> dict:
    sys_dev = f"/sys/block/{devname}/device"
    if not os.path.exists(sys_dev):
        return {}
    real = os.path.realpath(sys_dev)
    if "/usb" not in real:
        return {}
    cur = real
    info = {"usb_path": "", "speed": None, "driver": "unknown", "serial": "", "product": ""}
    while cur and cur != "/":
        drv_link = os.path.join(cur, "driver")
        if info["driver"] == "unknown" and os.path.islink(drv_link):
            dname = os.path.basename(os.path.realpath(drv_link))
            if dname in ("uas", "usb-storage"):
                info["driver"] = dname
        sp_file = os.path.join(cur, "speed")
        if os.path.isfile(sp_file):
            info["usb_path"] = os.path.basename(cur)
            try:
                info["speed"] = int(float(open(sp_file).read().strip()))
            except Exception:
                info["speed"] = None
            for k in ("serial", "product"):
                p = os.path.join(cur, k)
                if os.path.isfile(p):
                    info[k] = open(p, errors="replace").read().strip()
            break
        cur = os.path.dirname(cur)
    return info


def scan_usb_disks() -> list:
    raw = subprocess.check_output(
        ["lsblk", "-J", "-e7", "-o", "NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT,TRAN,MODEL,SERIAL"]
    ).decode("utf-8", errors="replace")
    data = json.loads(raw)
    mounts = read_mounts()
    disks = []

    for dev in data.get("blockdevices", []):
        name = dev.get("name", "")
        if not name.startswith("sd"):
            continue
        try:
            sectors = int(open(f"/sys/block/{name}/size").read().strip())
        except Exception:
            sectors = 0
        if sectors <= MIN_SECTORS:
            continue

        u = get_usb_sysfs_info(name)
        if not u or u.get("speed") is None:
            continue

        serial = u.get("serial") or dev.get("serial") or f"{name}_{u.get('usb_path')}"
        safe_id = re.sub(r"[^A-Za-z0-9._-]", "_", serial)
        model = (dev.get("model") or u.get("product") or name).strip()

        parts, labels, ro_mounts, media_mounts = [], [], [], []
        for ch in dev.get("children", []) or []:
            cname = ch.get("name", "")
            cdev = os.path.realpath(f"/dev/{cname}")
            label = (ch.get("label") or "").strip()
            mp = ch.get("mountpoint") or ""
            opts = []
            if cdev in mounts:
                mp_proc, opts = mounts[cdev]
                if not mp:
                    mp = mp_proc
            rw_state = "-"
            if mp:
                rw_state = "ro" if "ro" in opts else ("rw" if "rw" in opts else "?")
            if label and label not in ("SYSTEM", "SYSTEM_DRV", "WinRE_DRV", "Recovery"):
                labels.append(label)
            if mp.startswith(MEDIA_ROOT):
                media_mounts.append((label or cname, mp, rw_state))
                if rw_state == "ro":
                    ro_mounts.append(f"{label or cname} ({mp})")
            parts.append({
                "name": cname, "size": ch.get("size") or "", "fstype": ch.get("fstype") or "",
                "label": label, "mp": mp, "rw": rw_state,
            })

        disks.append({
            "dev": f"/dev/{name}", "name": name, "size": dev.get("size") or "",
            "model": model, "serial": serial, "safe_id": safe_id,
            "usb_path": u["usb_path"], "speed": u["speed"], "driver": u["driver"],
            "labels": labels, "parts": parts, "media_mounts": media_mounts, "ro_mounts": ro_mounts,
        })
    return disks


def print_status(disks: list) -> None:
    if not disks:
        print(f"当前未检测到容量 > {MIN_GIB} GiB 的外接 USB 硬盘。")
        return
    print(f"检测到 {len(disks)} 块外接 USB 硬盘（>{MIN_GIB} GiB，阈值 {MIN_SPEED}M）：")
    for d in disks:
        spd_flag = " [降速!]" if d["speed"] < MIN_SPEED else ""
        label_str = "/".join(d["labels"]) if d["labels"] else "(无数据卷标)"
        print(
            f"- {d['dev']} ({d['size']}, {d['model']}) | "
            f"USB={d['usb_path']} 速率={d['speed']}M{spd_flag} 驱动={d['driver']} | 卷标={label_str}"
        )
        for p in d["parts"]:
            if not p["mp"] and p["label"] in ("SYSTEM", "SYSTEM_DRV", "WinRE_DRV", "Recovery", ""):
                continue
            mp_str = f"{p['mp']} [{p['rw']}]" if p["mp"] else "(未挂载)"
            ro_flag = " [异常只读!]" if (p["mp"].startswith(MEDIA_ROOT) and p["rw"] == "ro") else ""
            print(f"    └─ {p['name']} ({p['size']} {p['fstype']}) {p['label'] or '-'}: {mp_str}{ro_flag}")


def run_watch(disks: list) -> None:
    for d in disks:
        label_str = "/".join(d["labels"]) if d["labels"] else d["model"]
        slow_flag = CACHE_DIR / f"{d['safe_id']}__slow"
        ro_flag = CACHE_DIR / f"{d['safe_id']}__ro"

        if d["speed"] < MIN_SPEED:
            if not slow_flag.exists():
                title = f"USB 硬盘降速告警：{label_str}"
                body = (
                    f"设备 {d['dev']}（{d['model']}）当前仅协商在 {d['speed']}M（驱动 {d['driver']}），"
                    f"建议检查数据线或更换机身 USB 3.0 / Type-C 接口。"
                )
                if send_notify(title, body, urgency="normal"):
                    slow_flag.write_text(f"{d['speed']}M\n", encoding="utf-8")
                    log_line(f"ALERT[slow] {d['dev']} ({label_str}): {d['speed']}M/{d['driver']}")
        else:
            if slow_flag.exists():
                slow_flag.unlink(missing_ok=True)
                send_notify(
                    f"USB 硬盘已恢复高速：{label_str}",
                    f"设备 {d['dev']}（{d['model']}）已恢复至 {d['speed']}M（驱动 {d['driver']}）。",
                    urgency="normal",
                )
                log_line(f"RECOVER[slow] {d['dev']} ({label_str}): {d['speed']}M/{d['driver']}")

        if d["ro_mounts"]:
            if not ro_flag.exists():
                ro_str = "、".join(d["ro_mounts"])
                if send_notify(
                    f"USB 硬盘异常只读告警：{label_str}",
                    f"检测到以下分区已变为只读：{ro_str}。请停止写入并检查供电或内核日志。",
                    urgency="critical",
                    icon="dialog-warning",
                ):
                    ro_flag.write_text(ro_str + "\n", encoding="utf-8")
                    log_line(f"ALERT[ro] {d['dev']} ({label_str}): {ro_str}")
        else:
            if ro_flag.exists() and d["media_mounts"]:
                ro_flag.unlink(missing_ok=True)
                send_notify(
                    f"USB 硬盘已恢复正常读写：{label_str}",
                    f"设备 {d['dev']}（{d['model']}）挂载分区已恢复 rw 读写状态。",
                    urgency="normal",
                )
                log_line(f"RECOVER[ro] {d['dev']} ({label_str}): all mounts rw")


def main() -> None:
    disks = scan_usb_disks()
    if "--status" in sys.argv[1:]:
        print_status(disks)
        return
    run_watch(disks)


if __name__ == "__main__":
    main()
PY_EOF
