# F50 / MU300 agent 约定

板级 NixOS 仓库，目标设备 ZTE F50 / MU300（Unisoc UMS9620）。开始前读本文件；设备操作前读 `docs/RECOVERY.md`。设备实际状态、原始日志和源码优先于任何文档。保留他人工作区与暂存改动。

## 仓库结构

- `flake.nix` / `flake.lock`：输入版本；输出 `nixosModules.default`、`nixosModules.fleet`、`nixosConfigurations.f50`、`.#rootfs`、四项 checks。
- `hosts/f50/`：板级独立配置（`configuration.nix`、`authorized_keys`）。
- `modules/mu300.nix`：选项 `lantian.mu300.*`、stage-2 init、identity、watchdog、lock-slot、cockpit 面板、rootfs 入口。
- `modules/mu300-units.nix`：项目脚本的 systemd 单元（wifi/hotspot/LAN/LED/traffic/sdcard/toolkit）。
- `modules/mu300-modem.nix`：modem 栈（`mu300-vendor`、`cp_diskserver`、`refnotify`、mobile-data）。
- `modules/mu300-fleet.nix`：fleet 适配层（tmpfs 根 + btrfs `/nix`、hardening 预设）。
- `pkgs/`：`mu300-rootfs.nix` 镜像构建、`mu300-deploy.sh` 安装、`mu300-invariants.sh` 判据、`mu300-init.sh`、`mu300-userland.nix`、`mu300-kernel-modules.nix`、面板。
- `pkgs/mu300-panel/`：Cockpit 面板包；`theme.css` 通用样式，`studio.css`/`studio.js` 把所有标签页合并成单页（概览仪表盘 + 按任务自定的 7 个分类组 + 设置目录和即时搜索；`studio.js` 同时跳过 limited-access 限制，嵌入外壳时跳到独立整页），`paper.css`/`paper-doodles.svg` 提供全页统一的撕边便签纸卡片、胶带、画布涂鸦和错落拼贴布局，`branding.css` 隐藏 Cockpit 侧栏/顶栏并把 iframe 撑满视口，由 `modules/mu300.nix` 安装到 `/etc/cockpit/branding/branding.css`。面板也可直接打开 `/cockpit/@localhost/mu300/index.html`（Cockpit 登录后即独立全屏页）。
- `firmware/`：从原厂镜像读回的 blob 与 `SHA256SUMS`；不要拿别的机器 blob 顶替。
- `tests/`：`self-check`（坏归档拒绝）、`try-boot`（回退分支）、`panel-i18n`（中文本地化）、`fleet-eval`（fleet 组合求值）。
- `docs/RECOVERY.md` 设备事实与操作限制；`docs/HISTORY.md` 历史记录（不是当前状态）；`docs/zte_f50_1v8_testpoint.png` 测试点照片。

## 构建与验证

- 本机不参与构建：一律 `--max-jobs 0`，交给远端 builder。
- 检查（改板级代码后）：
  `nix build --max-jobs 0 .#checks.x86_64-linux.rootfs-invariants .#checks.x86_64-linux.invariants-reject-broken .#checks.x86_64-linux.try-boot .#checks.x86_64-linux.panel-i18n`
- 独立镜像：`nix build --max-jobs 0 .#rootfs`。rootfs 的 store 闭包跳过内核只匹配 `linux-<版本>`/`linux-modules-<版本>`/`linux-headers-<版本>`，**不要用 `*-linux-[0-9]*`**（会吞掉 `util-linux-*-mount`）。
- 构建、部署、真机验证分别报告，不把构建成功当成部署成功。
- Cockpit 外壳样式由 `/etc/cockpit/branding/branding.css` 提供；`cockpit-ws` 在实例启动时缓存静态根，改样式后需重启正在运行的 `cockpit-wsinstance-https@…`（或重新登录）才生效。

## 部署

- fleet 主机：`cd ../nixos/nixos-config && nix run .#colmena -- apply --on f50`（或 `--on @server`）。目标机 `nix-daemon` 由 fleet host 配置打开；`deployment.buildOnTarget = false`，aarch64 闭包在 fleet 构建机上编。部署后核对 `systemctl --failed`、热点、移动数据、Cockpit。
- 独立镜像：`mu300-deploy --name nixosNN <rootfs.tar.gz 或其 store 目录>`。它解到 `<disk>/<name>.new`，校验通过才原子写 `.mu300/boot-os`；失败删半成品且不改启动项；不写分区表、`misc` 或 boot 镜像。
- 改完本仓库后更新 fleet input：`cd ../nixos/nixos-config && nix flake lock --update-input f50-mu300`。
- fleet 组合求值：`FLEET_DIR=$PWD/../nixos/nixos-config nix eval --impure --file tests/fleet-eval.nix`（绝对路径；脚本已直接引入 fleet 的 `hosts/f50/configuration.nix`，不要重复引入本仓库 `nixosModules.default`）。
- `system.stateVersion` 不在板级 host 配置里覆盖：fleet 由 `LT.constants.stateVersion` 设置，独立镜像走 nixpkgs 默认。

## 当前架构要点

