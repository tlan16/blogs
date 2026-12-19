+++
title = "Reaching STRONG Play Integrity with Built-in Zygisk Enabled"
date = 2026-12-19
+++

A common frustration on rooted Android devices is seeing Play Integrity pass `MEETS_STRONG_INTEGRITY` with Zygisk disabled, only to collapse straight to `MEETS_BASIC_INTEGRITY` the moment Zygisk or a module mount is turned on. Rather than randomly toggling hiding modules, you can isolate the exact cause in a couple of reboots using `ksud` diagnostics and strict A/B elimination.

## Baseline Setup

The starting state on a Pixel 8 running SukiSU-Nova v3.0.0 (LKM mode) with `oh_my_keymint` (CustomMyKeymint) for Keymint attestation:

* Built-in Zygisk OFF: Play Integrity returns `MEETS_STRONG_INTEGRITY`.
* Built-in Zygisk ON: Play Integrity drops to `MEETS_BASIC_INTEGRITY`.

That single observation rules out an expired keybox, a mismatched security patch date, and bootloader-lock spoofing. The attestation daemon itself is healthy; something activated specifically by Zygisk is breaking it.

## Step 1: Audit Active Zygisk Modules and Hardening Flags

Before changing anything, inspect which Zygisk modules are actually injected, whether PID 1 (`init`) is being ptraced, and which SukiSU kernel hiding features are active:

```sh
adb shell "su -c '
/data/adb/ksud zygisk modules
/data/adb/ksud zygisk config get
grep TracerPid /proc/1/status
/data/adb/ksud feature list
'"
```

Two things immediately stand out when debugging SukiSU-Nova:

* In BuiltZygisk Dashboard (or via `ksud zygisk config set`), enable `custom_linker` (loads modules via the built-in ELF loader so they stay out of the system linker's `solist`) and `anonymous_memory` (anonymizes module mappings in `/proc/self/maps`).
* In SukiSU Settings, keep `Hide SELinux modification`, `AVC log spoofing`, `Hide suspicious mounts`, and `Umount modules by default` enabled. Note that toggling `Kernel umount` in the manager UI may reset to `[DISABLED]` after reboot unless persisted with `ksud feature set kernel_umount 1 && ksud feature save` (and BuiltZygisk may still manage namespace unmounting in userspace).

In our run, even with `custom_linker=1`, `anonymous_memory=1`, and all three kernel hide flags enabled, Play Integrity remained `BASIC`, and `/proc/1/status` still showed a non-zero `TracerPid` (the BuiltZygisk monitor PID). At that point, there were only three possible culprits:

1. A consumer Zygisk module (for example `unlimitedphotos` or `zygisk_lsposed`).
2. `oh_my_keymint`'s own `zygisk/` shared library (`zygiskd64-oh_my_keymint`).
3. Built-in NyaZygisk itself (PID 1 ptrace detection).

## Step 2: Eliminate Consumer Modules First

Disable consumer Zygisk modules one by one (starting with prop-spoofing modules like `unlimitedphotos`, while keeping `zygisk_lsposed` disabled) and reboot. In this case, disabling `unlimitedphotos` left Play Integrity at `BASIC`, ruling it out.

## Step 3: Separate `oh_my_keymint`'s Native Daemon from Its Zygisk Library

Inspecting `/data/adb/modules/oh_my_keymint/` reveals that it has two distinct halves:

* Native daemons (`keymint-daemon` and `injector-daemon` under `/data/adb/omk/`) started by `service.sh`. These run regardless of whether Zygisk is enabled, and they are what produced `STRONG` integrity when Zygisk was OFF.
* A `zygisk/` directory that only injects when Zygisk is ON.

To test whether the `zygisk/` half was causing the regression without touching the working native daemon, move that directory aside and reboot with Built-in Zygisk still ON:

```sh
adb shell "su -c 'mv /data/adb/modules/oh_my_keymint/zygisk /data/adb/modules/oh_my_keymint/zygisk.off && /data/adb/ksud zygisk on'"
adb reboot
```

With Built-in Zygisk active (`custom_linker=1`, `anonymous_memory=1`) and `oh_my_keymint`'s native daemon handling attestation, Play Integrity immediately returned to `MEETS_STRONG_INTEGRITY`. The culprit was `oh_my_keymint/zygisk`—not NyaZygisk and not PID 1 `TracerPid`.

## Second Trap: Metamodules (`meta-magic_mount-rs`) and Dormant `system/` Modules

After restoring `STRONG` with Built-in Zygisk enabled, installing a KernelSU 3.x metamodule (`meta-magic_mount-rs`) to mount a `/system/priv-app` module caused Play Integrity to drop back to `BASIC`—even after disabling LSPosed and the priv-app module itself. Two SukiSU-specific behaviors caused this:

* Dormant `system/` modules suddenly activate: without a metamodule, modules that only ship a `system/` tree (such as `Busybox for Android NDK` with `/system/xbin/busybox`) sit inert on disk. The moment a metamodule is installed, `/system/xbin/busybox` is mounted into the live filesystem, tripping one of DroidGuard's oldest hardcoded root checks. Removing `busybox-ndk` is safe because SukiSU already provides root-only BusyBox at `/data/adb/ksu/bin/busybox` and stock Android ships `toybox`.
* `mount_hide` does not hide `statfs()` or `st_dev`: `meta-magic_mount-rs` mounts `KSU` `tmpfs` over `/system/priv-app` and `/system/etc/permissions` and bind-mounts `f2fs` files from `/data`. Even when `/proc/<gms_pid>/mountinfo` appears completely clean because `mount_hide` filters its text, `statfs("/system/priv-app")` still returns `tmpfs` instead of `erofs`/`ext4` whenever `kernel_umount` is `[DISABLED]`.

Disabling and uninstalling `meta-magic_mount-rs` (removing all `/system` mounts) restored `MEETS_STRONG_INTEGRITY`. If you do not strictly need `/system` overlays—for example, running privileged helpers via `su 2000` (`shell` UID) instead of `/system/priv-app`—skipping a metamodule altogether eliminates the entire `tmpfs`/`statfs` detection surface. If you do need `/system` mounts, persist `kernel_umount` via `ksud feature set kernel_umount 1 && ksud feature save` or use a mountless VFS metamodule such as `NoMount`.

## Takeaway

When Play Integrity drops from `STRONG` to `BASIC` on SukiSU-Nova:

* Always confirm the Zygisk-OFF baseline first so you do not waste time debugging keyboxes or patch dates.
* Run `ksud zygisk modules` to see every `.so` actually injected—hybrid modules like `oh_my_keymint` that ship both a native daemon and a `zygisk/` folder are easy to overlook because they work fine with Zygisk OFF.
* Test Built-in Zygisk with zero injected modules before blaming the Zygisk implementation itself.
* Audit active mounts with `mount | grep -iE 'ksu|magic|overlay'`—a clean `/proc/<gms_pid>/mountinfo` under `mount_hide` does not rule out `statfs()` detection of Magic Mount `tmpfs` overlays or newly awakened `system/` modules like `busybox-ndk`.
