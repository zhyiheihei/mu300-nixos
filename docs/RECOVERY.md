# F50 / MU300 设备与恢复

本文件记当前设备事实、操作边界和恢复路径。历史证据与旧实验记录在 `docs/HISTORY.md`，不能当作当前状态。任何写入前先确认设备当下状态、目标与写入范围，遵守 `AGENTS.md` 的红线。

## 设备识别

| USB 身份 | 状态 |
| --- | --- |
| `1782:4d00` `iWHALE2` `bcdDevice=ffff` | BROM；只有这个状态允许刷写工具接手 |
| `1782:4d00` `Sprd Gadget Serial` `bcdDevice=24.30` | initramfs 串口 gadget；不是 BROM |
| `1782:4024` `F50` | LK |
| `0525:a4a1` + `cdc_ncm` | 系统 USB 网络（`usb0`） |

BROM 测试点照片：`docs/zte_f50_1v8_testpoint.png`。BROM 会话工具：`~/.cache/ai-agent/spd/brom-guard/spd_dump-guard`（`FindPort` 校验 VID/PID 与 `bcdDevice=0xffff`），fdl1 → `0x65000800`，fdl2 → `0xb4fffe00`。等待程序要在请用户短接前启动。`spd_dump-brom` 的过滤有漏洞，不要再用；不要发原始 USB bulk 帧或 `libusb_reset_device`。

## 当前布局（fleet 形态）

- 根 `/` tmpfs；唯一持久文件系统 btrfs `/nix`：eMMC GPT 分区 `nix`（LBA 35909632..61075455，12 GiB，label `NIXOS_NIX`，尾部留 4096 扇区给备份 GPT）。分区表写前备份在设备 `/root/gpt-archive-*`。
- 系统：`/nix/var/nix/profiles/system`（`nix-env --set` 管理）；`/nix/persistent` 存 userborn 账号文件、sops 密钥、Android vendor 树、模块树副本。
- initramfs（`boot_b` 里的修改版）无卡时找 GPT 名 `nix` 且 btrfs 魔数 `_BHRfS_M` 的分区，挂 `/nix` 和 tmpfs 根，bind 到 `/mnt/mu300-disk`，然后 `switch_root` 到 `/nix/var/nix/profiles/system/init`。
- 部署：`cd ../nixos/nixos-config && nix run .#colmena -- apply --on f50`。目标机必须有 `nix-daemon`（`ssh-ng` 推送），且 `deployment.buildOnTarget = false`。
- 独立 ext4 rootfs 形态已废弃；`mu300-deploy` 与 `.#rootfs` 仍保留作为应急/开发工具。

## 访问与网络

- SSH：`ssh -p 2222 root@192.168.77.1`（仅密钥，无密码；`KbdInteractiveAuthentication=false`）。
- Cockpit：`https://192.168.77.1:9090`，页面为 `mu300`插件；fleet 不创建 `admin` 默认账号。
- USB 网段：主机 `usb0` = `192.168.77.4/24`，设备 `br-lan` = `192.168.77.1/24`（`usb0`、`wlan0` 同桥）。
- 上行：5G `sipa_eth0`；ZeroTier `198.18.0.133/24`（node `fa8ab3fb51`，需要 `sipa_eth` 在接口白名单里）；wg-mesh 11 条隧道。
- IPv6：`mobile-data` 把运营商 RA 下发的公网 `/64` 移到 `br-lan`（当前 `2408:8940:10:2d75::/64`，重拨会变）；`dnsmasq` 通过 RA/RDNSS 和无状态 DHCPv6 把该前缀下发给 USB/Wi-Fi 客户端，UDP 547 在 `MU300_LAN` 放行。
- 热点：`moli-pocket-wifi`，5 GHz ch36 / 80 MHz，`country CN: DFS-FCC`；同一时刻只能一个 AP。供电不足时 `sipa_eth0` 上电会把整机拉掉电，需要 5 V/2 A 以上供电。

## 关键规则与坑

