+++
title = "Building a Hardware Power-Button Flashlight Toggle on Android With Linux evdev"
date = 2026-12-13
+++

Turning on a phone's flashlight in the dark shouldn't require waking the screen, unlocking the device, and hunting for a Quick Settings tile. One of the best quality-of-life tweaks on a rooted Android phone is binding a long-press of the physical power button to toggle the rear torch.

## Listening to Physical Keys Below Android's Input Stack

Android's standard app APIs intentionally restrict intercepting the hardware power button while the screen is off. On a rooted device, however, Linux exposes raw hardware key events directly through `/dev/input/event*` using the standard `evdev` interface.

To keep CPU usage near zero while waiting for a button press, the monitor is written as a small native C helper (`power_helper.c`) rather than a polling script:

* Scans `/dev/input/event*` and checks `EVIOCGBIT(EV_KEY)` for `KEY_POWER`
* Prefers the physical `gpio_keys` input device by inspecting `EVIOCGNAME` so virtual input devices don't hijack the listener
* Blocks efficiently inside `poll()` with zero busy-waiting until a real hardware key event arrives
* Measures press duration using `CLOCK_MONOTONIC` against a configurable threshold (clamped between 200 ms and 3000 ms)

When the button is held past the threshold, the helper emits a trigger event to the Android foreground service, which toggles the camera flash via `CameraManager.setTorchMode` and gives brief haptic confirmation.

## Surviving Reboots Before Unlock

A hardware shortcut is only trustworthy if it still works right after the phone restarts. The monitor runs inside a foreground service (`PowerTorchService`) backed by a `PowerTorchBootReceiver` registered as `android:directBootAware="true"`.

Listening for both `LOCKED_BOOT_COMPLETED` and `BOOT_COMPLETED` (plus `MY_PACKAGE_REPLACED` after app updates) ensures the listener restarts automatically even before the first unlock. Storing settings in device-protected storage keeps the configured long-press threshold available immediately at boot.

## Takeaways

Combining a 200-line C `evdev` listener with a lightweight Compose toggle screen gives instant, screen-off flashlight access with negligible battery impact and no reliance on bloated automation frameworks.
