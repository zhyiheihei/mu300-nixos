# F50 / MU300 历史记录

> 归档：按时间记录当时的证据、试验和结论，**不是当前状态**，其中的"当前/已验证/仍未完成"只针对当时那一版。
> 当前事实看 `docs/RECOVERY.md`，操作规则看 `AGENTS.md`。

# F50 / MU300 恢复记录

本文件记录证据和已知限制，不是可直接执行的刷机脚本。任何写入前先遵守根目录 `AGENTS.md`，核实设备当下状态、目标及实际覆盖范围。不要根据历史成功记录推断现在的分区或系统完好。

## 设备识别

| USB 身份 | 已观察到的状态 |
| --- | --- |
| `1782:4d00`，`iWHALE2`，`bcdDevice ff.ff` | BROM 枚举；枚举不等于 BSL 可通信 |
| `1782:4d00`，`Sprd Gadget Serial`，`bcdDevice 24.30` | 启动循环中出现的另一设备状态，不能与 BROM 混淆 |
| `1782:4024`，`F50` | 启动循环中出现的设备状态 |
| `0525:a4a1` | 曾观察到的 Linux USB 网络设备；不能仅凭枚举证明系统健康 |

设备通过 USB 供电。BROM 入口照片在 `docs/zte_f50_1v8_testpoint.png`；历史记录使用 TEST 焊盘与 M3WB 丝印旁焊盘短接后接入主机直连端口。涉及人工操作时先说明要做的事、模式和可能影响，等待工具应先就绪，避免错过窗口。

## 2026-12-13 的现场证据

- 主机内核日志记录 21:54 USB reset 后枚举失败，但 22:01 和 22:04 又枚举出 `iWHALE2`。不能据此断言 ROM USB 栈永久损坏。
- `~/.cache/ai-agent/f50/img/brom-wipe.log` 记录 21:08 的 BROM 握手：`CHECK_BAUD bootrom`、`BSL_REP_VER: "SPRD3"`。同目录 `spd-save/chk-bcb.bin` 和 `chk-slot.bin` 是当次读回文件；这不是对当前设备状态的证明。
- 22:11 使用 `spd_dump-brom` 的单次会话在 `~/.cache/ai-agent/f50/goal-session/session.log`：USB 控制传输成功，`check baud` 接收超时，随后发送超时；未进入 FDL 或写分区阶段。由于下述过滤漏洞，该会话无法仅从程序日志确认所操作设备身份；原因未确定。
- 主机重启后 22:18 的单次会话见 `~/.cache/ai-agent/f50/goal-session-reboot/session.log`：控制传输超时，随后发送报设备消失，未进入 FDL 或写分区阶段。内核在该时段记录的是 `Sprd Gadget Serial`，没有记录 `iWHALE2`。
- **不要使用现有 `spd_dump-brom` 作为 BROM 安全过滤器。** `~/.cache/ai-agent/spd/w/spd_dump.c` 的等待循环除热插拔回调外，还通过 `FindPort(0x4d00)` 扫描；`common.c` 的 `FindPort` 只检查 VID/PID，不检查 `bcdDevice`，因此会接管非 BROM 的同 VID/PID 设备。重新使用前须审计所有设备选择路径并验证实际执行文件。
- 不要自动重试、USB reset 或发送试探帧。下一步应先分析已有记录及已知有效流程，必要时由用户决定外部操作。

## 写入范围与风险

`~/.cache/ai-agent/spd/w/common.c` 中的 `w_mem_to_part_offset` 对非零偏移先读取整个目标分区，修改临时文件后将其写回；偏移为零则从输入内容创建临时文件后写入。`wof misc 2048` 不是仅向介质写入 32 字节。历史 GPT 记录 `misc` 是 1 MiB，紧邻禁写的 `miscdata` 和 `trustos_a`；实际写入前必须重新核实目标和工具行为。

`misc` 的 BCB 和 A/B 槽位控制会改变启动流程。将 slot b 标记为 successful 会影响回退，不代表该槽实际可启动。任何回读只证明所读范围，不证明其他分区或移动网络正常。

2026-12-13 从 BROM 读回的主 GPT 显示 `userdata` 末尾是 LBA 35909631，loop 起点为下一扇区；最后可用 LBA 为 61075455。loop 覆盖到磁盘末尾，包含备份 GPT，因此不能把整个 loop 作为 ext4 扩容目标。在线 `resize2fs` 返回 `EBUSY`，设备 `/proc/config.gz` 显示 `CONFIG_BLK_DEV_WRITE_MOUNTED` 未启用；不能用绕过保护的方法盲目重试。格式化 `userdata` 会清除数据，须单独确认；恢复旧 GPT 可能覆盖当前尾部系统。

22:28 的 `misc` 整分区回读只在槽位块内有 7 字节变化，其他字节与写前一致。物联网卡测试期间设备一度回到启动循环；随后 `misc` 读改写前后完整回读一致，不能证明该次写入修复了启动。之后 `nixos8` 的 SIM 已注册、USB 客户端通过移动网络访问外网，用户确认手机热点上网成功；长期稳定性和 5G 制式未验证。原厂 `cp_diskserver` 的指定 NV 正常持久化现有长期例外，完整边界见根目录 `AGENTS.md`。历史记录不能保证当前状态。

## 每次重启都回落到 Android 的根因（2026-12-14）

`boot_b` 的 initramfs 在 switch_root 前读 `/newroot/etc/mu300/default-boot`，不是 `linux` 就把 Android 的槽位块写回 `misc` 偏移 2048；LK 随后按递减的 tries 计数最终启动 Android，而这台设备的 Android 起不来，于是只剩 USB 枚举循环。

证据来自同一构建的两次启动，`/run/stages` 分别记录 `stage=default-boot-linux (Android's slot restore skipped)`（首次启动，目录里是 tar 解出的真文件）和 `stage=misc-restored dev=/dev/mmcblk0p3`（激活之后的启动，`/etc/mu300/default-boot` 已变成 `-> /etc/static/mu300/default-boot`）。绝对符号链接在 initramfs 里按 ramdisk 自己的根解析，读取失败。`misc` 每次启动因此被改写，读回显示 `slot a 0x9f / slot b 0x1e`（b 标记失败）。

处置：`/etc/mu300/default-boot` 必须是磁盘上的真实文件，用 tmpfiles `f+` 维护；板级模块的 `mu300-lock-slot` 把 Linux 槽标记为 successful（写入 32 字节块 `5f62000042434142010200009e00ff00…e4dc2cc9`，先校验 `misc` 里 `BCAB` 魔数、写后回读比对），于是 LK 不再递减 tries，也不再回落到 Android。`misc` 不在禁写清单内，这两处写入都已回读验证只有 32 字节块变化。

2026-12-14 在 `nixos13` 上连续重启三次验证：每次都记录 `stage=boot-locked (no backstop)` 与 `stage=default-boot-linux (Android's slot restore skipped)`，`/etc/mu300/default-boot` 一直是真实文件，`misc` 槽位块三次完全相同（`9e 00 ff 00`），`mu300-lock-slot` 报告 `slot b is already locked` 且不写入；同时 `mu300-mobile-data`、`mu300-hotspot`、`mu300-cp_diskserver`、`sshd` 均为 active，`sipa_eth0` 取得运营商地址，`AT+CEREG` 为 `2,1`。主机侧能看到 `moli-pocket-wifi`，经 USB 客户端访问外网返回 HTTP 301。当前保留 `nixos12` 作为回退系统。

## MU300 功能对照（截至 2026-12-14，`nixos32`）

