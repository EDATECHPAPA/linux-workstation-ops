# Ubuntu GRUB 解除内核锁定并切换到最新内核

## 背景
部分工作站在排查驱动或外设问题时，曾通过 `GRUB_DEFAULT` 或 `GRUB_SAVEDEFAULT` 将系统固定在旧版本内核。升级系统后若希望默认进入最新内核，需要解除锁定并重新生成 GRUB 配置。

## 检查当前状态
```bash
# 查看当前运行内核
uname -r

# 查看系统已安装的内核包
dpkg --list | grep linux-image

# 查看 GRUB 默认启动项配置
grep -E '^(GRUB_DEFAULT|GRUB_SAVEDEFAULT|GRUB_TIMEOUT)' /etc/default/grub
```

## 解除锁定并切到最新内核
1. 编辑 `/etc/default/grub`，确保使用默认首项（最新内核）：
   ```ini
   GRUB_DEFAULT=0
   GRUB_TIMEOUT_STYLE=menu
   GRUB_TIMEOUT=3
   ```
   若此前设置了 `GRUB_SAVEDEFAULT=true` 或指定了旧内核菜单项（如 `Advanced options for Ubuntu>...`），请删除或注释掉。
2. 更新 GRUB 并重启：
   ```bash
   sudo update-grub
   sudo reboot
   ```
3. 重启后确认：
   ```bash
   uname -r
   ```
