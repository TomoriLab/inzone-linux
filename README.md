![INZONE Linux — Native headset control for Linux](docs/images/inzone-linux-banner.png)

# Sony INZONE H9 II for Linux

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Swift 6.3](https://img.shields.io/badge/Swift-6.3%2B-orange.svg)](https://www.swift.org)
[![PipeWire](https://img.shields.io/badge/Audio-PipeWire%20%2F%20WirePlumber-brightgreen.svg)](https://pipewire.org)

A native Linux control and DSP audio stack for the **Sony INZONE H9 II (MDR-G900N / Model Code YY2987)** wireless gaming headset.

Reverse-engineered from the Windows-only **INZONE Hub** utility, this project implements layout-preserving 2.0, 5.1, and 7.1 audio rendering, Sony proprietary 10-band EQ and presets, USB HID hardware control, dynamic sound profiles, and automated profile switching using **PipeWire**, **WirePlumber**, and an **Embedded Swift native LADSPA engine**.

Sony account and cloud functions are outside the project scope. Firmware support is deliberately limited to reading the versions installed on the headset and transceiver. The project does not look up, download, update, or flash firmware.

---

## Key Features

- **Sony Spatial Audio and Surround-Off Downmix**
  - Direct 512-tap FIR rendering from Sony HRTF assets, followed by the H9 II-dedicated 7-stage IIR Biquad hardware correction filter (`wh_g910n_standard.ba`) when surround is enabled.
  - Stereo, 5.1, and 7.1 virtual sinks preserve the source layout. Surround-off profiles use Sony `downmix.hki` instead of bypassing the Sony downmix path.
  - Integrated 32-sample lookahead internal spatial ALC (dynamic limiter) to prevent clipping and balance volume.
- **H9 II Status and Hardware Control (USB HID)**
  - Direct control over headphone hardware volume, headset microphone mute, Active Noise Cancellation, 20-step Ambient Sound level, Voice Focus, Sidetone, and Game/Chat hardware balance.
  - Configurable physical button cycles, power-on defaults, auto-power-off timer, and voice guidance. Status includes battery, installed firmware, headphone, microphone, Bluetooth, and microphone-attachment state.
- **Sony Official 10-Band EQ & 7 Presets**
  - Built-in Flat, FPS 1/2/3, Immersion Flat (RPG), Bass Boost, and Music/Video presets utilizing Sony precision-tuned Biquad coefficient tables.
  - Fully customizable 10-band user EQ (-12 dB to +12 dB in 1 dB steps).
- **Dynamic Profiles and Automatic App Switching**
  - Create, clone, rename, delete, import, and export custom profiles while retaining stable UUID identifiers and their routing templates.
  - Automatically switches to surround/FPS profiles when games launch (supporting native Linux, Steam, Proton, and Wine binaries) and switches to voice mode when Discord launches, restoring the previous profile when exited.
- **Swift Desktop & CLI**
  - Qt Quick desktop interface with Fluent 2 styling and a Swift backend connected over the session D-Bus. Profiles, equalizer, microphone, headset settings, and application rules share the existing validated control layer.
  - `inzonectl` shares the desktop service over the session bus. It supports scripting, hotkeys and window manager integration.
- **Windows Profile & Personalized HRTF Interoperability**
  - Import and export individual entries or complete Windows-compatible `SoundProfile.json` collections. The Linux collection path preserves known fields, ordering, identifiers, routing templates, and retained extension fields subject to validation limits.
  - Import mobile ear-measurement personalization files (`personalized_hrtf.hki`, `YY2987.ba`) through an atomic activate-or-rollback lifecycle.

---

## System Requirements

- **OS**: Linux with PipeWire 1.4 or newer and WirePlumber 0.5 or newer. Older
  releases such as Ubuntu 24.04 and Linux Mint 22 lack the filter graphs the
  processing relies on; the service and `inzone-tools setup` report this.
- **Target Device**: Sony INZONE H9 II USB Wireless Transceiver (USB VID `054C`, PID `0FA8`)
- **Required Runtime Packages**:
  - `pipewire-bin` (`pw-dump`, `pw-cat`, `pw-cli`, etc.)
  - `pulseaudio-utils` (`pactl` for volume control)
  - `systemd` user service support
- **Build Tools**:
  - Swift 6.3 or higher ([Official Swift Installation Guide](https://www.swift.org/install/linux/))
  - `build-essential` (`make`, C++ compiler for Qt, and linker)
  - `ladspa-sdk` (LADSPA C headers)

> **Note**: Neither the Swift toolchain nor .NET is required for daily operation after installation. CLI binaries are statically linked against the Swift standard library, and the DSP plugin is compiled using Embedded Swift for minimal, standalone execution.

---

## Quick Start

In compliance with Sony proprietary licensing, no binary assets are bundled in this repository. A single `make` invocation downloads the official installer, verifies its integrity, extracts filter assets, builds the binaries, and installs the driver stack.

The default download is Sony INZONE Hub **1.0.21.0**. If you already have the
1.0.19.0 installer, you can still use it for [offline asset preparation](docs/repository-files.md#build-configuration-examples).

### 1. Install Dependencies
Debian / Ubuntu:
```sh
sudo apt update
sudo apt install pipewire-bin pulseaudio-utils build-essential ladspa-sdk libsystemd-dev
```

### 2. Build and Install
**Run as a regular user (not root)**:
```sh
# Install audio, CLI, setup tools and the D-Bus service without Qt
make

# Optional desktop, after installing the Qt build requirements below
make gui-install
```

> **Privilege Note**: Do not run `sudo make`. User-space files (`~/.local/bin`, `~/.config`) are installed under regular user permissions. `sudo` is requested only at the final step for installing udev rules (`/etc/udev/rules.d`) and system LADSPA plugins (`/usr/lib/ladspa`).

Run installation in a foreground terminal. The installer gives `sudo` terminal
control during authentication and restores the terminal on completion, failure,
interruption, or timeout. `sudo` reads the password directly without echoing it.

An upgrade from the former PipeWire daemon DSP configuration restarts desktop
audio once to unload the old filter modules. A failed audio restart remains
pending for the next installation. The control service restarts after this
migration. See [updating an existing installation](docs/gui.md#updating-an-existing-installation)
when switching between source and Debian packages. Later profile changes restart
WirePlumber and the dedicated INZONE filter service while keeping PipeWire and
pipewire-pulse running. Playback streams on INZONE outputs move to a temporary
null sink during the switch, then return to the selected output. This preserves
the connections used by PulseAudio-compatible applications.

### 3. Reconnect Device & Activate
Unplug and replug the USB dongle to apply the new udev permissions, then activate the surround sound profile:

```sh
inzonectl profile activate surround
```

Manually activating a managed profile selects Game/Chat on the H9 II card
if another mode such as `pro-audio` is stored. A card set to `off` stays off.
Automatic switching and `restore` preserve the card mode and report a mismatch
if Game/Chat is unavailable.

Game playback inherits the routing template at 48 kHz. FPS uses 128 frames,
Music uses 512 and Balanced and Surround use 256. A saved value, including
64, overrides the template. Choose **Sound → Sound processing → Game playback
frames → Use template default** to clear the override.
See [Game playback on the H9 II](docs/low-latency/README.md).

---

## Debian packages

The package contains the GUI, CLI, setup utility, session D-Bus service, DSP
plugin, and private Swift runtime. Choose a build for the target distribution:

| Build | Target | Qt runtime |
| --- | --- | --- |
| `make deb` | The distribution used to compile it | System Qt 6.10 or later |
| CI `trixie` | Debian 13 amd64 | Bundled Qt 6.11.2 |
| CI `forky` | Debian forky amd64 | Bundled Qt 6.11.2 |

To build a package on the current distribution:

```sh
make deb SWIFT=/path/to/swift/toolchain/usr/bin/swift
```

Use Swift 6.3.3 for the runtime notices included in this repository. Package
installation leaves Sony assets and user configuration to the explicit
`inzone-tools setup` command and does not restart audio. See
[Debian packaging](docs/debian.md) for prerequisites, installation, and setup.

The [Debian packages workflow](.github/workflows/debian-packages.yml) is configured
for push, pull request, and manual runs. Successful jobs upload the `.deb`,
checksums, and verification logs. See [package CI](docs/ci.md) for the artifacts,
local reproduction commands, and the distinction between local checks and
GitHub-hosted validation.

## Qt desktop interface

The desktop uses Swift, Qt Quick 6.10 or later, and the pinned
[Qt Bridge for Swift](https://github.com/qt/qtbridge-swift) `0.2.0-beta` revision.
On Wayland, the navigation and workspace tint the desktop behind the window.
KWin blurs the background when its Blur effect is enabled. The toolbar also
softens settings as they scroll underneath. **Settings → Appearance** offers system, light
and dark themes and a **Reduce transparency** option.
[Fluent 2](https://fluent2.microsoft.design/)

![The desktop background showing through INZONE Control beside the sound profile and equalizer](docs/images/inzone-control.png)

*INZONE Control on KDE Wayland with a connected H9 II and the Music profile active.*

Choose **Settings → Set up headset → Set up** to find a verified INZONE Hub EXE in the
setup cache or Downloads. If no supported installer is available locally, setup
downloads it from Sony. You can also choose a file. An existing installation
prompts for **Force update** or **Cancel** before setup starts. Setup keeps
saved sound profiles. [Desktop setup](docs/gui.md#initialize-from-an-inzone-hub-installer)

For a source installation, install the audio stack first, then build and install
the desktop as the current desktop user:

```sh
make gui-install SWIFT=/path/to/swift/toolchain/usr/bin/swift
inzone-gui
```

The verified toolchain is Swift 6.3.3 with Qt 6.11.2. GUI builds require CMake
3.29 or later, Ninja, Qt Core private headers, Qt Quick Controls and Layouts,
Qt Wayland Client and its platform plugin, and `libsystemd-dev`. The default
build also enables tests, which require Qt Quick Test, Qt Test, and the QtTest
QML module. See [GUI build requirements](docs/gui.md) for details.

The user-prefix `gui-install` build dynamically links the selected Qt and Swift
runtimes; keep those libraries installed. Debian packages include their Swift
runtime privately. The D-Bus service links the Swift runtime statically.

Launch the desktop with `inzone-gui` or `inzonectl gui`. The session bus
activates `inzone-service` on demand. GUI operation uses the desktop user account
and requires no system-bus service.

| Reference | Content |
| --- | --- |
| [Desktop interface](docs/gui.md) | Build, installation paths, editing behavior, architecture, and tests |
| [D-Bus API](docs/dbus.md) | Methods, state schema, errors, and diagnostics |
| [Wayland support](docs/wayland.md) | KDE, GNOME, Hyprland, and Sway targets; diagnostics, validation, and remaining checks |

---

## CLI Command Reference

Use `inzonectl` in the same desktop session as the GUI. It calls the service
over D-Bus and never opens the headset directly.

```sh
inzonectl status
inzonectl profile list
inzonectl profile activate music
inzonectl profile set music playback_frames null
inzonectl --json device status
```

See the [command reference](docs/inzonectl.md) for file transfers, automation
and the JSON error contract.

`inzone-profile` is deprecated. It translates old flags to the shared client
and writes the deprecation notice to stderr. Use `inzonectl gui` for the
desktop interface. The terminal interface has been removed.

### 1. Profile Management
```sh
# Switch profile immediately
inzonectl profile activate surround      # 7.1ch surround mode
inzonectl profile activate fps           # Footstep-boosted FPS mode
inzonectl profile activate music         # Music listening mode

# Check current status and list built-in and custom profiles
inzonectl status
inzonectl profile list

# Create from a built-in or custom base, then manage by stable UUID
inzonectl profile create "Tournament" fps
inzonectl profile clone PROFILE_UUID "Tournament copy"
inzonectl profile rename PROFILE_UUID "Tournament final"
inzonectl profile delete PROFILE_UUID
```

Custom profiles inherit one of the five routing templates (`fps`, `music`,
`voice`, `balanced`, or `surround`) and retain that template when renamed or
round-tripped through the Linux collection path. Up to 256 custom profiles are
stored in `~/.config/inzone-h9-ii/sound-profiles.json`, with a 24 MiB encoded
collection limit that accounts for retained Windows objects. A profile cannot be
deleted while it is active or referenced by an automation rule or pending
restoration state.

### 2. Hardware Device Control (`device set`, `device status`)
```sh
# Query live headset status (battery, firmware, ANC state in JSON)
inzonectl device status

# Change noise control mode (0: Off, 1: Noise Canceling, 2: Ambient Sound)
inzonectl device set anc 1

# Set sidetone (mic monitoring) level (0 to 10)
inzonectl device set sidetone 4

# Enter Ambient mode, then adjust its sound level (1 to 20)
inzonectl device set anc 2
inzonectl device set ambient_level 12

# Adjust Game / Chat hardware balance (0 to 100 in steps of 10, 50 is center)
inzonectl device set game_chat 50
```

> **Supported hardware fields**: `headphone_volume`, `anc`, `ambient_level`, `voice_focus`, `game_chat`, `sidetone`, `toggle_off`, `toggle_nc`, `toggle_ambient`, `nc_startup`, `bt_startup`, `auto_power`, `language`, `guidance`

The H9 II reports headphone and boom-microphone mute state through Events 33
and 36. Hub 1.0.19.0 changes only the Event 33 volume value for this model and
exposes the generic Event 36 SET button only for INZONE Buds. `device status`
therefore reports both mute states without offering unsupported hardware SETs.

`device status` reports the connected H9 II by name in `device_name`.
The FNATIC Edition appears as `INZONE H9 II FNATIC Edition` in the CLI and desktop when the headset reports its edition.

`device status` sends read-only GET requests, including Event 3 for the
firmware versions installed on the headset and transceiver. It does not query a
release service or compare those values with a latest version. Event 160 and
all firmware lookup, download, update, and flashing paths are intentionally
unsupported.

### 3. DSP and EQ Parameter Control

`profile set`, `preset apply`, and `windows import` now save changes to an inactive
profile without switching audio or cancelling automation. Activate the profile
explicitly to hear those changes. Edits to the active profile still apply immediately.

```sh
# Apply Sony official presets
inzonectl preset apply fps fps1
inzonectl preset apply surround immersion_flat

# Configure Dynamic Range Control (0: Off, 1: Low, 2: High)
inzonectl profile set fps drc 2

# Set custom 10-band EQ values (-12 to +12 dB)
inzonectl profile set music eq '[0, 0, 1, 2, 0, 0, -1, 1, 2, 3]'

# Enable microphone auto gain control
inzonectl profile set voice mic_agc true

# Export and import profile settings
inzonectl settings export my_settings.json
inzonectl settings import my_settings.json
```

### 4. Debug Logging

Set `INZONE_DEBUG=1` in the environment of `inzone-control.service` to log
commands and profile verification. Use `systemctl --user edit inzone-control.service`
to add the following override, then restart the service.

```ini
[Service]
Environment=INZONE_DEBUG=1
```

```sh
systemctl --user try-restart inzone-control.service
tail -f ~/.local/state/inzone-linux/debug.log
```

The log records Game and Chat node latencies, missing or stale DSP-family nodes,
PipeWire command output, exit status, timeout state, and duration. DSP instances append
their plugin index, run count, submitted frames, invalid controls, nonfinite inputs,
biquad recoveries, and missing-port runs when they are released. Command output is
escaped and limited to 4 KiB per record. The file is created with mode `0600` because
diagnostics can include local paths and audio graph properties. Logging remains outside
the real-time LADSPA callback; it does not add file I/O or locking to DSP processing.
When debug mode restarts the INZONE filter service, DSP instance and cleanup summaries
are also written to its journal and can be inspected with
`journalctl --user -u inzone-filter-chain.service -r`.

---

## Automated Profile Switching by Process Detection

Configure a background service to automatically activate surround mode when launching a game and voice mode when launching Discord:

```sh
# Bind executable names to profiles (last argument is priority; higher wins)
inzonectl automation bind cs2 fps 15
inzonectl automation bind game.exe surround 10
inzonectl automation bind discord voice 5

# View registered auto-switch rules
inzonectl automation list

# Enable background service (registers and starts systemd user daemon)
inzonectl automation enable

# Disable service
inzonectl automation disable

# Remove a specific rule
inzonectl automation remove game.exe
```

- **Full Wine / Proton Support**: Accurately detects Windows process names (`*.exe`) running under Steam Proton or Wine in addition to native Linux executables.
- **Audio Debounce**: Requires a 2-second continuous state match before switching, preventing transient audio interruptions during brief process spawns.
- **Smart Restoration & Manual Priority**: Automatically restores the previous profile upon game exit. If the user manually changes profiles while a game is running, the manual selection takes precedence and is retained.

```mermaid
sequenceDiagram
    autonumber
    participant App as Target Process (Game / Discord)
    participant Daemon as Auto Daemon (inzone-profile-auto)
    participant PipeWire as WirePlumber / PipeWire
    participant Headset as INZONE H9 II Transceiver

    App->>Daemon: Process launch detected (Linux native or Wine/Proton exe)
    Note over Daemon: 2-second debounce wait (prevents glitches)
    Daemon->>PipeWire: Request mapped profile (surround / fps / voice)
    PipeWire->>Headset: Update audio routing and DSP nodes in real time
    Note over App,Headset: Audio renders with optimized profile
    App->>Daemon: Process exit detected
    Daemon->>PipeWire: Restore previous profile
    PipeWire->>Headset: Revert audio routing to baseline settings
```

---

## Windows Profiles & Personalized HRTF Integration

### 1. Import Mobile App Personalized HRTF
Personalized spatial audio generated via ear photography in the Sony mobile app can be imported into Linux:
- **Windows Path**: `%APPDATA%\Sony\INZONE Hub\VirtualizeUser`
- **Required Files**: `personalized_hrtf.hki` and model correction file `YY2987.ba`

```sh
# Import personalized files (automatic Cipher 7 decryption & validation)
inzonectl personalize import /path/to/personalized_hrtf.hki /path/to/YY2987.ba

# Enable personalized HRTF in surround profile
inzonectl profile set surround hrtf '"personal"'

# Reset profiles to the standard HRTF and inspect or retry retired-bank cleanup
inzonectl personalize reset
inzonectl personalize cleanup-status
inzonectl personalize cleanup
```

Import decrypts and validates both files into a private staged bank, atomically
exchanges the complete bank, and activates the current profile. An activation
failure triggers restoration of the previous bank and profile state. If the
asset swap-back itself cannot complete, the unresolved old bank remains protected
from cleanup and the combined failure is reported. Replaced banks are retired
until no FIR loader can still hold them; a committed import or reset may therefore
report cleanup as pending without reverting the committed audio state.

### 2. Windows INZONE Hub Profile (`SoundProfile.json`)
Directly import or export profiles configured in Windows INZONE Hub (`%APPDATA%\Sony\INZONE Hub\SoundProfile.json`):

```sh
# List profiles in Windows file
inzonectl windows list /path/to/SoundProfile.json

# Import a specific profile to Linux
inzonectl windows import surround /path/to/SoundProfile.json 1

# Export one Linux profile to a Windows-compatible JSON file
inzonectl windows export surround exported_profile.json

# Import or export a complete Windows-compatible collection through the CLI
inzonectl windows append /path/to/SoundProfile.json
inzonectl windows export-collection exported_collection.json
```

Collection import appends profiles and reports imported and skipped counts at
the 256-profile limit. Replacement publishes the collection atomically and
rejects active or automation-referenced profiles that would disappear. Existing Windows objects are retained so
unknown extension fields can survive a Linux import/export cycle. Import still validates known
enums, EQ values, profile count, identifiers, names, and file-size limits; it is
not an unrestricted byte-for-byte identity operation. Windows collection files
are limited to 16 MiB and 256 entries. Linux-only options that cannot be represented
without loss cause export to fail instead of being silently dropped.

The Linux extension `x-inzone-linux-playback-frames` stores explicit Game block
sizes, including 64. Importing a single profile without that field clears the
destination override so it inherits its template. Collection entries without
that field also inherit their templates.

Acceptance by INZONE Hub and preservation of the Linux extensions
after Hub loads and saves the file remain `Verification required`. When a unique
`ProfileID` matches the collection already installed on the same machine, import
can recover a stripped routing template from that existing record. A cross-machine
file without the extension falls back to `surround` or `balanced` from its
Surround flag.

---

## Playback volume and mpv

**Playback** follows the active INZONE output. Check **Hardware Game** if the
downmix or surround output sounds quiet. The installer and profile switches
leave hardware gain unchanged. Raising it can also affect applications routed
directly to the headset.

Setup leaves `~/.config/mpv/mpv.conf` untouched. To follow desktop output
changes, remove any `audio-device=` line that pins mpv to the H9 II
`iec958-stereo` or `stereo-game` output and restart mpv.

## Audio Architecture & DSP Pipeline

The INZONE H9 II wireless USB transceiver exposes two independent physical PCM playback streams:
- **Game Stream (PCM 1)**: `alsa_output.usb-Sony_INZONE_H9_II-00.stereo-game` (games and primary audio)
- **Chat Stream (PCM 0)**: `alsa_output.usb-Sony_INZONE_H9_II-00.stereo-chat` (Discord and voice communications)

The driver creates layout-specific virtual sinks and renders stereo to the Game
stream. Applications should select the sink matching the stream they produce.
Each graph declares that exact layout and sets `stream.dont-remix=true` and
`channelmix.upmix=false`; normal desktop-session negotiation still requires
environment-specific verification.

| Input layout | Surround enabled | Surround off |
|---|---|---|
| 2.0 (`FL FR`) | `inzone.sony-surround.stereo` | `inzone.sony-downmix` |
| 5.1 (`FL FR FC LFE SL SR`) | `inzone.sony-surround.5.1` | `inzone.sony-downmix.5.1` |
| 7.1 (`FL FR FC LFE RL RR SL SR`) | `inzone.sony-surround` | `inzone.sony-downmix.7.1` |

The default for a surround-template profile is the 7.1 surround sink. The
default for other Game-template profiles is the stereo downmix sink. Voice uses
the physical Chat stream, and Restore returns to the physical Game stream.

```mermaid
flowchart TD
    subgraph Input ["Audio Input"]
        InLayout["2.0 / 5.1 / 7.1 stream<br>Exact source channel layout"]
        InChat["Voice Chat Stream<br>(Discord, voice apps)"]
    end

    subgraph PipeWire ["PipeWire layout-specific virtual sink"]
        Stage1["Direct 512-tap FIR<br>standard / personal / downmix descriptor"]
        Stage2["Surround only: 7-stage model BA per ear"]
        Stage3["Spatial ALC<br>32-sample lookahead and +1.0 dB boost"]
        
        subgraph InlineDSP ["Optional Inline DSP Chain"]
            DSP1["Amp1 (-18 dB attenuation)"]
            DSP2["Sony ModeEqualizer (Immersive soundfield)"]
            DSP3["Sony 10-band User EQ (Precalculated tables)"]
            DSP4["Output ALC (Threshold -18 dB, Ratio 1000:1)"]
            DSP5["Amp2 (+18 dB recovery)"]
            DSP6["Peak DRC (Low / High)"]
            DSP1 --> DSP2 --> DSP3 --> DSP4 --> DSP5 --> DSP6
        end

        Stage1 --> Stage2 --> Stage3 --> InlineDSP
    end

    subgraph Hardware ["Sony INZONE H9 II Transceiver (054C:0FA8)"]
        SinkGame["Game Stream (PCM 1, Interface 4)<br>16-bit 48kHz Stereo"]
        SinkChat["Chat Stream (PCM 0, Interface 1)<br>16-bit 48kHz Stereo"]
    end

    InLayout --> Stage1
    InlineDSP --> SinkGame
    InChat --> SinkChat
```

> **In-Game Audio Configuration**:
> If a game provides its own headphone spatializer or 3D audio engine, running both can cause phase cancellation and muffled sound. Disable that spatializer and select the virtual sink whose 2.0, 5.1, or 7.1 layout matches the game's speaker output.

---

## Development & Build Targets

Contributors must follow [AGENTS.md](AGENTS.md). Run project build, test,
diagnostic, and device commands only in a normal unsandboxed environment; use a
sandbox only for file editing. The project policy also fixes the firmware boundary
at installed-version GET support and forbids updater implementation or execution.

Common `make` targets for repository maintenance:

```sh
# 1. Synchronize Swift dependencies
make sync

# 2. Download official installer and verify SHA-256
make fetch

# 3. Extract assets statically and decompile
make assets

# 4. Build all targets (CLI + Embedded Swift LADSPA DSP)
make build

# 5. Run test suite and DSP numerical verification
make check

# 6. Display Make targets and options
make help
```

---

## Technical Documentation

Detailed reverse-engineering specifications and internal implementation architectures are available in `docs/`:

- [Feature Specification & Implementation Status (docs/features.md)](docs/features.md): Feature matrix, scope, and Hub parity
- [Reverse Engineering Technical Specification (docs/reverse-engineering.md)](docs/reverse-engineering.md): Binary disassembly, key derivation algorithms, and USB HID protocol
- [Repository Structure & Asset Lifecycle (docs/repository-files.md)](docs/repository-files.md): Clean-room asset policies, build lifecycle, and directory layout
- [Implementation & Verification Audit (docs/completion-audit.md)](docs/completion-audit.md): Numerical precision verification and diagnostic test results
- [Analysis Reports and Verification Archive (analysis/README.md)](analysis/README.md): Measurement summaries and JSON reports

---

## License

Distributed under the [MIT License](LICENSE). Sony and INZONE are trademarks or registered trademarks of Sony Group Corporation. This project is an independent community open-source effort and is not affiliated with or endorsed by Sony.
