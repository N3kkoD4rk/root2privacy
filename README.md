<p align="center">
  <img src="assets/banner.webp" alt="Root2Privacy" width="100%">
</p>

<p align="center">
  <a href="https://github.com/N3kkoD4rk/root2privacy/releases/tag/v1.0"><img src="https://img.shields.io/badge/release-v1.0-2ea44f" alt="Release v1.0"></a>
  <img src="https://img.shields.io/badge/Android-12%2B-3DDC84?logo=android&logoColor=white" alt="Android 12+">
  <img src="https://img.shields.io/badge/root-KernelSU%20%7C%20Magisk-blueviolet" alt="KernelSU | Magisk">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-yellow" alt="MIT License"></a>
</p>

<p align="center">
  <b>Your camera and microphone stay blocked — at three layers — until <i>you</i> open an app that needs them.<br>
  Five minutes after you leave the app, everything closes again.</b>
</p>

---

## Why

Android's permission system has a hole: once you grant camera or mic to an app, the grant stays forever, and any app holding it can reach the sensor from the background. Root2Privacy flips the default.

**No grant. No sensor. Unless you are actively using the app, right now.**

## The three layers

| Layer | What it does |
|---|---|
| **1 · App permissions** | A daemon watches the foreground app. `CAMERA` / `RECORD_AUDIO` grants are revoked from every app that is not in front of you (after a grace period, default 5 min), and the user-set flags are cleared so the normal system permission prompt reappears next time you open the app. |
| **2 · System sensor privacy** | Android's own sensor-privacy toggles (`cmd sensor_privacy`) are switched ON for camera and microphone whenever no app is using them. This gate lives in the system, so apps cannot bypass it. |
| **3 · Kernel (camera)** | A live SELinux deny is applied to the camera HAL (`hal_camera_default` → `video_device`), and the camera provider service is restarted so it re-opens the hardware under the deny — it literally cannot open a camera device. Only lifted while you use a camera app. |

A layer opens automatically when an app that declares the sensor comes to the foreground, and closes again `TIMEOUT` seconds after you leave it. The microphone also opens automatically while a phone call is in progress, and the dialer / in-call UI / SystemUI are never revoked.

> **Why the mic has no kernel layer:** the audio HAL path is shared with voice-call audio. An SELinux deny there could leave you with a phone that cannot hear you on calls. Layers 1+2 are enforced by the system itself and are not bypassable by apps, so the mic stays covered without risking your calls.

## Requirements

- **Android 12 (API 31) or newer** — the sensor-privacy layer does not exist below that.
- **Root with KernelSU or Magisk** — the kernel layer uses `ksud sepolicy patch` or `magiskpolicy --live`, whichever is present.
- The kernel layer relies on the standard AOSP SELinux names (`hal_camera_default`, `video_device`) that the vast majority of vendors ship. The camera-provider service name is **discovered at runtime** instead of being hard-coded to one brand.

## Install

1. Download `Root2Privacy-v1.0.zip` from the [latest release](https://github.com/N3kkoD4rk/root2privacy/releases/latest).
2. Flash it in KernelSU or Magisk.
3. Reboot. The daemon starts on boot and immediately puts both sensors into the blocked state.

## Configuration

`/data/adb/root2privacy/config`:

```ini
TIMEOUT=300   # seconds after leaving an app before its grant is revoked and the layers close
POLL=15       # daemon check interval, seconds
EXCLUDE=      # space-separated package names that are never revoked (on top of dialer/incallui/systemui)
```

Config is read when the daemon starts, so restart (or reboot) after changing it.

## CLI

```sh
root2privacy status   # config, layer states, daemon, current grant holders, log tail
root2privacy now      # revoke camera/mic from every non-foreground app on the next cycle
```

State and log live in `/data/adb/root2privacy/`.

## Tested on

- ✅ **Samsung Galaxy S25 Ultra (SM-S938B)** · Android 15 · KernelSU — full cycle verified live: blocked at idle (camera provider holding **zero** video devices), permission prompt on app entry, layers open while the app is in use, revoked and re-blocked after leaving.

Other devices are supported by design (dynamic provider discovery, dual root-solution support), but as with anything that touches SELinux policy, watch the log (`root2privacy status`) after your first install.

## License

MIT — see [LICENSE](LICENSE).
