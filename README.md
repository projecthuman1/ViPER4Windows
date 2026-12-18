# ViPER4Windows

> **Support the project:** everything in the app is free. If you enjoy it, your
> support helps keep this project going: [ko-fi.com/projectandbunny](https://ko-fi.com/projectandbunny)

System-wide audio effects for Windows.

ViPER4Windows brings the ViPER audio processing engine to Windows. It installs as a
Windows Audio Processing Object (APO) that hooks into the system audio pipeline and applies
ViPER effects in real time to all audio output, with a modern Fluent UI front-end.

![Home page](docs/images/home.jpg)

## A look inside

| Zaagify: turn any song into a hard kick edit | Cleanify: clean up and sharpen a song |
| --- | --- |
| ![Zaagify](docs/images/zaagify.jpg) | ![Cleanify](docs/images/cleanify.jpg) |

| Remaster a file with your sound | Voice: a clearer mic, or a voice changer |
| --- | --- |
| ![Remaster](docs/images/remaster.jpg) | ![Voice](docs/images/voice.jpg) |

| Presets: ready-made sounds | Text to speech through your mic |
| --- | --- |
| ![Presets](docs/images/presets.jpg) | ![Text to speech](docs/images/text-to-speech.jpg) |

## Additions in this fork

- **A new look and a Home page**: big buttons for the things people do most (better
  sound, more bass, Zaagify a song, clean up a song, soundboard, my voice, let the PC
  talk, app volumes, no sound?), 3D icons and colour gradients across the app.
- **Zaagify**: turns any song into a hard kick edit. Pick a style (Uptempo, Hardstyle,
  Frenchcore, Terror, Long zaag, Latin zaag, Latin Growl and more, or mix styles), and
  it finds the tempo and key, adds kicks that follow the song's chords, builds, drops,
  fills and percussion, and masters the result. *Simple tuning* asks plain questions
  (how loud, how fast, how crazy); *Advanced fine tuning* has every setting. Kicks can
  be recorded or synthesized, with long held kicks, kick melody modes (follow the song,
  own melody, low motion), your own kick samples, saved styles, and an editor to change
  single kicks and parts afterwards.
- **Cleanify**: cleans up a song and makes it sharp, made for AI-generated songs and
  safe on any other. It tunes an off-key song, tames harsh vocals, restores soft kicks
  and attacks, and masters it. *Studio mode* first splits the song into stems with an
  offline AI model (downloaded on first use) and repairs each on its own.
- **Voice**: makes your microphone sound better in every app: noise suppression
  (RNNoise), noise gate, voice EQ, compressor, ready-made voice presets, a voice
  changer, mic monitoring, and ducking of game or music while someone talks.
- **Text to speech**: type something and the app says it through your microphone
  (Windows, TikTok or offline Piper voices), with pitch, speed and voice changer.
- **Soundboard**: play sounds into your mic with shortcuts, at a safe volume, with an
  effect per sound. Your sounds are kept when you update.
- **Presets**: starter presets (Gaming, Music, Movies, Bass Boost, Voice / Podcast),
  your own presets, and automatic presets per app.
- **Shortcuts, backups and updates**: global keyboard shortcuts, a setup wizard,
  diagnostics reports, copies of your settings, and one-click updates.
- **Windows 11 repair** (Devices page → *Repair* / *Repair all outputs*, or
  `tools\Repair-ViPER4Windows.ps1`). Fixes endpoints where the APO never loads
  (status stuck at "APO connected, idle", sample rate 0 Hz). It removes effect slots
  that point at COM classes which are not installed, rewrites missing processing-mode
  lists, re-registers the APO metadata with the audio engine, then restarts audio.
- **Mixer**: a Sonar-style mixer. Drag apps that are playing sound into the
  Game / Chat / Media / Aux channels. Each channel sends its apps to a chosen output
  device, with its own volume and mute and a volume per app. Routing uses Windows'
  per-app default device, the same mechanism as *Settings → Sound → Volume mixer*.
  Settings are kept in `%APPDATA%\ViPER4Windows\mixer.json`.
- **Stream mix (OBS)**: set a channel to *LIVE* and its apps are copied into a
  stream output, normally a virtual cable such as VB-CABLE that OBS captures. You keep
  hearing everything on each channel's own device. The copy is made with per-process
  loopback capture (Windows 10 2004+), so only the apps in LIVE channels reach the
  stream. Each channel has a **You** slider (what you hear) and a **Stream** slider
  (what viewers hear), which don't affect each other. Each channel can also have its
  own output (for example its own cable, giving a separate OBS track).
  **Setup guide (VB-CABLE + OBS): [docs/STREAMING.md](docs/STREAMING.md).** VB-CABLE
  is not bundled; install it yourself from vb-audio.com (donationware).
- **Microphone channel**: your real mic as a Mixer channel with a level, mute and
  LIVE switch and its own output. Send Mic + Media to *CABLE Input* and pick
  *CABLE Output* as the input in Discord to talk with music. A loop guard blocks
  feeding a cable back into itself. See
  [docs/STREAMING.md](docs/STREAMING.md#voice-chat-with-music-the-microphone-channel--vb-cable).
- **Mic mix**: set a channel to *MIC* and its apps are mixed into your **real
  default microphone**, by a small capture-side plug-in (a separate APO class that
  runs no ViPER effects). Voice chat and recording apps then hear your voice plus the
  music. There's a level per channel and a Voice slider, and no virtual cable is needed.
  Set up and removed from the Mixer page (removal restores the mic's settings).
  See [docs/STREAMING.md](docs/STREAMING.md#music-into-your-microphone-mic-mix).
- **`v4w-cli mixer …`**: control the mixer from the command line (assign apps, LIVE/MIC,
  levels, Mic mix setup, status).
- **Remaster file** (on the *Remaster & Cleanify* page): processes an audio file offline with the current ViPER settings
  and saves it as WAV (24-bit), MP3 or OGG Vorbis (`v4w-render.exe`, with a bundled
  LGPL ffmpeg build fetched by `make ffmpeg`).

## Features

### Audio Effects

Effects are grouped by the page they live on in the UI:

- **Output**
  - Output Volume / Channel Pan / Master Limiter

- **Equalizer**
  - FIR Equalizer (10 / 15 / 25 / 31 bands) with importable/exportable EQ presets
  - Dynamic EQ (per-band threshold / attack / release)

- **Tone**
  - ViPER Bass (Natural / Pure Bass / Subwoofer) and Bass Mono
  - Psychoacoustic Bass Enhancement
  - ViPER Clarity (Natural / OZone / XHiFi)
  - Tube Simulator and AnalogX warmth
  - Spectrum Extension (VSE)

- **Spatial**
  - Field Surround (stereo widening, mid image, depth)
  - Differential Surround
  - Stereo Imager (3-band width control)
  - Headphone Surround+ (VHE) virtual surround for headphones
  - Reverberation with full room modeling
  - Auditory System Protection (CURe crossfeed)

- **Dynamics**
  - Playback Gain Control (AGC) and LUFS targeting
  - FET Compressor and Multiband Compressor (5-band)
  - Dynamic System headphone virtualization
  - Speaker Optimization (speaker-only)
  - ViPER-DDC device correction (.vdc profiles)
  - Convolver with WAV/IRS impulse responses

### App Features

- Fluent design UI with a system-tray icon
- Per-device profiles with automatic switching on output change
- Cross-platform preset format shared with ViPER4Android and ViPER4Mac
- Preset, DDC, convolver kernel, EQ, and Dynamic System import/export
- Command-line interface (`v4w-cli`)
- Optional start-at-boot
- In-app driver status and per-endpoint APO registration

## Requirements

- Windows 10 version 1809 or later (x64)
- Tested on Windows 10 and Windows 11
- Visual Studio 2022 or later with C++ desktop workload (for building)
- Flutter 3.47+ (for building the UI)
- Inno Setup 6 (for building the installer)

## Installation

1. Download `ViPER4Windows_Setup.exe` from the [Releases](https://github.com/projecthuman1/ViPER4Windows/releases) page and install it.
   Setup restarts Windows Audio (sound stops for a few seconds), so no reboot is needed.
2. In the app, go to the **Driver Status** page and register the audio endpoints you want ViPER to process
3. If the sound doesn't change, use **Devices → Repair all outputs**
4. Tune your effects and enjoy

Later versions can be installed from inside the app: **Updates** page or the
**Check for updates** button in the title bar. The app closes, updates and opens again
by itself.

## Building

Ensure `MSBuild`, `flutter`, and `ISCC` are on your PATH, then:

```bash
git clone --recursive -b win11-fix-mixer-remaster https://github.com/projecthuman1/ViPER4Windows.git
cd ViPER4Windows
make installer
```

Build individual components:

```bash
make driver              # APO DLL only
make app                 # Flutter UI only
make installer           # Full build: driver + app + installer
```

## Presets and Profiles

User data is stored in `%APPDATA%\ViPER4Windows\`. You can import and export:

- **Full presets** (JSON) capturing all effect settings at once
- **DDC profiles** (.vdc) for device-specific frequency correction
- **Convolver kernels** (WAV/IRS) for impulse response processing
- **EQ presets** and **Dynamic System presets** individually

Presets use the **v2 grouped-JSON format** (`schemaVersion: 2`) shared with ViPER4Android and
ViPER4Mac — a preset saved on one platform loads identically on the others.

```json
{
  "schemaVersion": 2,
  "name": "My Preset",
  "equalizer": {
    "enable": true,
    "bandCount": 10,
    "bands": [3.0, 2.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.0, 3.0]
  },
  "bass": { "enable": true, "mode": 0, "frequency": 55, "gain": 60 },
  "ddc": { "enable": false, "device": "" }
}
```

A preset holds a single unified effect state; it no longer stores separate headphone and speaker
copies. State is applied to an output through the per-device profile system, and settings are saved automatically.

## Command-line interface

ViPER4Windows installs a command-line tool, `v4w-cli`, alongside the app. Enable the
"Add v4w-cli to PATH" option during installation to call it from any terminal.

`v4w-cli` controls the **running** app: commands are applied live, so loading a preset or toggling
master updates both the UI and the audio in real time. If the app is not running, the command prints an error and exits non-zero.

```text
v4w-cli preset list                 List saved presets
v4w-cli preset load <name>          Load a preset
v4w-cli preset save <name>          Save current settings as a preset
v4w-cli preset delete <name>        Delete a preset
v4w-cli preset rename <old> <new>   Rename a preset
v4w-cli preset import <path>        Import a preset .json file

v4w-cli master                      Show master on/off state
v4w-cli master on|off               Enable or disable all effects
v4w-cli master toggle               Flip the master state

v4w-cli device current              Show the current output device
v4w-cli device list                 List known devices
v4w-cli device show [id]            Show a device's id, name, and type
v4w-cli device delete <id>          Delete a device's saved settings

v4w-cli status                      Show master, driver, APO, and device status
v4w-cli help                        Show usage
```

## Per-Device Profiles

Each audio output device keeps its **own** full effect profile. When you switch outputs, the app
automatically loads the incoming device's profile, so your speakers and each pair of headphones
remember their own tuning.

### How a device is identified

The active output is detected from the Windows Core Audio API (the default render endpoint), and
each device is keyed by its endpoint ID. The device's form factor (from its Windows properties)
determines whether it is treated as **headphone** or **speaker**.

### When profiles are saved and loaded

- **On app background / close-to-tray / quit**: the current settings are saved to the active device's profile.
- **First time a device is seen**: a profile is created automatically from the current settings.

### Managing profiles

Open the **Devices** page (or use `v4w-cli device ...`) to manage saved profiles: view the current
device, list known devices, or delete a device's saved settings.

## Uninstall

Run the uninstaller from Add/Remove Programs. It removes all APO registrations, restores the
original audio endpoint effect chains and `DisableProtectedAudioDG` value, deletes the start-at-boot
shortcut, and cleans up registry entries.

The data folder in `%APPDATA%\ViPER4Windows\` is not removed automatically; delete it manually if
you want to clear your presets and profiles.

If you chose "Add v4w-cli to PATH" during installation, it is left in the system `Path` after uninstall,
remove it manually from System Properties > Environment Variables if you want to clear it.

## Credits

- **ViPER4Android** by Zhuhang and ViPER520
- **ViPERDSP** reverse engineering by Martmists, Iscle, and likelikeslike ([ViPERDSP](https://github.com/likelikeslike/ViPERDSP))
