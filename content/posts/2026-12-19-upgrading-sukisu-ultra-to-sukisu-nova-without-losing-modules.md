glean_provenance: {"generation_id":"408cf0ba0be44d30ac49650e35e79883.1","generated_at":"2026-12-19T03:48:41Z","model":"Glean Assistant 577.59"}
+++
title = "Upgrading SukiSU-Ultra to SukiSU-Nova Without Losing Modules"
date = 2026-12-19
+++

SukiSU-Ultra rebranded to [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) starting at v3.0.0, changing the manager package from `com.sukisu.ultra` to `com.sukisu.nova` and bundling built-in Zygisk (`NyaZygisk`). On a GKI 2.0 device running LKM mode (such as a Pixel 8 on `android14-6.1`), you can migrate cleanly while keeping every module in `/data/adb/modules/` and every root grant in `/data/adb/ksu/` intact.

## Why Modules Survive the Upgrade

In LKM mode, SukiSU lives in the `init_boot` ramdisk (or `boot` on older devices launched before Android 13). Your modules, allowlists, and scripts live on `/data/adb/`. Flashing a newly patched `init_boot` replaces only the root kernel module and ramdisk bootstrap without touching `/data/adb/`.

## Step 1: Recover Your Stock `init_boot.img` After an OTA

Never patch an already-patched `init_boot` image. If you installed a recent OTA and no longer have the stock factory image on your workstation, check `/data/adb/ksu/` first. KernelSU and SukiSU automatically store an unpatched backup named after its SHA-1 digest:

```sh
adb shell "su -c 'ls -la /data/adb/ksu/'"
# Look for an 8 MiB (8388608 bytes) file named:
# ksu_backup_<40-char-sha1>
```

Copy it off the device and verify both the `ANDROID!` boot-image magic header and the SHA-1 checksum embedded in the filename:

```sh
adb shell "su -c 'cp /data/adb/ksu/ksu_backup_<sha1> /sdcard/Download/stock_init_boot.img'"
adb pull /sdcard/Download/stock_init_boot.img .
head -c 8 stock_init_boot.img | xxd   # Must start with 414e 4452 4f49 4421 (ANDROID!)
shasum -a 1 stock_init_boot.img       # Must match <sha1> in the filename
```

Keep this verified stock image on your workstation. If anything bootloops, `fastboot flash init_boot stock_init_boot.img && fastboot reboot` restores the phone with zero data loss.

## Step 2: Remove Conflicting Standalone Zygisk Modules First

Only one Zygisk implementation can run at a time. If you previously installed a standalone Zygisk module such as NeoZygisk or ZygiskNext (`/data/adb/modules/zygisksu`), uninstall it inside the old SukiSU-Ultra manager and reboot once before migrating so it does not collide with SukiSU-Nova's built-in Zygisk. Leave your actual Zygisk consumers (such as LSPosed) installed.

## Step 3: Install SukiSU-Nova and Patch `stock_init_boot.img`

Download the `arm64-v8a` release manager APK (`SukiSU_Nova_v3.0.0_*-arm64-v8a-release.apk`) from the [official SukiSU-Nova releases](https://github.com/SukiSU-Nova/SukiSU-Nova/releases). The APK bundles `ksud` and the prebuilt LKM `.ko` modules internally.

```sh
adb install SukiSU_Nova_v3.0.0_35000-arm64-v8a-release.apk
```

Because the package name changed to `com.sukisu.nova`, it installs cleanly alongside `com.sukisu.ultra`.

1. Open SukiSU-Nova, tap Install, and choose Select a file and patch.
2. Pick `/sdcard/Download/stock_init_boot.img`.
3. Select the KMI matching `uname -r` (for example `android14-6.1` for kernel `6.1.x-android14-*`) and enable Backup as stock image.
4. Pull the patched image and flash `init_boot` via fastboot:

```sh
adb pull /sdcard/Download/kernelsu_patched_*.img .
adb reboot bootloader
fastboot flash init_boot kernelsu_patched_*.img
fastboot reboot
```

## Step 4: Enable Built-in Zygisk and Clean Up

After reboot, open SukiSU-Nova and confirm the home screen shows Working (LKM) along with all existing modules in the Module tab.

Enable built-in Zygisk from Settings or via `ksud`:

```sh
adb shell "su -c '/data/adb/ksud zygisk on'"
```

Remove the old manager package and any leftover standalone Zygisk directory:

```sh
adb uninstall com.sukisu.ultra
adb shell "su -c 'rm -rf /data/adb/neozygisk'"
```

## Note on Mounting `/system` Modules

KernelSU 3.x and SukiSU-Nova delegate `/system` overlay mounting to a separate metamodule. Script-only modules work immediately, but any module shipping a `system/` directory (such as a `/system/priv-app` companion) will not mount until a single global metamodule such as `meta-magic_mount` or `meta-overlayfs` is installed. Check `/data/adb/metamodule` if a module's `system/` files do not appear after boot.

*Co-authored with AI from Glean · gen:408cf0ba0be44d30ac49650e35e79883.1 · 2026-12-19T03:48:41Z*