| 上游功能 | 本板级包状态 | 证据 |
| --- | --- | --- |
| 5G/LTE 拨号（AT + sipa_eth0 + NAT） | 已验证 | `AT+CEREG: 2,1`；主机经 USB 走设备 NAT 得 HTTP 301/301 |
| USB 共享（NCM/RNDIS gadget） | 已验证 | 主机 `cdc_ncm` 网卡拿到 192.168.77.x，SSH 可用 |
| Wi-Fi 热点 2.4/5 GHz、CN 监管域 | 已验证（客户端由用户确认） | `mu300-wifi-band` 5 GHz，实际 5180 MHz/ch36 非 DFS；`AP-ENABLED` |
| 主机防火墙（cellular 入站拦截） | 已验证 | `mu300-firewall` active，`nft list table inet mu300_filter` 与上游一致 |
| 蓝牙（sprdbt_tty + btattach + bluez） | 已验证 | `Marlin3 Bluetooth initialised`、`hci0` `9A:93:55:B4:9B:CD`、BR/EDR+LE |
| 实体按键/复位针 | 服务在跑，动作未按过 | `mu300-buttons`+静态 `mu300-keys` active；复位针默认 `off` |
| 数据灯/网络灯 | 已验证 | 数据 `sc27xx:blue` 255；Wi-Fi 灯为 PMIC 键盘背光 48 |
| 热保护 | 逻辑已验证（假根），真实路径为内核接管 | `soc-thmzone` 被动 trip 生效，guard 只保留 105 C 断电；86 C 假根单轮限频+报警、70 C 恢复 |
| 流量统计/月度上限 | 已验证（账本在磁盘，跨部署连续） | `.mu300/traffic/ledger`；跨 3 次部署 rx 连续累加 |
| SMS 读取/发送接口、SMS 转发 | 读已验证；转发按配置门控 | `sms list` 正常；`mu300-sms-forward` 因缺 `/etc/mu300/sms-forward.conf` 不启动 |
| 管理 API（102 方法） | 只读全通过，写路径抽测两条 | 24 个 get/list/status 无 unknown-method；`cpu.profile`、`tcp.set` 生效并已复原 |
| 管理面板（Cockpit MU300 页） | 页面已按 NixOS 的 plugin 方式装入；登录需浏览器确认 | 页面四个文件来自 `mu300-linux/rootfs/panel/cockpit/mu300`，经 `pathsToLink=/share/cockpit` 出现在 `/run/current-system/sw/share/cockpit/mu300`；`cockpit.socket` active、`http://127.0.0.1:9090/` 200。Cockpit 登录要密码账户，本镜像只给 root 配了 SSH 密钥，**没有密码账户，所以页面还登不进去**——设不设密码、给谁用需要你定 |
| 频段/小区锁定 | 读已验证，写未做 | `lock.get` 返回 auto/134、EN-DC 1、能力表 |
| GNSS | 与上游同水平（仅固件） | 上游 Linux 侧无 GNSS 用户态；设备无 `/dev/gnss*` |
| SD 卡 | 已验证（`nixos41`/`nixos42`） | 卡插入后 `mu300-sdcard@mmcblk1p1` 启动、`/dev/mmcblk1p1` 挂在 `/mnt/sdcard`；卡由本机格式化（ext4，卷标 `mu300card`，不是 `mu300sd`，所以不会被 initramfs 当系统盘） |
| 容器（podman） | 选项已加，未实测 | `lantian.mu300.containers = true` 启用 podman（dockerCompat），`boot.kernelModules` 补 `overlay`/`loop`/`br_netfilter`；内核的 namespace/cgroup/overlay/seccomp 本就在 |
| 部署（新系统装入并选中） | 已验证 | `mu300-deploy` 从 `nixos23` 装出 `nixos24` 并成功启动 |
| 身份跨部署保持（SSH 主机密钥、蓝牙地址） | 已验证 | 跨 `nixos26..32` 主机密钥 `eaa51f81…`、蓝牙 `9A:93:55…` 不变 |

## 2026-12-15 的启动循环与回退缺口

主机侧证据（`journalctl -k`）：12-14 22:50 到 12-15 03:30，设备每 1–12 分钟重启一次，每次都能枚举出 initramfs 的串口 gadget（`1782:4d00`，`Sprd Gadget Serial`）随后是系统阶段的 `0525:a4a1` 与 `cdc_ncm` 注册；03:30 之后系统阶段的 gadget 仍在枚举但 `cdc_ncm` `bind() failure`（`failed GET_NTB_PARAMETERS`），05:06 起间隔变成 10–70 分钟；09:13 之后再没成功枚举过，只剩每 ~6 s 一次的 `usb 3-2: new high-speed USB device number N` + `device not accepting address, error -71`。所以设备当时停在「反复复位、连 USB 描述符都读不完」的状态，没有 `usb0`、没有 SSH、没有 `moli-pocket-wifi`。

这次暴露的是一个真实缺口，不是新的硬件故障：`mu300-boot-watchdog` 要 600 s 才能回退，`mu300-reachable` 要在这 600 s 内判定成功；一套起来就掉电的系统永远走不到那一步。而 initramfs 自己的 `boot-tries` 后路在本板是关的——`misc` 槽位被标成功（`mu300-lock-slot`）且盘上有 `.mu300/boot-lock`，initramfs 直接记 `stage=boot-locked (no backstop)`。于是「任何一次更新失败都能自己回到上一套可用系统」在崩溃型故障上不成立。

补上的机制：`mu300-try-boot`（`pkgs/mu300-try-boot.sh`，`sysinit.target`，`DefaultDependencies=false`，`after=local-fs.target`）在用户空间一出现就数一次启动，`try-attempts`（缺省 3）次之后把 `.mu300/boot-os` 改回 `.mu300/try-boot` 里记的上一套系统、删掉标记并重启；`mu300-reachable` 成功时同时清掉 `try-boot` 与 `try-tries`。上一套目录已不存在时只报错、不动 `boot-os`。判据由 `.#checks.x86_64-linux.try-boot`（`tests/try-boot.nix`）在构建期逐条验证：不计数无标记的启动、前三次只计数、第四次回退并只回退时重启、上一套缺失时不改写、名字不合法（带 `/` 或 `.`）时拒绝。**限制**：这套逻辑在用户空间运行，内核/init 在 switch_root 后立刻死掉的镜像它管不到；那一段只有 initramfs 能管，而本板的 initramfs 后路是被锁关掉的。

## 2026-12-15 集群镜像（fleet）实机结果

`nixos-config` 侧已有 F50 自己的元数据，集群镜像在 fleet 仓库内构建：`nix store` 路径 `/nix/store/dzz5…-mu300-rootfs-nixos`，装到 SD 卡 `/nixos76`，重启后 `findmnt` 显示 `/dev/mmcblk1p1[/nixos76] ext4`，hostname `f50`，systemd `27.05pre1133805.c555305170f8`。实测通过的部分：

- 移动数据：`sipa_eth0` 10.233.113.4/8，默认路由 `default dev sipa_eth0`，`overview.rat = 5G`、`registration = home`，`br-lan` 同时拿到 `2408:8940:52:c57::1/64`（`mobile data up on sipa_eth0`）；主机经 `usb0` 走设备 NAT 访问 `http://example.com` 得到 200。
- `mu300-api`：102 个方法；`overview`/`voice.get`/`lock.get`/`traffic.get`/`sms.list`/`power.get` 全部 `ok:1`，`voice` 报 `volte:true / vonr:true`，`lock.get` 报 mode auto、EN-DC 1、NR 能力 `1,5,6,8,28,41,78`，`traffic` 有当日与周期账本，`power` 报 `plugged`/`supply: plugged`、`battery: none`（本机没有电池）。
- 容器：podman 6.2.1，`podman info` 显示 runtime `crun`、GraphDriver `overlay`，`podman run --rm hello-world` 从 quay.io 拉下镜像并正常输出——容器路径真机可用。
- 启动回退：`mu300-try-boot` 在 `sysinit.target` 记下 `1 of 3 boots with nixos62 waiting in boot-os.try`，`mu300-reachable` 起来后把 `try-boot`/`try-tries` 都清掉，`mu300-boot-watchdog` 正常退出。
- 失败单元只有两个，都已在代码里修掉（见下）：`knot.service`（226/NAMESPACE）与 `cockpit-wsinstance-https@…`（203/EXEC，尝试登录面板后出现）。

