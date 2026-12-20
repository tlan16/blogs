+++
title = "Building a Dual-Source Android SMS Inbox with User-Controlled Code Copy"
date = 2026-12-20
+++

If you receive SMS across both a phone SIM and a self-hosted private SMS server, juggling two apps adds friction. This write-up covers turning a personal Jetpack Compose app into Android's default SMS handler (`RoleManager.ROLE_SMS`) while merging local SIM SMS and an optional private SMS server into one unified inbox. Message content stays in the inbox; verification codes are never copied or surfaced in notifications automatically.

## 1. Measure Before Scoping MMS and RCS

Becoming the default SMS app replaces Google Messages, which means RCS unregisters (1-on-1 senders fall back to plain SMS) and your app owns MMS delivery. Note that microG Cloud Messaging (FCM push transport for regular apps) is completely separate from carrier/Jibe RCS and is unaffected by changing the default SMS app.

Before investing in a full MMS PDU/APN stack, measure actual usage directly from the Telephony provider:

```sh
adb shell "su -c '
content query --uri content://sms --projection date | wc -l
content query --uri content://mms --projection date | wc -l
'"
```

In our case the ratio was 953 SMS to 5 MMS (0.5%). That made an SMS-first handler with a notification-only MMS stub the right trade-off: zero PDU/APN complexity, while still alerting you if a rare MMS arrives.

## 2. Qualifying for `RoleManager.ROLE_SMS`

Android silently omits an app from the Default SMS App picker unless all four required components are declared in `AndroidManifest.xml`:

* An exported `<activity>` with `<intent-filter>` handling `ACTION_SEND`, `ACTION_SENDTO`, and `ACTION_VIEW` for `sms`, `smsto`, `mms`, and `mmsto` schemes.
* `SmsDeliverReceiver` gated by `android:permission="android.permission.BROADCAST_SMS"` listening for `android.provider.Telephony.SMS_DELIVER`. As the default SMS app, this receiver is responsible for reassembling multipart PDUs (`Telephony.Sms.Intents.getMessagesFromIntent`), inserting the message into `content://sms/inbox`, and posting the notification.
* `WapPushDeliverReceiver` gated by `android:permission="android.permission.BROADCAST_WAP_PUSH"` listening for `android.provider.Telephony.WAP_PUSH_DELIVER` (`application/vnd.wap.mms-message`). Even as a lightweight stub, posting a notification ("MMS received — switch temporarily to Google Messages if needed") avoids silent misses.
* `SmsRespondViaMessageService` gated by `android:permission="android.permission.SEND_RESPOND_VIA_MESSAGE"` handling `ACTION_RESPOND_VIA_MESSAGE` for incoming-call quick replies.

Requesting the role from an in-app settings page uses `RoleManager.createRequestRoleIntent(RoleManager.ROLE_SMS)` via `ActivityResultContracts.StartActivityForResult`.

## 3. Dual-Source Unified Inbox Without Auth Lock-In

A common mistake when adding local SMS to an existing backend-backed inbox is keeping the authentication gate at the root of the screen. Instead, decouple the two sources:

* Wrap both `Telephony.Sms` rows and private-server rows into a shared `UnifiedSmsItem` model carrying a `source` (`PHONE` or `SERVER`), `isOutgoing` flag, and contact-resolved display title (`ContactsContract.PhoneLookup` when `READ_CONTACTS` is granted).
* Local Phone SMS loads immediately with zero server authentication configured and stays live via a `ContentObserver` registered on `Telephony.Sms.CONTENT_URI`.
* Expose `All | Phone | Server` filter chips at the top of the inbox alongside a gear icon opening an in-feature SMS Sources & Handler page (Default SMS App status/button, independent Phone Local and Private Server switches, and optional Sign in / Sign out).
* When viewing `All`, sort descending by timestamp and deduplicate cross-source copies matching normalized phone digits, trimmed body, and timestamp within 5 seconds.

## 4. User-Controlled Verification Code Copy

Treat verification codes as sensitive message content, regardless of source:

* Keep notifications generic; never include message bodies or verification codes in notification text, logs, or background clipboard writes.
* If the UI offers a convenience action, show it only within the selected message and copy only after an explicit user tap. Mark copied content with `ClipDescription.EXTRA_IS_SENSITIVE = true` so Android 13+ hides it in the clipboard preview overlay.
* Refresh the inbox through the same source-specific mechanisms as other messages. Background refresh must not inspect messages for codes or trigger clipboard changes.
* Route incoming-message notifications through the shared `NotificationPolicy` so overnight messages (`23:00` to `08:30`) deliver silently on an `IMPORTANCE_LOW` channel while daytime messages alert normally.

## 5. Sending Dropdown with Source-Aware Validation

In the compose dialog, add a Material 3 `ExposedDropdownMenuBox` (`ExposedDropdownMenuAnchorType.PrimaryNotEditable`) defaulting to `Phone Local (SIM)`, with `Private Server` enabled whenever signed in:

* `Phone Local (SIM)` sends via `SmsManager.divideMessage` + `sendMultipartTextMessage` (supporting long messages and emoji) and inserts the sent record into `content://sms/sent` when holding `ROLE_SMS`.
* `Private Server` retains strict single-segment GSM-7 (160 septets) / UCS-2 (70 characters) validation and delegates to the existing server API.
