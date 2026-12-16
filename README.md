# mu300-nixos

NixOS 板级支持：ZTE F50 / MU300 5G 便携路由器（Unisoc UMS9620）。设备从
`dikeckaan/mu300-linux` 的 boot 链启动（LK → Android boot 镜像 → 项目
initramfs → NixOS 系统目录），Android 保留在 eMMC 上，Linux 是默认启动项。

## 形态

- **fleet 主机**（当前正式形态）：`nixos-config` 的 `f50`。`/` 是 tmpfs，唯一
  持久文件系统是 eMMC 上的 btrfs `/nix`（GPT 分区 `nix`，label `NIXOS_NIX`）；
  initramfs 在 `switch_root` 前挂好它并 bind 到 `/mnt/mu300-disk`。部署走
  colmena（`nix run .#colmena -- apply --on f50`）。
- **独立镜像**：ext4 系统目录 + `mu300-deploy`，rootfs 由 `.#rootfs` 构建。
  作为应急/开发用途保留。

## 目录

```
flake.nix / flake.lock   输入版本、模块/配置/checks 输出
hosts/f50/               独立形态的板级配置
modules/
  mu300.nix              选项、boot 契约、identity、watchdog、面板、rootfs 入口
  mu300-units.nix        wifi/hotspot/LAN/LED/traffic/sdcard/toolkit 单元
  mu300-modem.nix        vendor 栈、mobile-data
  mu300-fleet.nix        fleet 适配层（tmpfs 根 + btrfs /nix、hardening）
pkgs/                    rootfs 构建、部署、不变量检查、init、userland、面板
firmware/                原厂 blob + SHA256SUMS
tests/                   self-check、try-boot、panel-i18n、fleet-eval
docs/
  RECOVERY.md            当前布局、设备规则、恢复与排障
  HISTORY.md             历史证据归档（不代表当前状态）
  zte_f50_1v8_testpoint.png  BROM 测试点
```

## 构建与检查

本机不参与构建，统一 `--max-jobs 0` 走远端 builder：

```
nix build --max-jobs 0 .#rootfs
nix build --max-jobs 0 .#checks.x86_64-linux.rootfs-invariants \
  .#checks.x86_64-linux.invariants-reject-broken \
  .#checks.x86_64-linux.try-boot \
  .#checks.x86_64-linux.panel-i18n
```

fleet 组合求值：

```
FLEET_DIR=$PWD/../nixos/nixos-config nix eval --impure --file tests/fleet-eval.nix
```

改完本仓库后更新 fleet input：`cd ../nixos/nixos-config && nix flake lock --update-input f50-mu300`。

## 部署

- fleet：`cd ../nixos/nixos-config && nix run .#colmena -- apply --on f50`
- 独立镜像：`mu300-deploy --name nixosNN <rootfs.tar.gz>`

设备写入边界、启动回退和设备红线见 `AGENTS.md` 与 `docs/RECOVERY.md`。
