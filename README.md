# mw5mercs-trackir (`MW5HeadTrack` Overlay)

![MW5HeadTrack TrackIR Demo](mw5mercs_trackir_demo_small.webp)

Six-axis TrackIR / OpenTrack head tracking mod overlay for **MechWarrior 5: Mercenaries** (works on Windows and on Linux via Steam Proton + [`tobii-linux-trackir-games`](https://github.com/teqonix/tobii-linux-trackir-games)).

This repository tracks the lightweight mod source and configuration overlay on top of upstream [`UE4SS-RE/RE-UE4SS`](https://github.com/UE4SS-RE/RE-UE4SS):
- `ue4ss/Mods/MW5HeadTrack/Scripts/main.lua` — includes a `PlayerController` caching fix to avoid calling `FindFirstOf("PlayerController")` every camera tick
- `ue4ss/Mods/MW5HeadTrack/MW5HeadTrack.ini` — axis scaling, limits, and TrackIR profile ID (`13302`)
- `ue4ss/UE4SS-settings.ini` — MW5-tuned UE4SS settings (`MajorVersion = 4`, `MinorVersion = 26`, `bUseUObjectArrayCache = false`, `EnableHotReloadSystem = 0`)

Compiled `trackbridge.dll` is published in [GitHub Releases](https://github.com/teqonix/mw5mercs-trackir/releases) (`mw5mercs-trackir-*.zip`) rather than committed to Git.

## Installation

### Option 1: Automated Setup (Linux / Steam Proton)
Use [`tobii-linux-trackir-games`](https://github.com/teqonix/tobii-linux-trackir-games), which automatically downloads upstream `UE4SS` and overlays this release into your MW5 Steam folder:

```bash
launch-opentrack --setup --games mw5-mercenaries
```

### Option 2: Manual Installation
1. Download an experimental/beta `UE4SS` build (3.0.1 Beta `cdbc0b66` or newer; stable 3.0.1 crashes on MW5 v1.15 with `"PS scan timed out"`) from [`UE4SS-RE/RE-UE4SS`](https://github.com/UE4SS-RE/RE-UE4SS/releases) and extract it into `<MW5>/MW5Mercs/Binaries/Win64/`.
2. Download the latest `mw5mercs-trackir-*.zip` from this repository's [Releases](https://github.com/teqonix/mw5mercs-trackir/releases) and extract it into `<MW5>/MW5Mercs/Binaries/Win64/`, overwriting `ue4ss/UE4SS-settings.ini`.
3. On Linux/Proton, if `dwmapi.dll` is not loaded automatically, add Steam launch option:
   ```
   WINEDLLOVERRIDES="dwmapi=n,b" %command%
   ```

## In-Game Hotkeys

- `F6` — toggle head-aimed arm tracking on/off (aims arm-mounted weapons where you look, within each mech's `ArmTwistBounds`, when Arm Lock is off)
- `F7` — toggle head tracking on/off
- `F9` — recenter
- `F10` / `F11` — invert pitch / yaw
- `Shift+F10` / `Shift+F11` — invert roll / sideways lean
- `F8` — write camera diagnostics to `ue4ss/UE4SS.log`

## Attribution & License

- **Original mod**: [**MW5HeadTrack**](https://www.nexusmods.com/mechwarrior5mercenaries/mods/1646?tab=description) by [**EASTWOODTATTOOs**](https://www.nexusmods.com/profile/EASTWOODTATTOOs?gameId=3099) (originally published on Nexus Mods). Free to use, modify, repackage, and redistribute with credit; see [LICENSE.txt](LICENSE.txt).
- **UE4SS**: [`UE4SS-RE/RE-UE4SS`](https://github.com/UE4SS-RE/RE-UE4SS), MIT License (see [UE4SS-LICENSE.txt](UE4SS-LICENSE.txt)).
