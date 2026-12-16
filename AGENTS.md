# F50 / MU300 agent 工作约定

这是供 agent 维护的板级 NixOS 仓库。开始操作先读本文件和 `docs/RECOVERY.md`，以设备实际状态、原始日志和源码为准，不把历史交接或文档中的旧状态当作当前事实。保留其他人的工作区与暂存改动。

- `flake.nix`、`flake.lock`：上游与 nixpkgs 固定版本、系统和 rootfs 入口。
- `hosts/f50/`：设备配置；`modules/`：板级模块；`pkgs/`：rootfs 和辅助程序。外部 NixOS 配置启用板级模块后，可从 `config.system.build.mu300Rootfs` 构建其自身 rootfs；`nixosModules.fleet` 是尚在验证的 fleet 适配模块，不代表完整兼容。
- `docs/RECOVERY.md`：设备识别、证据、恢复限制和资料路径；`docs/zte_f50_1v8_testpoint.png`：测试点照片。
- `firmware/`：从设备原厂镜像读回的固件 blob 与 `SHA256SUMS`，rootfs 构建装入 `/lib/firmware`；不要拿别的机器的 blob 顶替。
- 本机不参与构建，Nix 构建使用远端构建器并设置 `--max-jobs 0`。部署、构建成功和真实设备验证分别报告。
- 设备上装新系统：`mu300-deploy --name nixosNN <rootfs.tar.gz 或其 store 目录>`；`mu300-deploy --list` 看目录与下次启动。它只解包到 `<disk>/<name>.new`、校验（可执行 init、真实文件 `etc/mu300/default-boot` 内容为 `linux`、固件校验和）、补齐 `/opt/mu300/android` 的 vendor 目录，最后原子写 `.mu300/boot-os`；失败会删掉半成品并且不改启动项。它不写分区表、`misc` 或 boot 镜像。
- rootfs 的 store 闭包由 `pkgs/mu300-rootfs.nix` 复制；跳过内核只匹配 `linux-<版本>`/`linux-modules-<版本>`/`linux-headers-<版本>`，**不要用 `*-linux-[0-9]*` 这类宽模式**（它会吞掉 `util-linux-*-mount`）。改完用 `tar -tzf rootfs.tar.gz | grep util-linux.*-mount` 与 `grep -c 'util-linux.*-swap'` 自查。
- fleet 集成里 `mu300-vendor`/`mu300-cp_diskserver`/`mu300-refnotify` 必须保留 `lantian.harden.*` 预设（fleet 断言要求 confinement），但它们要 bind mount 与 chroot：正确做法是给这三个单元写 confinement 的 BindPaths 白名单，不要放宽 capability 或关掉预设。
- 归档不变量检查：`nix build .#checks.x86_64-linux.rootfs-invariants`（用 x86_64 原生 pkgs 跑，rootfs 本身是交叉构建产物；校验 `etc/mu300/default-boot` 是内容为 `linux` 的真文件、无 `etc/mu300/rescue`、系统闭包里的 `init` 与 initramfs 实际执行的 `sbin/init` 都是可执行真文件、`lib/modules/<release>` 存在、`lib/firmware/SHA256SUMS` 必须存在且校验通过、系统闭包 `etc` 里的 udev 规则不出现 `mmcblk0`）。`#checks.x86_64-linux.invariants-reject-broken` 用 8 个故意坏掉的归档逐一确认每条判据都会拒绝，防止检查本身空转。脚本在 `pkgs/mu300-invariants.sh`，`mu300-deploy` 与它共用同一套判据。另外两个判据型检查：`.#checks.x86_64-linux.try-boot`（`tests/try-boot.nix`，回退计数与改写 `boot-os` 的分支）与 `.#checks.x86_64-linux.panel-i18n`（`tests/panel-i18n.nix`，浏览器语言标签到 `zh_CN` 的匹配）。`checks.aarch64-linux` 是同组别名。
- 本机构建一律 `--max-jobs 0` 走远端 builder；`modules/mu300.nix` 里 userland/内核模块树用 `pkgs.buildPackages` 的 bash/kmod（flake 默认交叉到 x86_64 构建），`pkgs/mu300-userland.nix` 与 `pkgs/mu300-kernel-modules.nix` 被模块与 rootfs builder 共用。
- 模块选项：`lantian.mu300.{lanInterface,lanAddress}` 决定 reachability 判定；`tmpfsRoot` 由 `mu300-fleet.nix` 设为 true，激活脚本据此在 tmpfs 根上布置 `/opt/mu300`、`/lib/modules`、`/lib/firmware`；`defaultAdmin` 默认 true 只在独立镜像建 `admin` 账号，fleet 适配层设为 false。`rearmSlot` 与 `lockSlot` 互斥（assertion），`containers` 只允许原生 aarch64 构建（assertion）。
- fleet 组合求值：`FLEET_DIR=$PWD/../nixos/nixos-config nix eval --impure --file tests/fleet-eval.nix`，`FLEET_DIR` 与 flake 的路径输入都必须绝对路径。fleet 仓库现在有 F50 自己的元数据（`hosts/f50/host.nix`），脚本用 `LT.this = real.hosts.f50` 并直接引入 fleet 的 `hosts/f50/configuration.nix`；不要再单独引入本仓库的 `nixosModules.default`，否则同名模块会重复声明。
- 目标是既可独立启动，也可作为 `nixos-config` server 主机的板级支持；以 `venus-mainline` 的接口与实际内核配置为对照，不移植会写入 F50 禁写分区的启动同步逻辑。`sops-install-secrets`/`nginx`/`netns-instance-*` 在该主机上显式关闭；改这些之前先看 `docs/RECOVERY.md` 里的 fleet 结果。
- fleet 形态的根布局与 `nixos-config` 其它主机一致：`/` 是 tmpfs，唯一持久化文件系统是 btrfs 的 `/nix`（内部 eMMC 上 GPT 名 `nix`、label `NIXOS_NIX` 的分区，由项目 initramfs 的 `mount_fleet` 在 `switch_root` 前挂好，同时 bind 到 `/mnt/mu300-disk` 供 `.mu300/*` 使用）。系统不走 rootfs tar，而是 `nix run .#colmena -- apply --on f50`（`hosts/f50/configuration.nix` 已设 `deployment.buildOnTarget = false`，板级配置默认关 `nix-daemon`，fleet host 用 `mkForce` 打开）。Wi-Fi 保持**开启**，热点按 OpenWrt 做法先开 AP 再落 regdomain（`mu300-hotspot` 的 `ExecStartPre` 只 best-effort，`ExecStartPost` 重试）。
- fleet host 配置位于 `../nixos/nixos-config/hosts/f50/`：`host.nix` 带 `low-ram` tag（coredns/powerdns/knot/exporter 由它跳过）、`manualDeploy = true`（`Makefile` 的 tag 目标会跳过 manualDeploy 主机）；`configuration.nix` 开 `lantian.enablePodman`、关 `lantian.backup`，使用板级 `lantian.mu300.*` 选项而不是直接 `mkForce` 板级单元。fleet 适配层对 `mu300-vendor`/`mu300-cp_diskserver`/`mu300-refnotify` 暂时 `enableConfinement = false`（vendor chroot 需要），这是已知加固欠账。
- `hosts/f50/configuration.nix` 的 `system.stateVersion = lib.mkDefault "26.05"` 与 nixos-config 的 `LT.constants.stateVersion` 一致（fleet 主机由上层强制同一值），不要单独调回旧版本。
- 容器：`lantian.mu300.containers = true` 装上 podman（`dockerCompat`）并补 `overlay`/`loop`/`br_netfilter` 模块。只对**原生 aarch64** 构建成立：podman → crun 无条件链 criu，而 criu/libkrunfw 的交叉构建会失败，所以独立镜像（`#packages.x86_64-linux.rootfs`，交叉）默认不开，集群镜像在 `nixos-config/hosts/f50/configuration.nix` 里开。
- 部署：`cd ../nixos/nixos-config && nix run .#colmena -- apply --on f50`（或 `nix run .#colmena -- apply --on @server`）。目标机会在 `configuration.nix` 里被强制打开 `nix-daemon`（推送走 ssh-ng），并关掉 `deployment.buildOnTarget`（aarch64 闭包交给 fleet 的 aarch64 构建机，不在手机 SoC 上编）。手工兜底仍是 `mu300-deploy` 装独立 rootfs。
- 改完本仓库后要跑 `cd ../nixos/nixos-config && nix flake lock --update-input f50-mu300`，否则 fleet 构建用的还是上一次的 input 快照（未跟踪文件也包含在路径 input 里，但也同样需要这次 lock 更新）。fleet 侧只属于集群的开关（`knot`、`coredns-authoritative`、`powerdns-recursor`、`nginx`、`sops`、容器）写在 fleet 仓库的 `hosts/f50/configuration.nix`。
- `wlan0` 的 `Unmanaged` 规则**不能**挂在 `cfg.wifi` 下：关掉热点时驱动仍然加载，networkd 一旦接管并发送多播，SC2355 就会 `should not send this data` → `sprd_uninit_fw` → 复位整机（fleet 镜像实测）。
- 设备用于 5G 上网及 USB/Wi‑Fi 共享；热点为 `moli-pocket-wifi`，监管域 CN，运行在 5 GHz（信道 36，非 DFS）。热点密码按用户要求明文配置，Nix store 对本机用户可读，不应复用为其他密码。
- **不要用本机无线验证热点**：用户会自己用客户端连接并确认。本机 `wlan0` 只用于自己的上网，不要拿它做关联测试，也不要留着测试用的 NetworkManager profile。