这一版暴露并修掉的四个缺陷：

1. **networkd 在关闭热点时接管 wlan0，楔死 SC2355。** `systemd.network.networks."05-mu300-wlan0"` 原来整个挂在 `lib.mkIf cfg.wifi` 下，fleet 镜像 `router.wifi = false` 时这条 `Unmanaged` 规则消失了，networkd 于是把 wlan0 拉起来发多播，驱动打 `iface_start_xmit … should not send this data` / `fw_awake = 0`，33–37 s 后 `sprd_uninit_fw invalid operation mode` 与 `NETDEV WATCHDOG: transmit queue 0 timed out`。修法：这条规则不再依赖 `cfg.wifi`，任何时候都声明。
2. **cockpit-ws 被 fleet 的 confinement 关进 chroot 后 203/EXEC。** 预设生成的 `confinement.conf` 是 `RootDirectory=/run/confinement/%n` + 一长串 `BindReadOnlyPaths`，里面没有 cockpit 包本身，实例起来就报 `Unable to locate executable …/libexec/cockpit-ws: No such file or directory`，9090 端口握手直接断。修法：`mu300-fleet.nix` 里给 `cockpit-wsinstance-http` 与 `cockpit-wsinstance-https@` 保留 `enable = true`、只把 `enableConfinement` 设 false。
3. **面板在 fleet 镜像里 404。** fleet 的 cockpit 用 `plugins` 把页面放进 `/etc/cockpit/share`，而 cockpit-ws 只查编译期 datadir；独立镜像能用是因为页面被 join 进了 package。修法：给 `cockpit-wsinstance-https@` / `-http` 设 `XDG_DATA_DIRS=/etc/cockpit/share`（板级模块里做，两条路径都受益）。
4. **knot 在 ext4 根下起不来。** 它 bind 的 `/nix/sync-servers/ltnet-zones` 只存在于 fleet 的 tmpfs 根 + 持久化 `/nix` 布局，本板 ext4 根上直接 226/NAMESPACE。修法：fleet 的 `hosts/f50/configuration.nix` 里 `services.knot.enable = lib.mkForce false`（这台机器不服务任何 zone，coredns-authoritative 本来就关着）。**坑**：不能同时把 `services.prometheus.exporters.knot.enable` 设 false——那个单元是 coredns 模块里定义的，关掉后它缺 `Restart`，fleet 的加固断言会直接报 `prometheus-knot-exporter does not have Restart attribute set`。

容器选项的构建限制：`lantian.mu300.containers = true` 只对**原生 aarch64** 构建成立。podman → crun 无条件链接 criu，而 criu 的交叉构建失败（`No rule to make target '/google/protobuf/descriptor.proto'`，libkrunfw 也因 Makefile 用宿主机 `gcc` 失败），所以 `#packages.x86_64-linux.rootfs`（交叉）里开着容器会构建失败。现在独立镜像默认不开，集群镜像在自己的 host 配置里开。

面板中文化补全：`pkgs/mu300-panel/i18n/zh_CN.json` 从 381 条补到 686 条，覆盖页面里所有 `_('…')` 字面量；`.#checks.aarch64-linux.panel-i18n`（`tests/panel-i18n.nix`）在构建期跑两件事——用 node 把 `i18n-boot.js` 放进 vm 里对 `zh-CN`/`zh`/`zh-Hans-CN`/`zh-TW`/`cmn-Hans-CN`/`zh-cn` 断言选到 `zh_CN`、对 `en`/`ja`/`de` 断言保持英文，以及用 python 断言页面每个 `_()` 字面量都在 `po.zh_CN.js` 里。

- **fleet 部署已走 colmena**：`nix run .#colmena -- apply --on f50`。三个前提：目标机 `nix-daemon` 打开（否则 `cannot connect to socket at /nix/var/nix/daemon-socket/socket`）；`deployment.buildOnTarget = false`（aarch64 闭包由 fleet 构建机编，手机上要十几分钟）；`nixos-secrets` 的每个 secret 都用设备真实 age 收件人重新 `updatekeys` 过（早先一次 rekey 用的是 `host.nix` 里那把旧公钥推出的占位收件人，`sops-install-secrets` 报 `0 successful groups required, got 0`）。
- **userborn 与 preservation 的冲突**：`passwordFilesLocation = /nix/persistent/var/lib/nixos`，而 `/var/lib` 又被 preservation bind 到 `/nix/persistent/var/lib`，userborn 的 `ExecStartPost` 把 passwd/group/shadow/subuid/subgid 只读自 bind，下一次 activation 的 `ExecStartPre umount` 因为路径是同一个 inode 的另一个视图而失败，rename 得到 `EBUSY`（`Failed to rename .../group.tmp2: Device or resource busy`）。现场 `umount /var/lib/nixos/<f>` 再 `systemctl start userborn` 即恢复，之后 activation 部署正常。
- **Wi-Fi 只有 5（802.11ac）**：`iw list` 里 HE 能力项为 0，信道宽度上限 80 MHz；在跑的是 `hw_mode=a + ieee80211ac=1 + vht_oper_chwidth=1`（ch36 / 80 MHz），mu300 的 OpenWrt 实现同样只写 ac。真机同一时刻只能起一个 AP。
- **ZeroTier**：fleet 的传输网卡白名单按已知 WAN/LAN 接口名前缀生成，不含板子的 `sipa_eth*`，守护进程只绑到 br-lan 永远 OFFLINE；fleet 主机配置里按 router 主机给 `ppp` 的做法补了 `sipa_eth`，另外控制器（tencent-cn）要部署过一次才会登记新成员。现在 `ONLINE`，`198.18.0.133/24`。
- **供电**：5G 数据口 `sipa_eth0` 起来的瞬间整机掉电是供电不足（不是看门狗、不是软件），带充电器/供电 hub 后稳定。

**仍未完成**：这一版（`zm49…-mu300-rootfs-nixos`）构建成功但没装到设备上——部署前的 `scp` 阶段设备进入启动循环（见下节）。所以上面四个修复在真机上还没有验收。

## 2026-12-15 下午：SD 卡上的集群镜像启动循环

集群镜像装在 SD 卡上（`/nixos76`），10:08 那次启动稳定跑了 10 分钟（wlan0 保持 down、无楔死），10:16 我往卡上 `scp` 509 MB 镜像时设备复位；重传成功（16.8 s）后，10:18 起设备进入稳定循环，主机侧 `journalctl -k` 每 ~18 s 一轮：`1782:4024`（LK，Product `F50`）→ `1782:4d00`（initramfs 串口 gadget）→ 断开，没有 `0525:a4a1`/`usb0`。也就是内核与 initramfs 起来了、4–6 s 后死掉，进不到用户空间。

