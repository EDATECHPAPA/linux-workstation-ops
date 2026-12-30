# Deskflow 开机自启与自动开启服务

## 1. 桌面登录自启
将 `org.deskflow.deskflow.desktop` 复制到 `~/.config/autostart/`：

```bash
mkdir -p ~/.config/autostart
cp desktop/org.deskflow.deskflow.desktop ~/.config/autostart/
```

## 2. 启动 GUI 后自动开始服务
在 Flatpak 版配置文件 `~/.var/app/org.deskflow.deskflow/config/Deskflow/Deskflow.conf` 的 `[gui]` 段确认已设置：

```ini
[gui]
startCoreWithGui=true
```

在 GNOME Wayland 下，首次拉起可能会弹出输入共享（Input Capture Portal）授权框，授权后即可正常监听 `24800` 端口；配合本仓库的 `deskflow-watch.timer` 可实现断连兜底自愈。
