+++
title = "Building an Hourly Play Integrity Monitor Without Google Play Console"
date = 2026-12-20
+++

If you run a rooted Android device, Play Integrity can silently degrade when a keybox is revoked, a Zygisk module leaks, or an OTA changes behavior. Checking manually in third-party apps like SPIC only catches breakage after a banking or wallet app fails. This write-up covers embedding an automated hourly Play Integrity monitor directly into a personal sideloaded Android app using only a free Google Cloud project, zero backend servers, and Android's native `JobScheduler`.

## 1. Free GCP Project Instead of Google Play Console

Google's Play Integrity Classic API works for apps distributed exclusively outside Google Play without a paid Play Console developer account:

* Create a dedicated free Google Cloud project (no billing account required; Play Integrity includes 10,000 requests/day free, and hourly checks use 24/day).
* Enable `playintegrity.googleapis.com` and record the numeric `Project number` (not the string Project ID).
* Create a Service Account with zero IAM roles and download its JSON key. Google's `:decodeIntegrityToken` endpoint only checks that the Service Account belongs to the same GCP project as `cloudProjectNumber` and that the API is enabled—granting zero IAM roles is clean least privilege.

Why a Service Account instead of user OAuth login? Unverified personal Google OAuth apps in Testing mode expire refresh tokens every 7 days, which silently breaks background monitoring every week. A Service Account RSA key never expires and mints fresh 1-hour OAuth2 access tokens on demand.

For a private personal app on your own device, store the Service Account JSON encrypted at rest in `AndroidKeyStore` AES-256-GCM using hardware TEE (`setIsStrongBoxBacked(false)` to avoid StrongBox KeyMint proxy failures on rooted setups running attestation hooks). Note that public Play Store apps should never embed Service Account credentials on-device and should decode tokens on a backend server instead.

## 2. Zero-SDK Token Request and Decoding

The only external dependency required is Google's Play Integrity client (`com.google.android.play:integrity:1.6.0`). Everything on the OAuth2 and REST side uses standard JDK APIs:

1. Generate a 30-byte random nonce encoded with URL-safe Base64. Using 30 bytes (a multiple of 3) produces exactly 40 Base64 characters with no trailing `=` padding—avoiding a subtle mismatch where `NO_PADDING` on a 32-byte nonce disagrees with Google's padded `=` echo in `requestDetails.nonce`. Still normalize with `.trimEnd('=')` when verifying the echoed nonce.
2. Call `IntegrityManagerFactory.create(context).requestIntegrityToken(...)` with both `setNonce(nonce)` and `setCloudProjectNumber(projectNumber)`.
3. Mint an RS256 JWT (`iss = client_email`, `scope = https://www.googleapis.com/auth/playintegrity`, `aud = https://oauth2.googleapis.com/token`, `exp = iat + 3600`) using `KeyFactory("RSA")` and `Signature("SHA256withRSA")`, then exchange it via `urn:ietf:params:oauth:grant-type:jwt-bearer` for an `access_token`.
4. `POST https://playintegrity.googleapis.com/v1/{packageName}:decodeIntegrityToken` with `{"integrity_token": token}` and parse `tokenPayloadExternal.deviceIntegrity.deviceRecognitionVerdict`.

## 3. Why Sideloaded Apps See `MEETS_DEVICE_INTEGRITY` Instead of `MEETS_STRONG_INTEGRITY`

When comparing a sideloaded monitor against a Play Store checker like SPIC on the exact same phone, SPIC returns `["MEETS_BASIC_INTEGRITY", "MEETS_DEVICE_INTEGRITY", "MEETS_STRONG_INTEGRITY"]`, while the sideloaded app returns `["MEETS_DEVICE_INTEGRITY"]`.

This is intentional Play Integrity behavior, not a device problem:

* Unlinked GCP projects only receive the default label (`MEETS_DEVICE_INTEGRITY`, or an empty array when failing). `MEETS_STRONG_INTEGRITY` and `MEETS_BASIC_INTEGRITY` are opt-in response labels configured inside Google Play Console.
* On Android 13 and newer, Google also restricts optional labels like `MEETS_STRONG_INTEGRITY` to Play-installed, licensed apps (`PLAY_RECOGNIZED` + `LICENSED`), whereas sideloaded builds report `UNRECOGNIZED_VERSION` + `UNEVALUATED`.

In practice, `MEETS_DEVICE_INTEGRITY` on Android 13+ already enforces hardware-backed verified boot and locked-bootloader attestation. The moment a keybox is revoked, Zygisk leaks, or a module mount trips DroidGuard, `deviceRecognitionVerdict` drops straight from `["MEETS_DEVICE_INTEGRITY"]` to empty `[]`. The only additional signal `MEETS_STRONG_INTEGRITY` adds on Android 13+ is verifying that OS and vendor security patches are less than one year old. Setting the monitor's alert target to `DEVICE` (while keeping `STRONG`, `DEVICE`, and `BASIC` selectable) catches real regressions immediately without needing a Play Console account.

## 4. Hourly `JobService` and Global Silent Notification Hours

Rather than adding `WorkManager` (and pulling in Room and SQLite), schedule a single periodic native `JobService`:

* `setPeriodic(60 * 60 * 1000L)`, `setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)`, and `setPersisted(true)` (with `ACCESS_NETWORK_STATE` and `RECEIVE_BOOT_COMPLETED` in `AndroidManifest.xml`).
* Persist the last 50 check records (timestamp, verdict, pass/fail, error, and formatted raw JSON) in a lightweight JSON file under `context.filesDir` so the UI offers both a manual Check Now button and SPIC-style raw JSON inspection.

To prevent overnight wake-ups without losing alerts, route all app notifications through a shared `NotificationPolicy` with a configurable 24-hour silent window (defaulting to `23:00` to `08:30`, handling overnight wrap-around when `start > end`):

* Outside silent hours: post to an `IMPORTANCE_HIGH` channel (`_loud`).
* During silent hours: post to an `IMPORTANCE_LOW` channel (`_silent`) with sound and vibration disabled so alerts still appear quietly in the notification shade by morning.