## 启动控制

回退有三道：`mu300-deploy` 写 `.mu300/try-boot`（上一套系统名）；`mu300-try-boot` 在每次启动早期数一次，超过 `try-attempts`（缺省 3）就把 `boot-os` 改回去并重启；`mu300-boot-watchdog` 在用户空间能撑 600 s 但始终不可达时回退。三者都由 `mu300-reachable`（sshd 在 + `br-lan` 有 192.168.77.1）清除。initramfs 自带的 `boot-tries` 后路在本板是关的：`misc` 槽位被标成功且盘上有 `.mu300/boot-lock`，initramfs 记 `stage=boot-locked (no backstop)`，不会自己回 Android。因此**不要**把回退希望寄托在 LK 或 initramfs 上；switch_root 之前就死掉的镜像谁都救不回来，这种情况只能靠 SD 卡或 `mu300-deploy` 重装。

`misc` 不在禁写清单内，但只有两处写入是允许的：`mu300-lock-slot` 写入的 32 字节 `bootloader_control` 块（写前校验 `BCAB` 魔数，写后回读逐字节比对），以及原厂 `cp_diskserver` 的 NV 持久化。写入前确认目标是 `misc` 偏移 2048 的 32 字节，不要用整分区镜像、`wof` 或 `dd` 越过 32 字节范围。

