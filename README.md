# ControlDeck

A macOS menu bar panel that puts sound, displays, keyboard brightness and system stats on one set of faders, along with a few handy extras: timers, a recorder, live scores, a drum kit and a piano.

Apple Silicon, macOS 14.2+. Unsandboxed and built on private frameworks, so it's for personal use only.

<p align="center">
  <img src="docs/screenshots/menu-bar.png" width="263" alt="ControlDeck in the menu bar, with two running timers, live level controls and the battery">
</p>

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/panel-standard.png" width="260" alt="ControlDeck panel, Standard theme"></td>
    <td align="center"><img src="docs/screenshots/panel-brushed-metal.png" width="260" alt="ControlDeck panel, Brushed Metal theme"></td>
    <td align="center"><img src="docs/screenshots/panel-wood.png" width="260" alt="ControlDeck panel, Wood theme"></td>
  </tr>
  <tr>
    <td align="center">Standard</td>
    <td align="center">Brushed Metal</td>
    <td align="center">Wood</td>
  </tr>
</table>

## Features

### Sound, displays and keyboard
- **Faders** for volume, mic level, each display's brightness and the keyboard backlight.
- **Advanced Audio Routing** sends an app's sound to the output you choose, at its own volume, and feeds a mic into a virtual input device.
- **Display** has Dark Mode, Night Shift with warmth, and True Tone.
- **Bluetooth** connects and disconnects devices and shows their battery levels.

### Quick tools and system stats

<table>
  <tr>
    <td align="center" valign="top"><img src="docs/screenshots/panel-quick-tools.png" width="260" alt="Quick Note, Quick Record and Quick Timer sections"></td>
    <td align="center" valign="top"><img src="docs/screenshots/panel-system.png" width="260" alt="CPU and GPU, Memory and Temps sections"></td>
  </tr>
  <tr>
    <td align="center">Quick tools</td>
    <td align="center">System stats</td>
  </tr>
</table>

- **Quick Note** keeps a short note, and can show it in the menu bar.
- **Quick Record** records a mic, a single app, or the built-in drums and piano to an `.m4a` file.
- **Quick Timer** runs up to three timers of up to 60 minutes, with countdowns in the menu bar.
- **CPU & GPU, Memory, Temps and Battery** show live graphs, top apps, temperatures and battery health.

### Sports, drums and piano

<table>
  <tr>
    <td align="center" valign="top"><img src="docs/screenshots/section-sports.png" width="260" alt="Sports section with today's games"></td>
    <td align="center" valign="top"><img src="docs/screenshots/section-drums.png" width="260" alt="Neon drum kit with its keyboard keys"></td>
    <td align="center" valign="top"><img src="docs/screenshots/section-piano.png" width="260" alt="One-octave piano with its keyboard keys"></td>
  </tr>
  <tr>
    <td align="center">Sports</td>
    <td align="center">Drum Set</td>
    <td align="center">Piano</td>
  </tr>
</table>

- **Sports** lists today's games for the leagues you pick (NFL, NBA, MLB, NHL, soccer, college and more). Click a game for details, or right-click it to show its score in the menu bar. It leaves the menu bar an hour after the game ends.
- **Drum Set** and **Piano** play from the mouse or the keyboard, using the keys shown. Hold Shift on the piano for a sustain pedal. With Logic Pro's sounds installed, they use its SoCal kit and Steinway, read from your own Logic install. Otherwise the drums use the recordings in this repo, and the piano uses the one built into macOS.

## Make it yours

The paintbrush menu at the bottom of the panel sets the theme, fader style and menu bar icon.

<p align="center">
  <img src="docs/screenshots/menu-bar-icons.png" width="376" alt="Menu bar icon styles: Knobs, Knobs and Faders, Trio, and Faders in four looks">
</p>

- **Menu bar icon:** Knobs, Faders, Knobs & Faders or Trio. All of them follow your live levels, and Faders matches the panel's fader style.
- **Separate menu bar items:** right-click the Battery, Temps, Sports, Quick Record, Drum Set or Piano header and choose **Move to Menu Bar**. **Move to Panel** puts it back.
- **Battery style:** in the gear menu of the Battery section.

## Drums for iPhone

`ControlDeckDrums` is an iPhone app (iOS 18+) with the same drum kit. It plays the recordings in this repo and includes a control for Control Center, the Lock Screen or the Action Button that opens the kit.

## Build

Open `ControlDeck.xcodeproj` in Xcode 16 or later.

- **Mac:** choose the `ControlDeck` scheme and press ⌘R. It's set to "Sign to Run Locally". If you have a team, set it under Signing & Capabilities so permissions survive rebuilds.
- **iPhone:** choose the `ControlDeckDrums` scheme, set your own team and bundle identifiers on the `ControlDeckDrums` and `ControlDeckDrumsControl` targets, then run it on your phone.

To install the Mac app, use Product → Archive → Distribute → Copy App and move it to `/Applications`. Tick **Open at Login** in the panel, then hide the Sound, Display and Keyboard Brightness icons in System Settings → Control Center.

macOS asks for access the first time a feature needs it: Bluetooth, the microphone, audio from other apps, and notifications for timers.

## How it works

| Control | Mechanism |
|---|---|
| Volume, mute, output | CoreAudio (public) |
| Per-app routing and recording | CoreAudio process taps (public) |
| Built-in display brightness | DisplayServices (private) |
| External display brightness | DisplayServices where the display supports it, otherwise DDC/CI over IOAVService I²C (private) |
| Dark Mode | SkyLight `SLSSetAppearanceThemeLegacy` (private), with an AppleScript fallback |
| Night Shift | CoreBrightness `CBBlueLightClient` (private) |
| True Tone | CoreBrightness `CBTrueToneClient` (private) |
| Keyboard backlight | CoreBrightness `KeyboardBrightnessClient` (private) |
| Scores | ESPN's public scoreboard feed |

## Known limits
- An external display appears only if its brightness can be controlled. For DDC monitors, turn on DDC/CI in the monitor's own menu.
- DDC monitors are matched by order, so this is only exact with one of them connected.
- DDC doesn't work through the built-in HDMI port on some Apple Silicon Macs. USB-C and DisplayPort do.
- HDMI and DisplayPort audio outputs usually have no software volume, so the fader is disabled, as in macOS.

## Project layout
```
ControlDeck/               Mac app
├─ App/                    Scenes, menu bar labels, sections moved to the menu bar
├─ Audio/                  Devices, routing, meters, Quick Record, drum and piano sound
├─ System/                 Displays, Bluetooth, battery, CPU, memory, temperatures, timers, scores
├─ Views/                  Main panel, its sections and the routing window
│  └─ Controls/            Faders and sliders
├─ MenuBar/                Menu bar icon, battery, timer, note and score images
├─ Theme/                  Standard, Brushed Metal and Wood
├─ Playground/             Xcode canvas previews
└─ Resources/              Assets and the volume-change sound
ControlDeckDrums/          iPhone drum app, plus the drum recordings both apps use
ControlDeckDrumsControl/   Control Center / Action Button control
```
These folders are synced with Xcode, so files you add to one are built into its target automatically.