- `/etc/mu300/default-boot` 必须是真实文件，内容 `linux`；store 绝对符号链接会让 initramfs 每轮恢复安卓槽位。
- `misc` 只允许写偏移 2048 的 32 字节 `bootloader_control`（`mu300-lock-slot`：写前查 `PARTNAME=misc`、偏移 2052 `BCAB`，写后回读，失败恢复原块）。锁定的 Linux 槽位块：`5f62000042434142010200009e00ff00000000000000000000000000e4dc2cc9`（md5 `b384800e…`）；安卓失败块：`5f61000042434142010200009f001e00…0be17146`。其余 `misc` 不写。
- 禁写分区清单见 `AGENTS.md`；物联网卡绑定设备，`cp_diskserver` 的 `nr_fixnv*`/`nr_runtimenv*` 正常 NV 持久化是唯一例外。
- Wi-Fi 只有 802.11ac：`iw list` 无 HE 能力，最大 80 MHz；`mu300-hotspot` 先开 AP（open 才给 SC2355 上电加载固件），`ExecStartPost` 补 `iw reg set CN`；开机首次 AP 若 regdomain 没落仍可能掉电一次（已知残余风险）。
- 内核模块树/固件由 activation 布置在 `/nix/persistent/lib/modules`（软链 `/lib/modules`）和 `/lib/firmware`；`wifi-start` 运行 `depmod`，树必须可写所以是副本。
- `nix-daemon` 在独立镜像默认关，fleet host 用 `mkForce` 打开；`userborn` 的 `passwordFilesLocation` 与 preservation 的 `/var/lib` bind 重叠，若部署报 `rename ... Device or resource busy`，先 `umount /var/lib/nixos/<f>` 再 `systemctl start userborn`。

## 启动回退

三道：`mu300-deploy` 写 `.mu300/try-boot`（上一套系统名）；`mu300-try-boot` 每次启动计数，超 `try-attempts`（缺省 3）改 `boot-os` 并重启；`mu300-boot-watchdog` 用户空间 600 s 不可达时回退。`mu300-reachable` 在 `sshd` active 且 `lanInterface` 上有 `lanAddress` 时清标记，最长等 540 s。initramfs 的 `boot-tries` 后路在本板关闭（`misc` 已锁成功且盘上有 `.mu300/boot-lock`）：switch_root 前就死的镜像只能靠 SD 卡或 `mu300-deploy` 恢复。

## 故障定位

- 持久日志：`<disk>/.mu300/boot-history`（每次启动一行）、`<disk>/.mu300/kmsg.log`（`dmesg --follow` 落盘）、`journalctl -b -u mu300-*`。
- 串口 gadget 无 `usb0`：主机 `journalctl -k` 看是不停 `error -71` 还是枚举成功；`usb0` 出现后 DHCP/SSH。
- 测试命令：`nix build --max-jobs 0 .#checks.x86_64-linux.rootfs-invariants`（及 `invariants-reject-broken`、`try-boot`、`panel-i18n`）。
- 卡救援：SD 卡根 `.mu300/boot-os` 指向解出的 rootfs 目录，并放 `.mu300/boot-lock`、`boot-tries` 归零、`boot-attempts=6`，否则 5 次失败后 initramfs 会 `restore_android` 写回安卓槽位。
- 设备上不要拿 `wlan0` 做客户端/关联测试；热点由用户客户端确认。

## 资料路径

- 本机临时工作区：`~/.cache/ai-agent/f50/`（历史脚本、日志、旧 boot 镜像；大文件放 `/nix/persistent/scratch/`）。
- 原厂备份：`~/f50-work/backup_2026-10-21_21-38-22/`、`/mnt/share/backups/f50/2026-12-13/nvdump`；历史 GPT：`~/.cache/ai-agent/f50/gpt.head|tail`。
- 上游源码与内核由 `flake.lock` 固定；上游 boot 镜像构建与 OpenWrt 参考在 `~/.cache/ai-agent/src/mu300-linux/`。