- fleet：`/` 为 tmpfs，唯一持久文件系统是 btrfs `/nix`（eMMC 上 GPT 名 `nix`、label `NIXOS_NIX`，12 GiB）。initramfs 的 fleet 分支挂载它并 bind 到 `/mnt/mu300-disk`；系统是 `/nix/var/nix/profiles/system`。
- 独立镜像：ext4 系统目录 + initramfs 选根；`system.build.mu300Rootfs` 生成 `rootfs.tar.gz`。
- `tmpfsRoot` 为 true 时 activation 脚本把 `/opt/mu300`、`/lib/modules`、`/lib/firmware` 布置到 tmpfs/persistent；`/opt/mu300/android` 链到 `/nix/persistent/opt/mu300/android`。
- 选项：`lantian.mu300.{lanInterface,lanAddress,sshPort}` 决定 reachability 判定；`defaultAdmin` 默认 true 仅独立镜像建 `admin`，fleet 适配层设为 false；`rearmSlot` 与 `lockSlot` 互斥；`containers` 仅原生 aarch64（assertion）。
- 热点必须**先开 AP** 再落 regdomain（芯片睡着时 `iw reg set` 被丢弃；OpenWrt 实现同样）。Wi-Fi 只有 802.11ac（5 GHz ch36/80 MHz），无 HE/Wi-Fi 6。
- 移动数据 IPv6：`mobile-data` 从 `sipa_eth0` 的 RA 学运营商下发的 `/64` 并移到 `br-lan`（重拨会换前缀）；`dnsmasq` 用 `enable-ra` + `dhcp-range=::,constructor:br-lan,ra-stateless` 给客户端发 RA/RDNSS 与无状态 DHCPv6，networkd 对 `br-lan` 的 `IPv6SendRA`/`IPv6AcceptRA` 保持关闭（避免双 RA、路由器被自己的 RA 配地址）；fleet 的 `MU300_LAN` 需允许 UDP 547（port-audit 白名单同步）。
- 已知加固欠账：`mu300-vendor`/`mu300-cp_diskserver`/`mu300-refnotify` 因 vendor 脚本需要 bind mount 与 chroot，fleet 适配层暂将 `enableConfinement = false` 并放宽 capability；目标是恢复预设并用 confinement BindPaths 白名单。独立镜像这些单元无沙箱。
- 不要用本机无线验证热点；用户用客户端确认。热点 `moli-pocket-wifi`，监管域 CN，密码按用户要求明文在仓库里，不得复用到别处。

## 启动控制与设备红线

- 回退：`mu300-deploy` 写 `.mu300/try-boot`；`mu300-try-boot` 计数超过 `try-attempts`（缺省 3）改回 `boot-os` 并重启；`mu300-boot-watchdog` 等 600 s 不可达则回退；`mu300-reachable`（sshd active + `lanAddress` 在 `lanInterface` 上）清除标记。initramfs 自身 `boot-tries` 在本板关闭（`misc` 槽已成功且盘上有 `.mu300/boot-lock`）。
- `/etc/mu300/default-boot` 必须是内容为 `linux` 的真实文件，不能是 store 绝对符号链接（initramfs 在 ramdisk 根解析会失败并回写安卓槽位）。
- `misc` 只允许两种写入：`mu300-lock-slot` 的偏移 2048 起 32 字节块（写前校验 `PARTNAME=misc` 与 `BCAB`，写后回读；失败恢复原块），以及原厂 `cp_diskserver` 的 NV 持久化。不要整分区写或 `dd` 超出 32 字节。
- 禁写分区（永不写入/擦除/格式化/恢复）：`prodnv`、`miscdata`、`trustos_a/b`、`sml_a/b`、`uboot_a/b`、`nr_fixnv1_a/b`、`nr_fixnv2_a/b`、`nr_runtimenv1/2`、`persist`、`ztecfg`、`ztepersist`、`nr_modem_a/b`、`nr_phy_a/b`、`nr_deltanv_a/b`、`pm_sys_a/b`、`ch_sys_a/b`、`teecfg_a/b`、`boot_a`、`super`、`metadata`、`calinv`、`isedata`、`ise_a/b`。`userdata` 格式化需单独确认。
- 任何设备写入前核实目标、实际范围、工具行为；不能仅凭分区名或备份判断安全。
- BROM 仅走已验证的 `~/.cache/ai-agent/spd/brom-guard/spd_dump-guard`（只认 `1782:4d00` + `bcdDevice 0xffff`），等待程序先就绪再请用户短接；不要在循环里的 `bcdDevice 24.30` 串口 gadget 上误操作。`spd_dump-brom` 已确认过滤器有漏洞，不要用。不要发原始 USB bulk 帧或 `libusb_reset_device`。
- 设备 URL：SSH `ssh -p 2222 root@192.168.77.1`（仅密钥）；Cockpit `https://192.168.77.1:9090`；USB 侧本机地址 `192.168.77.4`；ZeroTier `198.18.0.133`。
- 5G 数据口 `sipa_eth0` 上电瞬间如果供电不足会整机掉电，需要足功率充电器/供电 HUB。