能看到的线索：`kmsg.log` 最后停在 31.7 s 且没有 panic；两次复位都与卡上的大写入同时发生；`boot-tries` 后路在卡上没有 `boot-lock`，所以 5 次早死后第 6 次会被送到 Android，卡上没有 Android，于是表现为更长的循环。**卡/文件系统是首要嫌疑**（写中断后的 ext4 或卡本身坏块），但还没有卡上的证据——取证需要把卡从设备里取出，插到主机读卡器上看 `stage=` 日志与 `fsck`。

为什么卡坏了会变成死循环：initramfs 只靠 **ext4 卷标 `mu300sd`** 找系统卡（`find_sd_root` 逐个读卡设备的 `ext4_label`，从不看 eMMC），卷标读不出来就当作没有卡；没有卡又设为默认 Linux，就只能记 `stage=sd-root-missing` 后退出，PID 1 一退内核就 panic，`panic=5` 再重启，于是每 ~18 s 一轮。普通存储卡刻意用卷标 `mu300card`，不会被当成系统盘。恢复时先 `blkid` 看卷标还在不在、`fsck.ext4 -fn` 看错误；卷标没了就 `e2label` 写回 `mu300sd`，超级块/文件系统不可救则 `mkfs.ext4 -L mu300sd` 后重新解包 rootfs。

## 2026-12-15 晚：fleet 根布局改为 tmpfs + btrfs `/nix`（ext4 布局废弃）

按 `nixos-config/disk-plan.md` 的规范与 `Makefile` 的部署方式重做，不再用 ext4 系统目录、也不再整块传 rootfs tar：

- **分区**：内部 eMMC `userdata` 之后新增 12 GiB GPT 分区（起点 LBA 35909632，GPT 名 `nix`，`mkfs.btrfs -L NIXOS_NIX`），尾部保留 4096 扇区给备份 GPT。写前把 GPT 头尾与 75 个分区的 start/size 存档到设备 `/root/gpt-archive-*`，新旧表逐项比对只有新分区是新增；禁写分区一个字节未动。旧 ext4 系统目录（`nixos72`/`nixos78`、之前 §fleet 结果里的 `/nixos76`）落在新分区范围内，已随 `mkfs` 废弃。
- **布局**：板级 `modules/mu300-fleet.nix` 只声明 `fileSystems."/nix"`（btrfs，`compress-force=zstd`），根是 fleet 的 tmpfs；`/mnt/mu300-disk` 在该布局下由 initramfs 以同一 btrfs 的 bind 提供，`.mu300/*`（identity、kmsg、traffic、回退标记）继续有效。
- **userland**：`system.activationScripts.mu300-userland` 在 stage-2（第一个 unit 之前）把 store 里的 userland 复制到 `/opt/mu300`，并把 `/opt/mu300/android` 软链到 `/nix/persistent/opt/mu300/android`——vendor 树不在 store 里（守护进程会往里写 chroot 挂载点），已从卡上的旧系统搬过去（182 MB）。
- **部署**：`nix-store --export` 只推设备缺的路径，设备侧 `nix-store --store "local?root=/mnt/nix" --import`（板级配置关着 nix-daemon，故不走 daemon），再用 `nix-env -p /mnt/nix/var/nix/profiles/system --set`；1.4 GB 闭包在 12 GiB 分区里占 14%。
- **initramfs**：项目 `boot/init` 新增 fleet 分支 `mount_fleet`——无卡时找 GPT 名 `nix` 且 `dd if=<part> bs=1 skip=65600 count=8` 为 `_BHRfS_M` 的分区，挂成 `/nix`、tmpfs 根、`switch_root` 到 `/nix/var/nix/profiles/system/init`；`btrfs.ko` 与 `xor/libblake2b/lzo_compress/raid6_pq` 随该段放进 ramdisk（F50 的 module-order 里没有 btrfs）。
- **boot_b**：不重建整个镜像，只按 `build-boot-image.py` 的机制在原 ramdisk 之后追加一段（新 `init` + 上面五个 .ko），kernel/cmdline/avb 不变，footer 的 original_size 重算；写后用 `dd | sha256sum` 回读，与源文件逐字节一致。`boot_a`、`misc` 未改。
- **第一次 fleet 启动失败**：`stage=fleet-no-profile dev=/dev/mmcblk0p76`。原因是 profile 是指向 `/nix/store/…` 的**绝对**符号链接，ramdisk 里 `test -x /fleetnix/nix/var/nix/profiles/system/init` 因此失败。修法：先 `readlink`，再判 `/fleetnix$link/init` 可执行。设备当时落到 initramfs 的 rescue（`lk_locked`，telnet 可用，无自动回 Android）。
- **复位根因**：关掉热点并不会让 WCN 驱动不加载，regdomain 停在 `country 00`，networkd 对 wlan0 的 IPv6 多播等于在固件睡着时发射，驱动 `sprd_uninit_fw` 重初始化、PMIC ~290 s 后掉电。fleet host 配置现在保持 `lantian.mu300.router.wifi` 默认开启（`mu300-wifi`/`mu300-hotspot` 的 `ExecStartPre` 先落 CN），并在设备上实测 `iw reg get` 为 `country CN`、热点单元持续 active、不再复位。

**仍未完成**：第二次 fleet 启动（profile 符号链接修好后）尚未在真机上验收；`mu300-identity`/`mu300-kmsg-*` 在 bind 生效后的行为、`mu300-vendor` 在 tmpfs 根上的 userland 布置都还没实机确认。

## 2026-12-16：标准化（对照 NixOS 27.05 评审）

- `admin` 默认账号只在独立镜像创建（`lantian.mu300.defaultAdmin`，默认 true）；fleet 适配层设为 false，fleet 用户由 secrets/userborn 管理。残留账号在设备上已被 userborn 锁定（shadow `!*`）。
- `systemd.services.nix-daemon` 由 fleet host 用 `mkForce` 打开（colmena `ssh-ng` 推送需要）；独立镜像仍关闭。
- userland 与内核模块树抽成 `pkgs/mu300-userland.nix` / `pkgs/mu300-kernel-modules.nix`，模块与 rootfs builder 共用；构建期工具改用 `pkgs.buildPackages`，脚本 shebang 一律显式指向目标平台 `pkgs.bash`。
- `modules/mu300.nix` 新增 `lanInterface`、`lanAddress`、`tmpfsRoot`、`defaultAdmin` 选项；`mu300-fleet.nix` 声明 `lantian.mu300.tmpfsRoot = true`，activationScript 改成 `{ text; deps; supportsDryActivation; }` 结构，`mu300-reachable` 使用 `lanInterface`/`lanAddress`，等待 540 s。
- `mu300-lock-slot` 写 `misc` 前校验块设备 PARTNAME 必须是 `misc`，写后回读失败会恢复原 32 字节块；`rearmSlot` 与 `lockSlot` 互斥由 assertion 保证；`containers` 在交叉构建下断言失败。
- `mu300-sdcard@` 单元拒绝除 `mmcblk1p1` 以外的 `%I`；热点注释与实际行为对齐。
- `mu300-invariants.sh`/`mu300-deploy.sh` 统一判据：`sbin/init` 可执行真文件、`lib/modules` 存在、固件 SHA256SUMS 必存在且通过、系统闭包 etc 的 udev 规则不含 mmcblk0；部署与 invariants 均含这些检查；`tests/self-check.nix` 对 8 条判据逐一造坏归档验证会拒绝。
- flake：`nixosModules.fleet` 自包含（带 `_module.args` 与 `modules/mu300.nix`）；`checks.x86_64-linux` 用 x86_64 原生 pkgs 跑 4 项检查，`formatter.x86_64-linux` 存在。
- fleet host：`hosts/f50/host.nix` 加 `low-ram` tag（coredns/powerdns/knot/exporter 由它跳过），去掉 `firewalled`；`configuration.nix` 开 `lantian.enablePodman`、关 `lantian.backup`、防火墙端口改用 `LT.portStr.DNS/mDNS`；`Makefile` 里 tag 目标（如 `make servers`）不再包含 `manualDeploy` 主机。

