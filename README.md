<p align="center">
  <img src="assets/banner.webp" alt="Root2Privacy" width="100%">
</p>

<p align="center">
  <a href="https://github.com/N3kkoD4rk/root2privacy/releases"><img src="https://img.shields.io/badge/release-v3.0-2ea44f" alt="Release v3.0"></a>
  <img src="https://img.shields.io/badge/Android-12%2B-3DDC84?logo=android&logoColor=white" alt="Android 12+">
  <img src="https://img.shields.io/badge/root-KernelSU%20%7C%20Magisk-blueviolet" alt="KernelSU | Magisk">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-yellow" alt="MIT License"></a>
</p>

<p align="center">
  <b>The bunker for your sensors and permissions.</b><br>
  You choose what gets blocked and which apps it applies to. Everything you pick stays<br>
  blocked until <i>you</i> open an app that needs it — and locks again after you leave.
</p>

<p align="center">
  <b>grant revoked</b> → <b>you open the app</b> → <b>the system asks you</b> → <b>works while you use it</b> → <b>you leave</b> → 🔒 <b>locked again</b>
</p>

---

## 🤔 Why

Android's permission system has a hole: once you grant camera, mic, location or anything else to an app, the grant stays forever, and any app holding it can reach the sensor from the background. Root2Privacy flips the default.

<p align="center">
  <b>No grant. No sensor. No network.</b><br>
  Unless you are actively using the app, right now.
</p>

## 🛡️ The three layers

<p align="center">
  <img src="assets/layers.webp" alt="The three layers: app permissions, sensor privacy, kernel SELinux" width="100%">
</p>

| Layer | What it does |
|---|---|
| **1️⃣ · App permissions** | A daemon watches the foreground app. Grants for everything you protected are revoked from every app that is not in front of you, and the user-set flags are cleared so the normal system permission prompt reappears next time you open the app. |
| **2️⃣ · System sensor privacy** | Android's own sensor-privacy toggles are switched ON for camera and microphone whenever no app is using them. This gate lives in the system, so apps cannot bypass it. |
| **3️⃣ · Kernel (camera)** | A live SELinux deny on the camera HAL (`hal_camera_default` → `video_device`): after the idle delay, the provider restarts under the deny and cannot open a camera device at all. |

A layer opens automatically when an app that declares the sensor comes to the foreground, and closes again when you leave it (after your chosen grace period). The microphone also opens automatically while a phone call is in progress, and the dialer / in-call UI / SystemUI are never revoked.

## 🎮 Interactive install

Flash the zip and the installer talks to you with the **volume keys** — professional, no keyboard needed:

- **Step 1 — What should the bunker block?** Camera, microphone, GPS/location, internet, body sensors, notifications, storage, contacts, calendar, SMS, phone, Bluetooth. VOL+ = yes, VOL- = no, per item.
- **Step 2 — Which apps?** All of them, or pick: the installer **scans your installed apps** and offers only the ones that actually use the protections you picked; you add each one to the bunker with VOL+.
- **Step 3 — Grace period.** Immediately on exit, 1, 5, 10, 30 or 60 minutes — VOL+ cycles the options, VOL- picks. Any custom value can be set later in `root2privacy setup`.
- **Step 4 — System apps.** Guard the safe ones (the default), all of them (advanced), or none.
- **Step 5 — Spyware / ads / tracker cleaner.** Manual (the default), auto at every boot (recommended), or full.

Nobody answers? The quick defaults apply: **camera + microphone, all apps, safe system apps, cleaner in manual mode**.

Change your mind later, any time, from a root shell:

```sh
root2privacy setup    # menus: protections, app scope, grace period, system apps, cleaner
root2privacy status   # config, layer states, daemon, log
root2privacy now      # lock every protected app that is not in use, right now
```

## 🧰 What you can block

| Protection | How it is blocked while you are not using the app |
|---|---|
| 📷 **Camera** | Permission revoked + system sensor-privacy instantly; the **SELinux kernel deny on the camera HAL** lands after 60 s idle (see note below) |
| 🎤 **Microphone** | Permission revoked + system sensor-privacy (opens automatically during phone calls; the dialer is never touched) |
| 📍 **GPS / Location** | Permissions revoked + the **system location toggle** itself |
| 🌐 **Internet** | Per-app firewall: the app's UID gets `iptables` DROP rules (Wi-Fi and mobile data alike) |
| ❤️ **Body sensors** | `BODY_SENSORS` permissions revoked |
| 🔔 **Notifications** | `POST_NOTIFICATIONS` revoked |
| 🗂️ **Storage / Media** | Media and storage read permissions revoked |
| 👤 **Contacts** | Contact permissions revoked |
| 📅 **Calendar** | Calendar permissions revoked |
| 💬 **SMS** | SMS permissions revoked |
| 📞 **Phone** | Phone state, number and call log permissions revoked |
| 🔵 **Bluetooth** | Nearby-devices permissions revoked |

Everything runs on the same lifecycle: a protection opens only while an in-scope app that declares it is in the foreground (or within the grace period after you left it), then closes again and the grant is revoked — with the user-set flags cleared, so the normal system permission prompt reappears next time, exactly like a fresh install.

> **Why the mic has no kernel layer:** the audio HAL path is shared with voice-call audio. An SELinux deny there could leave you with a phone that cannot hear you on calls. Layers 1+2 are enforced by the system itself and are not bypassable by apps, so the mic stays covered without risking your calls.