`/etc/mu300/default-boot` 必须是磁盘上的真实文件，内容 `linux`。initramfs 通过 `/newroot` 读取它，指向 store 的绝对符号链接在 ramdisk 里解析失败，结果是每次启动重写 `misc` 并最终回落到起不来的 Android。

## 设备安全红线

该设备的物联网卡与设备绑定。禁止写入、擦除、格式化、恢复镜像或以其他方式修改以下分区；即使已有备份也不能例外。唯一例外是原厂 `cp_diskserver` 为正常模组运行对 `nr_fixnv1_a/b`、`nr_fixnv2_a/b` 和 `nr_runtimenv1/2` 执行正常 NV 持久化；不允许代理或其他工具手动刷写、擦除、格式化、恢复这些分区，也不豁免对其他分区的写入：

- `prodnv`、`miscdata`、`trustos_a`、`trustos_b`、`sml_a`、`sml_b`、`uboot_a`、`uboot_b`
- `nr_fixnv1_a`、`nr_fixnv1_b`、`nr_fixnv2_a`、`nr_fixnv2_b`、`nr_runtimenv1`、`nr_runtimenv2`
- `persist`、`ztecfg`、`ztepersist`、`nr_modem_a`、`nr_modem_b`、`nr_phy_a`、`nr_phy_b`、`nr_deltanv_a`、`nr_deltanv_b`
- `pm_sys_a`、`pm_sys_b`、`ch_sys_a`、`ch_sys_b`、`teecfg_a`、`teecfg_b`
- `boot_a`、`super`、`metadata`、`calinv`、`isedata`、`ise_a`、`ise_b`

任何设备写入前，先核对目标、实际写入范围及工具行为，确保不会覆盖禁写分区。不能仅凭分区名、备份或工具黑名单认定安全；分区表和整盘操作尤其需要核实实际覆盖范围。`userdata` 的格式化会清除用户数据，须单独确认。设备状态和恢复步骤以实际检查为准，不要把 `docs/RECOVERY.md` 当作当前状态的保证。