## 2026-12-16 晚：5G IPv6 下发给 USB/Wi-Fi 客户端

- 现状：`mobile-data` 从 `sipa_eth0` 的 RA 学运营商下发的 `/64`（当时 `2408:8940:10:2d75::/64`），把它挂到 `br-lan`（`::1/64`）并让 IPv6 默认路由走 `sipa_eth0`；设备自身经 IPv6 访问 `[2400:3200::1]` 得到 HTTP 404。
- 此前 `br-lan` 的 networkd 关了 `IPv6SendRA`/`IPv6AcceptRA`，`dnsmasq` 也只有 IPv4 的 `dhcp-range`，所以客户端只有 IPv4。现在 `services.dnsmasq.settings` 增加 `enable-ra = true` 和 `dhcp-range = "::,constructor:br-lan,ra-stateless"`：dnsmasq 按 `br-lan` 当前全局前缀发 RA（RDNSS）并回无状态 DHCPv6，前缀随 `mobile-data` 重拨更新。
- fleet 的 `MU300_LAN` 防火墙 zone 增加 UDP 547（`port-audit` 白名单同步），networkd 的 br-lan RA 保持关闭以免与 dnsmasq 双 RA。
- 2026-12-16 通过 colmena 部署到设备（系统 `r020xgq3…`）：`dnsmasq` 日志显示 `DHCPv6 stateless on br-lan`、`router advertisement on br-lan`，`systemctl --failed` 为空、`port-audit` 0 violations；USB 客户端 `usb0` 拿到 SLAAC 地址 `2408:8940:10:2d75:e749:4f0e:cede:d9c9/64` 与前缀路由，手机发来 DHCPv6 information-request。客户端临时加 `2400:3200::1/128 via <br-lan 网关> dev usb0` 后 `curl -6` 经设备转发返回 HTTP 404，测试路由已删除。

## 资料位置