> **Why the camera's kernel layer is deferred 60 s (`KERNEL_DELAY`):** some camera apps (Samsung's, for one) enumerate the hardware while they start and crash if the camera provider is mid-restart at that moment. So leaving a camera app closes the permission and sensor-privacy layers instantly — every app is locked out immediately, because cameraserver enforces both — while the provider stays alive for crash-free reopening. After 60 s with no camera use, the SELinux deny lands and the provider restarts under it: at rest, the full three layers are engaged. Set `KERNEL_DELAY=0` if you want the kernel deny instantly anyway.

## 🏛️ System apps

The bunker can guard the apps that came with the phone too, in three modes (`SYSTEM_APPS`):

- **`safe` (default)** — only system apps whose runtime permissions can be revoked without breaking any phone function: vendor camera apps (Samsung, Google, Xiaomi, OnePlus, Motorola, Sony, Huawei, LG), voice assistants, browsers, galleries, YouTube and similar consumer apps.
- **`all` (advanced)** — every system app joins the bunker, except a protected core that is never touched: telephony, the dialer and in-call UI, contact/calendar/media providers, Settings, the permission controller, package installers, Bluetooth/NFC stacks, SystemUI and Google Play services.
- **`off`** — system apps are never touched; only the apps you installed are guarded.

## 🧹 Spyware, ads and tracker cleaner

Modern phones ship with preinstalled packages whose only job is advertising, sponsored app installs or telemetry: Meta's background services, Digital Turbine's Ignite preloaders, ironSource Aura, T-Mobile's AppSelector, Xiaomi's ad system, carrier selectors, and more. The cleaner **disables** them — never uninstalls — records every one, and can restore them all at any time:

```sh
root2privacy clean         # standard list, run it now
root2privacy clean full    # standard + full list, run it now
root2privacy bloat-list    # which listed packages are on this phone
root2privacy restore-bloat # re-enable everything the cleaner disabled
```

Four modes (`CLEAN_BLOAT`):

- **`off`** — the cleaner never runs.
- **`manual` (default)** — nothing happens until you run `root2privacy clean` yourself.
- **`auto` (recommended)** — the standard list is applied at every boot: the documented ads/telemetry/preload services stay disabled even if a system update re-enables them.
- **`full`** — auto, plus the aggressive list in `bloat-list-full.txt`: real apps and vendor services (Facebook, Messenger, the Galaxy Store, Bixby, vendor app stores and account nags). Those apps **stop working** — that is the point of this tier — and everything stays restorable with `root2privacy restore-bloat`.

Both lists are plain text, one package per line, and you can override either by placing your own copy in `/data/adb/root2privacy/`.

## 📋 Requirements

- **Android 12 (API 31) or newer** — the sensor-privacy layer does not exist below that.
- **Root with KernelSU or Magisk** — the kernel layer uses `ksud sepolicy patch` or `magiskpolicy --live`, whichever is present.
- The kernel layer relies on the standard AOSP SELinux names (`hal_camera_default`, `video_device`) that the vast majority of vendors ship. The camera-provider service name is **discovered at runtime** instead of being hard-coded to one brand.

## ⬇️ Install

1. Download `Root2Privacy-v3.0.zip` from the [latest release](https://github.com/N3kkoD4rk/root2privacy/releases/latest).
2. Flash it in KernelSU or Magisk.
3. Reboot. The daemon starts on boot and immediately puts the chosen protections into the blocked state.

## ⚙️ Configuration

`/data/adb/root2privacy/config` (written by the installer wizard or `root2privacy setup`):

```ini
TIMEOUT=300            # grace period in seconds: 0 = lock immediately on exit,
                       # or 60 / 300 / 600 / 1800 / 3600, or any custom value
KERNEL_DELAY=60        # seconds of camera idle before the kernel deny lands (0 = instantly)
POLL=15                # daemon check interval, seconds
EXCLUDE=               # extra packages that are never touched
BLOCK_CAMERA=1         # 1 = on, 0 = off, per protection:
BLOCK_MIC=1            #   LOCATION NETWORK SENSORS NOTIFICATIONS STORAGE
BLOCK_LOCATION=0       #   CONTACTS CALENDAR SMS PHONE BLUETOOTH
BLOCK_NETWORK=0
SCOPE=all              # all | list
BUNKER_APPS=           # package list, used when SCOPE=list
SYSTEM_APPS=safe       # safe | all | off - how system apps are guarded
CLEAN_BLOAT=manual     # off | manual | auto | full - the ads/spyware cleaner
```

The dialer, the in-call UI, SystemUI, the permission controller and your root manager are always excluded, no matter what. Config is read when the daemon starts; `root2privacy setup` restarts it for you.

## ✅ Tested on

- **Samsung Galaxy S25 Ultra (SM-S938B)** · Android 15 · KernelSU — full cycle verified live: blocked at idle (camera provider holding **zero** video devices), permission prompt on app entry, layers open while the app is in use, revoked and re-blocked after leaving, camera app crash-free across repeated launches.

Other devices are supported by design (dynamic provider discovery, dual root-solution support), but as with anything that touches SELinux policy, watch the log (`root2privacy status`) after your first install.

## 📜 License

MIT — see [LICENSE](LICENSE).
