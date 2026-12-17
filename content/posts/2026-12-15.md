+++
title = "Scheduled Overnight Airplane Mode (With Wi-Fi Kept On) on Android"
date = 2026-12-15
+++

Putting a phone into Airplane Mode overnight saves cellular standby battery and eliminates late-night carrier noise, while keeping Wi-Fi enabled still allows local messaging and smart-home control. Android doesn't ship a built-in daily schedule for this, so we built a small, self-contained scheduler directly into our personal utility app.

## Designing Around Exact Alarms and Reboots

Scheduling daily radio transitions sounds simple until you account for Android Doze mode, reboots, and timezone changes. The scheduler (`AirplaneScheduler` and `AirplaneScheduleReceiver`) handles those edge cases cleanly:

* Uses `AlarmManager` exact alarms for the configured daily Airplane-On (default 23:00) and Airplane-Off (default 08:30) times
* Stores schedule configuration and last-event history in `createDeviceProtectedStorageContext()` so it remains readable immediately after a reboot before the phone is unlocked
* Marks the broadcast receiver `android:directBootAware="true"` and re-arms alarms on `LOCKED_BOOT_COMPLETED`, `BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`, `TIME_SET`, and `TIMEZONE_CHANGED`

## Preserving Wi-Fi When Entering Airplane Mode

Toggling Airplane Mode normally shuts down cellular, Bluetooth, and Wi-Fi together. When the user enables the Keep Wi-Fi On option, the scheduler checks the current radio snapshot and explicitly keeps or restores Wi-Fi right after switching Airplane Mode on, returning a structured `RadioOpResult` snapshot so the Compose UI reflects the real hardware state rather than an assumption.

## Clean Manual Override

In addition to the daily schedule, the Compose screen exposes live radio status, quick time pickers, and one-tap manual toggles for testing. Keeping the entire feature in three small Kotlin files with zero background polling means it consumes effectively zero battery between the two daily alarm transitions.
