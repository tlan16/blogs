+++
title = "Controlling Pixel Charge Limits and Live Power Telemetry With a Tiny Native C Helper"
date = 2026-12-12
+++

Keeping a phone battery healthy over years of daily use mostly comes down to avoiding long stretches parked at 100% charge. On rooted Pixel hardware, the kernel already exposes charge threshold controls directly through sysfs, which means you can build a fast, minimal charging controller without relying on heavy background daemons or fragile shell scripts.

## Talking Directly to the Pixel Charger Driver

Google's Pixel charger driver exposes two simple integer nodes under sysfs:

* `/sys/devices/platform/google,charger/charge_start_level`
* `/sys/devices/platform/google,charger/charge_stop_level`

Writing a lower and upper percentage threshold (for example, start at 60% and stop at 80%) tells the kernel charger itself when to pause and resume charging. Because enforcement happens in the kernel driver rather than in an app polling loop, the phone stops charging reliably even while asleep.

## Live Battery and USB-PD Telemetry

To make the control screen genuinely useful while plugging in different chargers and cables, the same screen also reads live power supply uevents directly from Linux power_supply nodes:

* `/sys/class/power_supply/battery/uevent` for charge percentage, voltage, current, temperature, and charging status
* `/sys/class/power_supply/usb/uevent` for negotiated USB voltage and current
* `/sys/class/power_supply/tcpm-source-psy-i2c-max77759tcpc/uevent` for USB-PD Type-C port manager telemetry

Reading these files directly gives instant wattage, current draw, and thermal readings without polling Android's higher-level battery broadcasts.

## Why a Native C Helper Beats Spawning Shell Commands

The first prototype invoked `su -c` shell commands from Kotlin to read and write sysfs files. Spawning a shell and coreutils subprocesses every second for live telemetry adds noticeable CPU overhead and jitter.

Replacing those shell calls with a tiny, dedicated C binary (`charge_helper.c`) compiled into the project solved both problems:

* Direct `open`, `read`, `write`, and `strtol` calls with `O_CLOEXEC` and `EINTR` handling
* Strict integer range validation before touching any sysfs threshold file
* Sub-millisecond reads across all power_supply uevent files in a single pass

Paired with a clean Jetpack Compose UI, the result is a zero-bloat Pixel battery manager that shows real-time USB-PD behavior and enforces hardware charge limits cleanly.
