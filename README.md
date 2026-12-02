# `2-boox-lockscreen-screensaver.lua`

Enables KOReader's **Sleep screen** settings on Android / Onyx Boox and renders KOReader's active screensaver configuration offscreen to `/storage/emulated/0/Pictures/cover.png`.

> **Requirement:** Official APK from [KOReader GitHub Releases](https://github.com/koreader/koreader/releases) (`org.koreader.launcher`).
>
> **Compatibility:** Built for and tested only on **Onyx Boox `C69_M_STAR`**, though it may work on other Android-based e-readers as well.

## Features
- **Unhides Sleep Screen Settings:** Sets `supportsScreensaver = true` so **Gear → Screen → Sleep screen** is available in both the File Manager and Reader menus.
- **Full Screensaver Mode Support:**
  - Book cover (`cover`)
  - Book status (`bookstatus`) — works both inside an open book and from the File Manager using `lastfile`
  - Reading progress (`readingprogress`)
  - Message-only (`message`) and overlays (`screensaver_show_message`, custom text/variables, box/banner, position, opacity)
  - Background fill (`black` / `white` / `none`), stretch limit, auto-rotate for best fit, and book/file-manager exclusions
- **Clean Cover Extraction & Atomic Sync:** Extracts covers with default rendering (ignoring reader **Clear background** / contrast tweaks), writes atomically via a temp file to `/storage/emulated/0/Pictures/cover.png`, and updates automatically on book open/close, `Suspend`, and any `screensaver_*` / `cover_image_*` / `lastfile` change.

## Installation

### Using a File Browser (On-Device)
1. Download `2-boox-lockscreen-screensaver.lua`.
2. Open your device's file browser and navigate to **Internal Storage → `koreader/patches/`** (create the `patches` folder if it doesn't exist).
3. Move `2-boox-lockscreen-screensaver.lua` into `koreader/patches/`.
4. Fully close and restart KOReader.

### Using ADB
```bash
adb shell mkdir -p /sdcard/koreader/patches
adb push 2-boox-lockscreen-screensaver.lua /sdcard/koreader/patches/
```
Then restart KOReader.

## Setup on Boox
1. Set the image `cover.png` (`/storage/emulated/0/Pictures/cover.png`) as lockscreen by visiting the file browser in Onyx Launcher, long-pressing on the image, and selecting **Set as screensaver**.
2. In KOReader, open **Gear → Screen → Sleep screen** and choose your preferred mode.

## Limitations
- **"Leave screen as-is" (`disable`) does not leave the current page visible on sleep:** On Boox, Android's `OnyxDaydreamService` always takes over the screen when the device sleeps. Setting KOReader to **Leave screen as-is** cannot switch Boox to a transparent sleep screen because Boox stores that setting in `com.onyx`'s private system storage (inaccessible without root). If you want a transparent sleep screen that leaves the current page visible, set Boox's **Screensaver style** to **Transparent** (accessible via [../ScreensaverSettings.apk](../ScreensaverSettings.apk)).