- 设备配置与构建入口：`flake.nix`、`hosts/f50/`、`modules/`、`pkgs/`。F50 独立配置在 `hosts/f50/configuration.nix` 声明 CN 国家码和热点；热点服务仅在 `/etc/mu300/hotspot.conf` 存在时启动。该密码按用户要求明文保存在 Nix 配置及可读取的 store 中。
- 新构建的 rootfs 默认不创建 `/etc/mu300/rescue`，包括 init 缺失在内均不会自动开启无认证 root telnet。需要救援时须先确认物理接入和风险；此改动尚未部署到旧系统。
- `firmware/` 是从设备原厂镜像读回的 8 个 blob（`wcnmodem.bin`、`wifi_board_config*.ini`、`bt_configure_pskey.ini`、`bt_configure_rf.ini`、`gnssmodem.bin`、`regulatory.db(.p7s)`），带 `SHA256SUMS`；rootfs 构建直接装入 `/lib/firmware`。此前每套系统是手工从运行中的系统 cp 过去的，不可复现。`bluetooth-start` 硬编码 `/usr/lib/firmware`，单元启动前建同名软链。
- `pkgs/mu300-rootfs.nix` 用 `pkgsStatic`（musl）编译 `mu300-keys` 与 `mu300-bt-init`：上游把它们作为静态 arm64 二进制发布，直接复制 overlay 旧路径时这两个文件不存在。静态链接已验证（无 `INTERP`）。
- 部署到独立目录时要先 `gzip -dc` 到本地 tar 再流式 `tar -x` 进 `/mnt/mu300-disk/<新目录>`，并在设备上校验 init、`etc/mu300/default-boot` 是非链接文件、`lib/firmware/SHA256SUMS` 全部通过（`sha256sum -c --quiet` 看退出码；本机中文 locale 下 `grep OK` 会误报）。2026-12-14 一次 USB 连接在流式解包时被重置、设备同时重启（原因未确定，无分区写入失败记录），重试时改为先解压到本地 tar 后一次成功。
- 外部系统启用板级模块后可构建 `config.system.build.mu300Rootfs`；`nixosModules.fleet` 已用真实 fleet server 组合求值且**完整构建通过**（`tests/fleet-eval.nix`，失败断言为空）。`nixos-config` 现在有自己的 F50 元数据（`hosts/f50/host.nix`：`index = 133`、`hostname = 192.168.77.1`、`sshPort = 2222`、`manualDeploy`），`tests/fleet-eval.nix` 已改用 `LT.this = real.hosts.f50` 并直接引入 fleet 仓库自己的 `hosts/f50/configuration.nix`（它再引入本仓库的模块与 `hosts/f50/configuration.nix`）。此时 `FLEET_DIR=<nixos-config 绝对路径> nix eval --impure --file tests/fleet-eval.nix` 给出 `failedAssertions = [ ]`、toplevel `nixos-system-f50-…`、rootfs `mu300-rootfs-nixos`。`FLEET_DIR`/路径输入都要绝对路径，`path:../…` 会被 flake 拒绝。**注意**：不要在同一求值里再单独引入本仓库的 `nixosModules.default`，那会和 fleet 的 `f50-mu300` 输入形成两份同名模块（`lantian.mu300.enable` 重复声明）。
- **fleet 镜像**（历史：`nixos43` 一次，功能不完整已回退）现在保留 `lantian.mu300.router.wifi` 的默认开启：关掉热点反而会让 regdomain 停在 `country 00`，networkd 的 IPv6 多播在固件睡着时发射，SC2355 重初始化后整机复位（见 2026-12-15 晚的记录）。`sops-install-secrets`、`nginx`、`netns-instance-*` 仍显式关闭。
- 当前 Wi-Fi 与 USB LAN 经用户和客户端测试，移动数据可用。蓝牙已实测可用（`nixos17`）：`mu300-bluetooth` 上报 `Marlin3 Bluetooth initialised on /dev/ttyBT0 (pskey 176 bytes, rf 252 bytes)`，`btmgmt info` 列出 `hci0`，地址由 machine-id 派生的本地管理地址（两次冷启动相同），`Powered: yes`，BR/EDR+LE 可用，`NRestarts=0`。`mu300-buttons` 与静态 `mu300-keys` 在运行，但具体按键未被人工按过；`/etc/mu300/reset-pin` 默认 `off`（五次按会切到挂载不了 `/data` 的 Android，10 秒长按重置设置）。GNSS、RESET、microSD、热保护触发和容器尚未验证；OpenWrt 管理界面未移植。
- 2026-12-14 `nixos18` 实测：热点配置为 `BAND=5`/`CHANNEL=auto`/`COUNTRY=CN`，hostapd `AP-ENABLED`，实际工作频点 5180 MHz（信道 36，非 DFS）；`br-lan` 同时有 `192.168.77.1/24` 与 `2408:…::1/64`；`sipa_eth0` 取得运营商 IPv4；`AT+CEREG: 2,1`。`lock get` 可用（mode 134/auto、gran 1、EN-DC 1、LTE/NR 频段未锁、给出 NR/LTE 能力列表）。`sms list` 可用；SMS 转发服务仅在 `/etc/mu300/sms-forward.conf` 存在时启动（当前未配置）。数据灯为 `sc27xx:blue`，Wi-Fi 灯为 PMIC 键盘背光（48）。
- SD 卡：`nixos19` 部署了 udev 规则（`99-local.rules` 第一、二行，`KERNEL=="mmcblk1p1"`），卡在第一分区的 `add` 事件启动 `mu300-sdcard@%k`，挂到 `/mnt/sdcard`；`remove` 事件卸载。规则只匹配 `mmcblk1p1`，**永不包括内部 eMMC 的 `mmcblk0p*`**，也不会格式化任何东西。设备目前未插卡，规则已 reload、模板单元已加载，实际挂载尚未验证。
- 管理接口（`mu300-api`）：`nixos21` 上 `--methods` 列出 102 个方法，24 个只读方法（`wifi/data/sim/voice/radio/lock/vpn/sms/lan/system/extra/ttl/tcp/traffic/power/led/zram/cpu/update/packages/docker/job` 的 get/list/status）全部有正常响应，没有 unknown-method。`overview` 返回真实运行数据（含 `os`、`rat`、流量、接口地址）。
- API 里的 `"system":"ubuntu"`、`"user":"ubuntu"` 是上游对"非 OpenWrt"的命名（`SYS=ubuntu` 分支），不是真的 Ubuntu；真实系统看 `overview.os`。它按 Ubuntu 的 `ssh.socket`/`ssh.service` 判断与开关 SSH，所以板级模块给 `sshd.service` 加了 `aliases = [ "ssh.service" ]`：`systemctl is-active ssh.service` 为 active，API 的 `system.ssh` 从 false 变 true。
- 热保护（`nixos21`）：实际运行时日志 `kernel thermal zone soc-thmzone throttles the CPUs: watching only, power-off at 105000 mC stays`——内核自带 `step_wise` 被动 trip（`trip_point_0..2_temp`）已绑定 cpufreq，guard 按设计只监视并保留 105 C 断电。用 `MU300_SYSROOT` 假根单轮实测其自身逻辑：86 C 时把 4 个 policy 的 `scaling_max_freq` 从 3000000 降到 2000000、生成 `thermal-capped`/`thermal-alarm` 并按 `mu300-led alarm on` 报警；降到 70 C 后一轮内恢复 3000000、删除两个标记并 `alarm off`。真实升温未做（无法在不冒险的情况下制造），传感器读数正常：soc 34768、chg 35406 mC 等，`osctsen`/`outtsen` 两个 zone 无读数（guard 会跳过空读数）。
- 部署工具（`mu300-deploy`，本次实测于 `nixos23`/`nixos24`）：把一个 `rootfs.tar.gz` 装成 `<disk>/<name>` 并选中下次启动。`nixos24` 由该工具从 `nixos23` 里装出（30 s），重启后 `/dev/loop0[/nixos24]`、systemd running、无失败单元，热点/蓝牙/移动数据/`cp_diskserver` 全 active，`stage=boot-locked`+`default-boot-linux`，`misc` 槽位块 md5 仍为 `b384800e…`，`AT+CEREG: 2,1`。它自动补 `/opt/mu300/android` 的 vendor 目录（镜像里没有）。反面用例：非 rootfs 归档被拒（无 init），半成品目录被删、`boot-os` 未改；名字大写被拒。
- 身份跨部署保持（`mu300-identity` + `mu300-identity-save`）：每个系统目录有独立的 `/etc`、`/var`，原来每装一套系统 SSH 主机密钥都会变（客户端报 host key changed），蓝牙地址也会变（由 activation 生成的 machine-id 派生）。实测确认过：`nixos23` 与 `nixos24` 的 `ssh_host_ed25519_key.pub` 与 `bdaddr` 都不同。现在主机密钥与 `bdaddr` 存在 `<disk>/.mu300/identity`，`mu300-identity` 在 sshd-keygen/sshd/蓝牙之前恢复，`mu300-identity-save` 在系统起来后归档本机新生成的密钥（`mu300-bluetooth` 是 Type=simple，"after" 只保证 exec，脚本稍后才写地址，所以该单元先 `sleep 20`）。
- 实测：`nixos26` 起把密钥写进 `.mu300/identity`；随后 `nixos28`、`nixos29` 两套新系统里 `ssh_host_ed25519_key.pub` 始终是 `eaa51f81…`，`/sys/class/bluetooth/hci0` 地址始终 `9A:93:55:B4:9B:CD`（`nixos28` 之前是每次部署都变）。三次启动都 `stage=boot-locked`+`default-boot-linux`，`misc` 槽位块 md5 仍 `b384800e…`，`sshd`/`mu300-bluetooth`/`mu300-hotspot`/`mu300-mobile-data` 全 active。
- 流量账本本身就在磁盘上（上游设计）：`<disk>/.mu300/traffic/ledger`，所以换系统不会丢计数。实测基线 `today rx=22225313`，部署 `nixos30` 后为 `22226043`、`nixos31` 后为 `22227165`，连续累加而不是归零。我曾额外把 `/var/lib/mu300` 整个目录也持久化，核对源码后确认那是多余的一层，已撤回；现在源码与设备上运行的 `gzvxdiyrvwaw60y7llagb1flgwmhjm60-mu300-rootfs-nixos` 是同一个构建（撤回后 `nix build` 直接命中同一 store 路径）。
- `nixos31` 终态：`/dev/loop0[/nixos31]`、systemd running、无失败单元、`stage=boot-locked`+`default-boot-linux`，`misc` 槽位块 md5 `b384800e…`，SSH 主机密钥 `eaa51f81…` 与蓝牙 `9A:93:55:B4:9B:CD` 都是延续值，`mu300-hotspot`/`mu300-bluetooth`/`mu300-mobile-data`/`mu300-cp_diskserver` 全 active；保留 `nixos30` 作回退。
- 主机防火墙（补上了上游文件）：上游的 `mu300-firewall.service` 与 `/etc/mu300/firewall.nft` 本来只存在于 overlay 的 `etc/` 里，而 rootfs 只复制 `opt`/`usr`，所以设备上一直是 `mu300-firewall.service not-found`、cellular 侧没有过滤（`mu300-toolkit` 的 `after=` 也指向了不存在的单元）。现在模块用 `environment.etc."mu300/firewall.nft".source` 发出该文件并定义同名 oneshot（`nft -f`，`sysinit.target`、`network-pre.target` 之前）。实测 `nixos32`：单元 active/exited，`nft list table inet mu300_filter` 内容与上游一致（`sipa_eth*` 入站除已建立/ICMP 外 drop，`br-lan` 与 lo 放行），移动数据 active、`AT+CEREG: 2,1`，主机经 USB 走设备 NAT 访问外网 HTTP 301 不受影响。`mu300*` 单元里已没有 not-found。
- 管理接口的写路径也实测过两条（都恢复了默认值）：`cpu.profile {"name":"performance"}` → `scaling_governor` 变成 `performance`，再 `{"name":"balanced"}` → 回到 `schedutil`；`tcp.set {"value":"bbr"}` → `net.ipv4.tcp_congestion_control=bbr` 且 qdisc `fq`，再 `{"value":"default"}` → 回到 `cubic`。注意参数名是上游定义的（`cpu.profile` 用 `name`，`tcp.set` 用 `value`），传错字段会得到 `unknown-field` 而不是静默失败。
- 加入 `mu300-firewall` 后再跑 fleet 组合求值：`failedAssertions` 仍为空（oneshot 单元按 fleet 策略豁免加固），fleet rootfs 仍能生成。
- 面板的实际障碍与修法（`nixos35`）：上游页面本身只是四个静态文件，用 `cockpit.spawn(['/opt/mu300/bin/mu300-api', M])` 调后端，所以不需要下载任何 extra。真正的困难是 cockpit 在本仓库的 aarch64 交叉构建下坏了三处，我在 flake 的 cross 模块里用 overlay 修（都写了原因）：`sscg` 把 `help2man` 放进 target 的 buildInputs（交叉时配置期找不到）；`cockpit` 只把 `pam` 放 nativeBuildInputs（交叉时看不到 target 的 `security/pam_appl.h`）；以及 `gdbus-codegen` 只有 target glib 提供（补 build 平台 glib 到 nativeBuildInputs）。另外 `environment.pathsToLink = [ "/share/cockpit" ]` 才让页面进 system profile。
- `systemd.network.wait-online` 在 `cockpit.socket` 拉入 `network-online.target` 后就失败（移动接口启动慢于任何短超时），把启动拖成 degraded；本项目网络本来就由自己的脚本拉起，f50 配置里已关闭该等待。
- 归档不变量检查已进 flake（`checks.aarch64-linux.rootfs-invariants`、`…invariants-reject-broken`），两个都实测构建通过；脚本 `pkgs/mu300-invariants.sh` 与 `mu300-deploy` 用同一套判据。第一次实现把归档解到临时目录后清理失败（归档里是 store 的只读权限，构建用户删不掉），加了 `chmod -R u+w` 的 EXIT trap 才通过；这类"检查自己"的失败也会被 `invariants-reject-broken` 暴露出来。加检查后 `flake.nix` 变了但 `.#rootfs` 的输出路径仍是 `hg52v8zkg…`（与设备上 `nixos35` 相同），源码与设备没有分叉。
- 设备设置跨部署保持：`/etc/mu300` 下的真实文件（`hotspot.conf`、`mobile-data.conf`、`tcp.conf`、`ttl.conf`、`reset-pin`、`default-boot` …）由 `mu300-identity` 在启动早期从 `.mu300/identity/etc/mu300` 恢复，`mu300-identity-save` 反向镜像，并**删除源里已不存在的文件**（`tcp.set default` 会删 `tcp.conf`，不删的话下次部署会把 bbr 又带回来——这是实测发现并修掉的）。
- 同时修掉一个真 bug：`mu300-toolkit` 的 `ConditionPathExists` 在模块里写成了普通列表，systemd 对同类多个条件是 **AND**，而上游用的是带 `|` 的 OR；结果只有三个配置文件都存在才会应用设置，`tcp.conf` 单独存在时 `mu300-toolkit` 从不运行。改成 `|` 前缀后实测：`nixos37` 启动即应用 `tcp.conf` 的 `ALGO=bbr`（`sysctl` = bbr）。
- 最后把设备恢复成原状并验证反向：删掉 `/etc/mu300/tcp.conf`、`sysctl` 回 `cubic`，save 后快照里也没有 `tcp.conf`；再部署 `nixos39` 启动后 `/etc/mu300` 里确实没有 `tcp.conf`、`sysctl` 为 `cubic`，`mu300-toolkit` 因无设置文件而 inactive（符合 OR 语义）。`nixos39` 其他状态：running、无失败单元、热点 5 GHz、热点/蓝牙/移动数据/防火墙/`cockpit.socket` 全 active，`misc` 槽位块 md5 仍 `b384800e…`。
- 面板的两个实际修法（`nixos42`）：页面必须作为 `services.cockpit.plugins` 的 plugin 包（`share/cockpit/mu300`）才会被链接进 `/etc/cockpit/share`，`environment.pathsToLink` 单独用是无效的；`cockpit-ws` 通过 `XDG_DATA_DIRS` 找页面（编译期 datadir 只有自带的 `static`），所以给 `cockpit-wsinstance-https@`/`-http` 设 `XDG_DATA_DIRS=/etc/cockpit/share`，否则 `networkmanager`、`systemd`、`mu300` 全是 404 而 `static` 正常。用 curl 的 `-u admin:admin` 或 POST `/login` 都是 405/`cockpit=deleted`（cockpit-tls 的登录只走浏览器会话），所以登录与页面内容仍需你在浏览器打开 `https://192.168.77.1:9090`、用 `admin`/`admin` 确认。
- SD 卡自动挂载曾因 `${pkgs.util-linux}/bin/mkdir` 不存在而 203/EXEC 失败（util-linux 没有 mkdir），改成 coreutils 后正常。
- 板上没有 IPv6 上游（`sipa_eth0` 只有 link-local），之前 `br-lan` 发 RA 会让客户端拿到无处可去的全局 IPv6 并优先 AAAA，实测经 USB 访问 `example.com` 超时而 `1.1.1.1` 返回 301。已关闭 `IPv6SendRA`/`IPv6AcceptRA`。
- fleet 镜像实测（`nixos43`，由 nixos-config 的 f50 host 构建的 `mu300Rootfs`）：**能启动**、hostname `f50`、`br-lan` 拿到 `192.168.77.1/24`、`sshd` 在 2222 可登录、面板与 SD 规则就位。但**功能不完整**，已回退到 `nixos42`：`mu300-vendor` 反复重启（`/opt/mu300/bin/android-vendor-start: 88: /var/log/android-logcat.txt: 只读文件系统` 与 `95: mount: 未找到命令`，退出码 127），连带 `mu300-mobile-data`/`mu300-hotspot` 停在 activating；另有 11 个失败单元（`sops-install-secrets`、`userborn`、`systemd-remount-fs`、`nginx`、`netns-instance-*`、`systemd-zram-setup@zram0`、`getty@tty1`、`serial-getty@ttyS1`、`enable-ksm`、`mu300-sdcard@`）。已定位的两条根因：fleet 的沙箱把 `/var/log` 设为只读（需要 `ReadWritePaths`/`ProtectSystem=false`），以及单元 `PATH` 里没有 `mount`（util-linux 不在镜像闭包，需要给单元加 `path = [ pkgs.util-linux … ]`）。
- 部署安全网：`mu300-boot-watchdog` + `mu300-reachable`。部署工具写 `<disk>/.mu300/try-boot`（上一套系统名），新系统若在 600 s 内没有「sshd 起来且 br-lan 有 192.168.77.1」就把 `boot-os` 改回去并重启；`mu300-reachable` 成功后删掉 `try-boot`。实测 `nixos43` 里两个单元都执行成功（`try-boot` 被清除）。`boot-ok` 标记在 `/run/mu300-boot-ok`（`/run/mu300` 目录会被 RuntimeDirectory 清理）；`mu300-reachable` 等 540 s，短于 watchdog 的 600 s。
- **rootfs 闭包过滤的隐藏 bug（已修）**：`pkgs/mu300-rootfs.nix` 为了跳过内核用了 `case "$name" in *-linux-[0-9]*) continue`，这个模式同时匹配 `util-linux-2.42.4-mount` / `-swap` / `-bin`，于是这些 store 路径被静默丢弃。表现是单元里 `${pkgs.util-linux}/bin/mount` 存在但设备上该路径不存在（`mount: 未找到命令`、`mkswap binary not available`、userborn 的 203/EXEC）。现在只跳过 `linux-<版本>`、`linux-modules-<版本>`、`linux-headers-<版本>`。判断镜像是否完整可用 `tar -tzf rootfs.tar.gz | grep util-linux.*-mount`。
- util-linux 在现行 nixpkgs 里把 `mount`/`umount`/`mkswap` 拆到独立输出（`-mount`、`-swap`）。单元的 `path` 与 nixpkgs 生成的单元都按名字调用它们，所以 BSP 模块把这两个输出显式加进 `environment.systemPackages`，`tools` 里也用 `if builtins.elem "mount" pkgs.util-linux.outputs then pkgs.util-linux.mount else pkgs.util-linux`。
- fleet 镜像的失败单元在 `nixos46..49` 上逐个处理后的现状：已修好 `enable-ksm`（板级内核无 KSM）、`getty@tty1`/`autovt@tty1`/`serial-getty@ttyS1`（无 VT/串口控制台）、`systemd-zram-setup@zram0`（`boot.kernelModules` 补 `zram`）、`userborn`（它的 ExecStartPost 指向 util-linux `-bin/bin/mount`，该输出里没有 mount；改用 `users.mutableUsers = false` 静态管理账户）。仍失败：`netns-instance-coredns-authoritative`、`netns-instance-powerdns-recursor`、`nginx`、`sops-install-secrets`（f50 没有 per-host age 密钥，`secret-common-dnssec.yaml` 解不开）、`systemd-remount-fs`。
- `mu300-vendor`/`mu300-cp_diskserver`/`mu300-refnotify` 的脚本要 bind mount 与 chroot，fleet 预设的 confinement 会挡住 `mount --bind`/`chown`/`chroot`。当前适配层为让 vendor 栈先跑起来，给这三个单元保留 `lantian.harden.<name>` 键但把 `enableConfinement` 设为 false，并放宽了 capability/namespace（见 `modules/mu300-fleet.nix`）；**这是已知的加固欠账**，正确做法是恢复预设、给这三个单元写 confinement 的 BindPaths 白名单（/dev、/proc、/sys、/run、/opt、/etc/mu300、/var/log、/mnt/mu300-disk）。
- 设备现在跑独立镜像 `nixos51`（`/dev/loop0[/nixos51]`，0 失败单元，vendor/移动数据/热点/cockpit active，`AT+CEREG: 2,1`，USB 经设备出网 HTTP 301，SD 挂在 `/mnt/sdcard`，热点 5 GHz，`misc` 槽位块 md5 仍 `b384800e…`）。
- 面板登录失败的根因（已修，`nixos52`/`nixos53`）：PAM 认证其实成功了（`pam_unix(cockpit:session): session opened for user admin(uid=1000)`），但 `cockpit-session` 随后 `status=2/INVALIDARGUMENT` 退出。原因在交叉构建：cockpit 的 `patchShebangs` 把 `cockpit-bridge` 的 `#!/usr/bin/env python3` 改写成了**构建平台**（x86_64）的 python 路径，设备上不存在，于是该文件被 bash 当脚本执行（`import: command not found`）。flake 的 cross overlay 里加了 `postFixup`，把 shebang 改成目标平台 `${prev.python3}`；实测 `su admin -c cockpit-bridge --version` 正常，`curl -u admin:admin https://127.0.0.1:9090/cockpit/login` 返回 200 且 `cockpit-session@…` 单元处于 active running（之前是 failed）。
- 同一原因还打在 `cockpit-askpass` 上：面板里点 "Limited access" 提权时报 `.cockpit-askpass-wrapped: line 2: import: command not found` 然后 `sudo: no password was provided`。`postFixup` 已改成用 `grep -rlF` 扫 `$out` 下所有引用构建平台 python 的文件并逐个改写 shebang（不再只处理 `cockpit-bridge`）。`nixos54` 上 `cockpit-askpass` 已由目标 python 执行。
- 关于 `/cockpit/<page>/…`：浏览器里页面其实正常（用户已看到 MU300 页的提示文案），之前的 404 是 curl 不带会话头/路径 cookie 造成的假象，不是缺陷。
- **2026-12-14 的重启循环：根因是 Wi-Fi AP 首次拉起时规则域没落地，SC2355 驱动重初始化固件后整机掉电**（不是看门狗、不是供电、不是 panic）。证据链：①`last -x` 把其中一次标 `crash`；②`pstore` 的 `console-ramoops-0` 最后一行是 `mtty_dma_buf_free`/`sprd-wlan: read prj_name err`，**没有** panic；③内核报 `ump9620-wdt … running with 60 s timeout`，但给 systemd 加 `RuntimeWatchdogSec=45s`（`WatchdogDevice=/dev/watchdog0`、PID1 持有 fd）后循环照旧，看门狗假设被证伪；④写盘 900 MB、scp 300 MB、解包 480 MB 归档各 4 分钟重负载**都没有**重启；⑤`systemctl restart mu300-hotspot` 一次就复现重启，而先在设备上手动 `iw reg set CN` 后再 restart 就不重启（`AP-ENABLED` 正常）。
- 机制：hostapd 首次起 AP 前，WCN 固件还处于 power-off，驱动把 `CMD_SET_REGDOM` 丢掉（`sc2355_get_cmdbuf Drop command CMD_SET_REGDOM in case of power off`），hostapd 的 `COUNTRY_UPDATE` 也失败（`sc2355_reg_notify failed to set regdomain`），驱动随后 `sprd_uninit_fw invalid operation mode` 重初始化固件而掉电。AP 起来之后 `iw reg set CN` 能成功，所以**首次之后的 restart 是安全的**。
- 已部署的修法（`mu300-hotspot`）：`tools` 补 `iw`；`ExecStartPre` 等 wlan0 出现、置 up 并 best-effort 设置国家码（芯片睡着时该写入会被丢弃，不阻塞启动）；`ExecStartPost` 在 AP 起来后循环 10 次确认 `iw reg get` 落到 `country CN`（日志写 `regdomain CN still not set` 时表示仍没落）。实测 fleet 设备：`mu300-hotspot` active、`moli-pocket-wifi` ch36 80 MHz、`country CN: DFS-FCC`，客户端关联并完成四次握手。`docs/RECOVERY.md` 旧文里「发一次 scan 唤醒芯片」的做法已删除（睡着时 scan 只会返回错误且可能触发驱动重初始化）。
- 仍存在的残余风险：**每次开机第一次起 AP 时**规则域由 hostapd 自己落地，这一次如果失败仍会掉电一次（表现为开机后约 37 s 内重启一次，下一次通常成功）。彻底的解法在驱动/固件侧（提前上电或在 power-on 后再发 `CMD_SET_REGDOM`），属于上游问题。
- 这轮加的持久取证：`<disk>/.mu300/boot-history`（每次启动一行：时间/boot id/uptime/slot，写入在早期用户空间，硬重启后仍在）与 `<disk>/.mu300/kmsg.log`（`dmesg --follow` 落盘 + 每 5 s `sync`，`mu300-kmsg-disk`/`mu300-kmsg-sync`）。有了它，下一次硬重启的最后几行内核日志不再随 journald 丢失。
- `mu300-vendor` 在独立镜像里报 `android-vendor-start: 88: /opt/mu300/bin/logdw: No such file or directory`：上游把 `logdw`（liblog 的 sink）当静态二进制发布，之前我只编了 `mu300-keys`/`mu300-bt-init`。现在 `pkgs/mu300-rootfs.nix` 一起编 `tools/logdw/logdw.c` 并装进 `/opt/mu300/bin`，`/var/log/android-logcat.txt` 有内容（38 KB）。
- 尚未具备：`podman` 未安装（容器未验证）；无 `/dev/gnss*` 或 GNSS tty（`gnssmodem.bin` 仅作为固件存在，驱动未暴露接口）；管理面板、频段/小区锁定的写操作、microSD、热保护触发均未验证。
- 历史备份：`~/f50-work/backup_2026-10-21_21-38-22/`；模组分区备份：`/mnt/share/backups/f50/2026-12-13/nvdump`。存在备份不构成写禁区的许可。
- 历史 GPT：`~/.cache/ai-agent/f50/gpt.head`、`gpt.tail`；操作日志及 blob：`~/.cache/ai-agent/f50/img/`。
- 上游源码和内核由 `flake.lock` 固定。当前系统构建及部署状态必须现场核对，不把 store 路径或旧日志视为已部署证明。
