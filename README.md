# ControlDeck

One menu-bar panel for Sound (volume, mute, output device), Displays (built-in + external brightness, Dark Mode, Night Shift + warmth, True Tone) and Keyboard Brightness.

Apple Silicon, macOS 14+. Unsandboxed, uses private frameworks — personal use only.

| Control | Mechanism |
|---|---|
| Volume / mute / output | CoreAudio (public) |
| Built-in brightness | DisplayServices.framework (private) |
| External brightness | DDC/CI via IOAVService I²C (private, IOKit) |
| Dark Mode | SkyLight `SLSSetAppearanceThemeLegacy`, AppleScript fallback |
| Night Shift | CoreBrightness `CBBlueLightClient` |
| True Tone | CoreBrightness `CBTrueToneClient` |
| Keyboard backlight | CoreBrightness `KeyboardBrightnessClient` |

## Build
Open `ControlDeck.xcodeproj` (Xcode 16+), ⌘R. Signing is "Sign to Run Locally"; set your team under Signing & Capabilities if you have one (keeps permissions stable across rebuilds).

To install: Product → Archive → Distribute → Copy App, drop into /Applications, tick "Open at Login" in the panel, then hide the native Sound / Display / Keyboard Brightness icons in System Settings → Control Center.

## Known limits
- External DDC pairs monitors by order — exact with one external display.
- DDC doesn't pass through the built-in HDMI port on some Apple Silicon Macs; USB-C/DP works. DDC/CI must be enabled in the Dell's OSD menu.
- HDMI/DP audio outputs usually have no software volume (slider disables, same as macOS).

## Project layout
```
ControlDeck/
├─ App/          ControlDeckApp (scenes, menu bar label), PanelCoordinator (panel switching/centring)
├─ Audio/        Output/input devices & volume, per-app routing (taps), mic feeds, live meters, fader channel list
├─ System/       Displays (DisplayServices + DDC), private API loaders, Bluetooth, battery, CPU/GPU, temperatures
├─ Views/        Main panel, routing window, CPU & GPU / Temps / Battery sections
│  └─ Controls/  VerticalSlider, Fader
├─ MenuBar/      Menu bar icon styles, battery icon styles, composer (icon + thermometer + battery)
├─ Theme/        Standard / Brushed Metal / Wood skins
├─ Playground/   Xcode canvas previews (icons, faders, battery styles, panel)
└─ Resources/    volume.aiff (volume-change sound)
```
The ControlDeck group is folder-synced: anything added to these folders is compiled/bundled automatically.
