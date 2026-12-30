# 外接存储、USB 3 速率排查与安全迁移规范

## 1. USB 3 降速与协议排查
外接 NVMe 硬盘盒若因线材、扩展坞供电不足或接触不良跌落到 USB 2.0（`480M`），顺序速度会从 400–1000 MB/s 骤降至约 35–40 MB/s。

快速排查命令：
```bash
# 查看 USB 拓扑与协商速率（480M / 5000M / 10000M / 20000M）
lsusb -t

# 查看所有块设备介质类型（ROTA=0 为 SSD，ROTA=1 为机械硬盘）与卷标
lsblk -e7 -o NAME,ROTA,SIZE,FSTYPE,LABEL,UUID,MOUNTPOINT,TRAN,MODEL
```

要点：
- 跑虚拟机/随机读写密集任务优先选择 **NVMe SSD + `ext4` + USB 3.0/3.2 (`>=5000M`, `uas` 驱动)**；机械硬盘（`ROTA=1`）适合冷备归档。
- 避免将大功率机械盘与主力 NVMe 固态盘挤在同一个无独立供电的 Type-C 扩展坞上，插拔时容易导致整条总线重新枚举。
- 使用本仓库的 `usb-speed-watch.sh --status` 可随时巡检所有外接盘速率与读写状态。

## 2. NTFS Dirty Flag 导致的挂载失败
Linux 内核 `ntfs3` 遇到 Windows 未安全弹出留下的 dirty 标记时会拒绝挂载（`journalctl -k` 提示 `volume is dirty and "force" flag is not set`）。

无损修复并按 UUID 重新挂载：
```bash
sudo ntfsfix -d /dev/disk/by-uuid/<UUID>
udisksctl mount -b /dev/disk/by-uuid/<UUID>
```

修改 NTFS 卷标（需先卸载）：
```bash
udisksctl unmount -b /dev/disk/by-uuid/<UUID>
sudo ntfslabel /dev/disk/by-uuid/<UUID> NEW_LABEL
udisksctl mount -b /dev/disk/by-uuid/<UUID>
```

## 3. 文件系统选择（exFAT vs ext4 vs NTFS）
- **仅 Linux 使用 / 跑虚拟机 / 存放大工程**：优先 `ext4`（权限完整、随机 I/O 开销低、支持日志恢复）。
- **Linux 与 Windows 频繁跨平台交换大文件**：`exFAT`（无单文件 4GB 限制，无需处理 NTFS 权限/dirty 问题；改卷标用 `exfatlabel`）。
- **已有 Windows 大盘**：沿用 `NTFS`，卸载前务必执行安全弹出。

## 4. ext4 分区安全扩容（概述）
扩容前务必先备份重要数据并卸载目标分区：
```bash
# 1) 使用 parted / gparted 调整分区边界后检查文件系统
sudo e2fsck -f /dev/disk/by-uuid/<UUID>
# 2) 扩展 ext4 文件系统至新分区大小
sudo resize2fs /dev/disk/by-uuid/<UUID>
```

## 5. 大体积数据跨盘安全迁移规范
跨盘迁移始终遵循**“先拷贝、再校验、最后才按确认清理源数据”**：
```bash
# 支持断点续传、保留权限与时间戳
rsync -aHAX --info=progress2 --partial /src/dir/ /dst/dir/

# 抽样或全量校验文件数与大小/哈希
rsync -aHAXn --checksum /src/dir/ /dst/dir/
```
