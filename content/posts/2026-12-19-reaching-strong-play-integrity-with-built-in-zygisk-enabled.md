glean_provenance: {"generation_id":"eb02f21b7be74403bc4e906a52c1ad51.1","generated_at":"2026-12-19T03:48:41Z","model":"Glean Assistant 577.59"}
+++
title = "Reaching STRONG Play Integrity with Built-in Zygisk Enabled"
date = 2026-12-19
+++

A common frustration on rooted Android devices is seeing Play Integrity pass `MEETS_STRONG_INTEGRITY` with Zygisk disabled, only to collapse straight to `MEETS_BASIC_INTEGRITY` the moment Zygisk is turned on. Rather than randomly toggling hiding modules, you can isolate the exact cause in two reboots using `ksud` diagnostics and strict A/B elimination.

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
* In SukiSU Settings, keep `Hide SELinux modification`, `AVC log spoofing`, `Hide suspicious mounts`, and `Umount modules by default` enabled. Note that `kernel_umount` may reset to disabled when BuiltZygisk handles namespace unmounting in userspace.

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

## Result

With zero Zygisk modules loaded except Built-in Zygisk itself active (`custom_linker=1`, `anonymous_memory=1`) and `oh_my_keymint`'s native daemon handling attestation, Play Integrity immediately returned to `MEETS_STRONG_INTEGRITY`.

The culprit was `oh_my_keymint/zygisk`—not NyaZygisk and not PID 1 `TracerPid`. Leaving `oh_my_keymint/zygisk` disabled as `zygisk.off` preserves `STRONG` integrity while letting you keep Built-in Zygisk enabled for LSPosed and other modules (scoped strictly away from Google Play Services).

## Takeaway

When enabling Zygisk drops Play Integrity from `STRONG` to `BASIC`:

* Always confirm the Zygisk-OFF baseline first so you do not waste time debugging keyboxes or patch dates.
* Run `ksud zygisk modules` to see every `.so` actually injected—hybrid modules that ship both a native daemon and a `zygisk/` folder are easy to overlook because they work fine with Zygisk OFF.
* Test Built-in Zygisk with zero injected modules before blaming the Zygisk implementation itself.

*Co-authored with AI from Glean · gen:eb02f21b7be74403bc4e906a52c1ad51.1 · 2026-12-19T03:48:41Z*