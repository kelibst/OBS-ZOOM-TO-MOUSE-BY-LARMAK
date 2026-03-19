# OBS Zoom to Mouse — Community Working Build

> A working community-maintained version of the OBS Zoom to Mouse Lua script, originally created by [Larmak (BlankSourceCode)](https://github.com/BlankSourceCode/obs-zoom-to-mouse). This version was shared by community member **Lamak77** in [issue #89](https://github.com/BlankSourceCode/obs-zoom-to-mouse/issues/89) of the original repo and is confirmed working.

---

## What It Does

This script lets you zoom into your screen capture inside OBS Studio — centered exactly where your mouse cursor is. It's perfect for tutorials, live coding sessions, presentations, or any time you want to draw attention to a specific part of your screen without cutting away.

You get smooth, real-time mouse tracking with hotkey-controlled zoom — all without leaving OBS.

---

## Why This Repo Exists

The original plugin at [BlankSourceCode/obs-zoom-to-mouse](https://github.com/BlankSourceCode/obs-zoom-to-mouse) stopped receiving updates. Many users found it broken with newer versions of OBS Studio. Community member **Lamak77** stepped up and shared a fully working version in the GitHub issues section.

This repo exists to make that working script easy to find, download, and use — so you don't have to dig through issue threads.

---

## Features

- **Zoom toggle** — zoom in and out at your current mouse position with a single hotkey
- **Incremental zoom** — fine-tune zoom level in 0.5x steps (up to 5x)
- **Mouse follow** — the view smoothly tracks your cursor while zoomed
- **Configurable follow speed** — from snappy to buttery smooth
- **Auto-follow on zoom** — optionally start following the mouse as soon as you zoom in
- **Follow outside bounds** — option to keep tracking even when the mouse leaves the source area
- **5 customizable hotkeys** — all assignable in OBS hotkey settings
- **Debug logging** — toggle on/off via script settings

---

## Requirements

- [OBS Studio](https://obsproject.com/) (tested with recent versions)
- **Windows** — mouse position detection uses the Windows `GetCursorPos` API via FFI
  - macOS and Linux will fall back to center-of-source positioning (zoom still works, just no mouse tracking)
- A **Screen Capture**, **Monitor Capture**, or **Display Capture** source in your scene

---

## Installation

1. **Download** the file: [`Zoom.to.Mouse.3.5.lua`](https://github.com/kelibst/obs-zoom-to-mouse/releases/latest)

2. **Open OBS Studio**

3. Go to **Tools → Scripts**

4. Click the **+** button and browse to the downloaded `.lua` file

5. Click **Open** — the script will appear in the list

6. The **Scripts** panel will now show the configuration options on the right

---

## Configuration

Once the script is loaded, you'll see these settings in the Scripts panel:

| Setting | Description | Default |
|---|---|---|
| **Source** | The screen/monitor capture source to zoom into | *(none selected)* |
| **Zoom Level** | How far to zoom in (1.1x – 5.0x) | 2.0x |
| **Follow Speed** | How fast the view tracks your mouse (0.01 – 1.0) | 0.25 |
| **Auto Follow** | Automatically start following mouse when zoomed | On |
| **Follow Outside Bounds** | Keep tracking mouse outside the source area | On |
| **Debug Logging** | Print debug info to OBS script log | On |

---

## Hotkeys

After adding the script, assign hotkeys in **Settings → Hotkeys**:

| Hotkey Name | What It Does |
|---|---|
| **Zoom Toggle In** | Zoom in to mouse position (or zoom out if already zoomed) |
| **Zoom Toggle In More** | Increase zoom level by 0.5x |
| **Zoom Toggle Out More** | Decrease zoom level by 0.5x |
| **Zoom Toggle Out** | Zoom all the way back out to original size |
| **Follow Toggle** | Toggle mouse-following on/off while zoomed |

---

## Known Limitations

- Mouse tracking works properly **on Windows only**. Other platforms will zoom to the center of the source.
- The script targets **screen/monitor capture** sources. It may not work correctly with window capture or game capture sources.
- Very high zoom levels (4x–5x) may feel laggy depending on your system performance.

---

## Credits

- **Original script:** [James Lissiak (BlankSourceCode)](https://github.com/BlankSourceCode/obs-zoom-to-mouse)
- **Working v3.5 shared by:** Lamak77 — [GitHub issue #89](https://github.com/BlankSourceCode/obs-zoom-to-mouse/issues/89)
- **This repo maintained by:** [kelibst](https://github.com/kelibst)

---

## Contributing

Found a bug or have an improvement? Open an issue or submit a pull request. The goal is to keep this working for the OBS community while the original project remains inactive.

---

## License

This script is based on the original work by James Lissiak (BlankSourceCode). Please refer to the [original repository](https://github.com/BlankSourceCode/obs-zoom-to-mouse) for licensing information.
