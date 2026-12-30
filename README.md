# linux-workstation-ops

一套轻量、可移植、免 `sudo` 的 Ubuntu / Linux 工作站日常运维脚本、用户级 `systemd` 定时自愈服务与桌面环境配置模板。所有主机名、局域网 IP、端口和路径均从本地 `config.env` 读取，方便在新设备上快速复用。

## 目录结构

```text
linux-workstation-ops/
├── config.env.example              # 参数模板（复制为 config.env 使用，已加入 .gitignore）
├── install.sh                      # 模块化一键安装脚本（免 sudo，不覆盖已有个人配置）
├── scripts/
│   ├── usb-speed-watch.sh          # 外接 USB 硬盘降速（<5000M）与异常只读（ro）桌面告警
│   └── deskflow-watch.sh           # Deskflow 键鼠共享服务监控与三段式自动恢复
├── systemd/user/
│   ├── usb-speed-watch.{service,timer}
│   ├── deskflow-watch.{service,timer}
│   └── clash-tunnel-remote.service # 反向 SSH 代理隧道模板
├── shell/
│   └── proxy-helpers.sh            # proxy_on / proxy_off / proxy_status 终端代理函数
├── desktop/
│   ├── org.deskflow.deskflow.desktop
│   ├── deskflow-autostart.md       # Deskflow 登录自启与 startCoreWithGui 说明
│   ├── gnome-extensions.txt        # 已启用 GNOME 扩展清单（含 Allow Locked Remote Desktop）
│   └── install-siliconforge.sh     # SiliconForge Studio Linux 预编译版免 sudo 安装脚本
└── docs/
    ├── ubuntu-grub-kernel.md       # GRUB 解除内核锁定与切换新内核指南
    └── storage-and-usb-ops.md      # USB 3 排查、NTFS dirty 修复、exFAT/ext4 与安全迁移规范
```

## 新设备快速移植

1. 克隆仓库并准备本地配置：
   ```bash
   git clone https://github.com/EDATECHPAPA/linux-workstation-ops.git ~/workspace/linux-workstation-ops
   cd ~/workspace/linux-workstation-ops
   mkdir -p ~/.config/linux-workstation-ops
   cp config.env.example ~/.config/linux-workstation-ops/config.env
   ```
2. 编辑 `~/.config/linux-workstation-ops/config.env`，填入本机对应的 `DESKFLOW_PEER_SSH_HOST`、`DESKFLOW_PEER_IP`、`PROXY_PORT` 等参数。
3. 按需安装模块（或全部安装）：
   ```bash
   ./install.sh --usb-watch --deskflow-watch --proxy-helpers
   # 或安装全部模块：
   ./install.sh --all
   ```
4. 若启用 `proxy-helpers.sh`，在 `~/.bashrc` 中加入：
   ```bash
   [ -f ~/.config/linux-workstation-ops/proxy-helpers.sh ] && source ~/.config/linux-workstation-ops/proxy-helpers.sh
   ```

## 常用日常命令

- 查看所有外接 USB 硬盘速率与挂载状态：`~/.local/bin/usb-speed-watch.sh --status`
- 查看 Deskflow 实时连通状态：`~/.local/bin/deskflow-watch.sh --status`
- 手动触发一次 Deskflow 检查与恢复：`~/.local/bin/deskflow-watch.sh --recover`
- 暂停 / 恢复定时器：
  ```bash
  systemctl --user stop usb-speed-watch.timer deskflow-watch.timer
  systemctl --user start usb-speed-watch.timer deskflow-watch.timer
  ```
