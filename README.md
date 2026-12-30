<h1 align="center">
  <img src="docs/images/readme/wave.gif" width="100%" alt="ViPER4Windows · Projecthuman1 Edition — System-wide audio for Windows">
</h1>

<p align="center">
  <a href="https://github.com/projecthuman1/ViPER4Windows/releases/latest/download/ViPER4Windows_Setup.exe"><img src="docs/images/readme/download.svg" height="44" alt="Download for Windows"></a>
  &nbsp;
  <a href="https://www.youtube.com/watch?v=Xlun8SlVJRY"><img src="docs/images/readme/demo.svg" height="44" alt="Watch the demo"></a>
  &nbsp;
  <a href="https://ko-fi.com/projectandbunny"><img src="docs/images/readme/support.svg" height="44" alt="Support on Ko-fi"></a>
</p>

<p align="center">
  <strong>Free for 64-bit Windows 10 (1809+) and Windows 11</strong><br>
  <a href="#install">Install</a> &nbsp; · &nbsp;
  <a href="#features">Features</a> &nbsp; · &nbsp;
  <a href="docs/STREAMING.md">Streaming guide</a> &nbsp; · &nbsp;
  <a href="#reference">Reference</a> &nbsp; · &nbsp;
  <a href="https://github.com/projecthuman1/ViPER4Windows/releases">Release notes</a>
</p>

**ViPER4Windows** applies audio effects across your PC. Switch presets when you plug in headphones, give chat and games separate volume controls, or send a different mix to OBS. The Projecthuman1 Edition also includes a kick designer, song editor and microphone tools.

![ViPER4Windows tour showing Home, Zaagify, Cleanify, Voice and Presets](docs/images/readme/tour.gif)

<p align="center">
  <a href="docs/images/home.jpg">Home</a> ·
  <a href="docs/images/zaagify.jpg">Zaagify</a> ·
  <a href="docs/images/cleanify.jpg">Cleanify</a> ·
  <a href="docs/images/voice.jpg">Voice</a> ·
  <a href="docs/images/presets.jpg">Presets</a> ·
  <a href="docs/images/remaster.jpg">Remaster</a> ·
  <a href="docs/images/text-to-speech.jpg">Text to speech</a>
</p>

## Install

1. Download **`ViPER4Windows_Setup.exe`** from the [latest release](https://github.com/projecthuman1/ViPER4Windows/releases/latest) and run it. Setup briefly restarts Windows Audio. No reboot is needed.
2. Open **Driver Status** and register the speakers or headphones you use.
3. On **Home**, choose a preset. Toggle the power button to compare it with your original sound.

> [!TIP]
> **No change in sound?** Go to **Devices → Repair all outputs**. This can also help if Driver Status shows “APO connected, idle” at 0 Hz on Windows 11.

To update, open **Updates** or select **Check for updates** in the title bar. The app will close and reopen automatically.

## Features

| | Tool | What you can do |
| :---: | --- | --- |
| <img src="ViPER4Windows/assets/icons3d/equalizer.png" width="36" alt=""> | **Playback** | Tune up to 31 EQ bands, shape bass and surround sound, and save a profile for each device. |
| <img src="ViPER4Windows/assets/icons3d/saw.png" width="36" alt=""> | **Zaagify** | Design a kick, match it to the song’s key and tempo, then edit the drops, fills and melodies. |
| <img src="ViPER4Windows/assets/icons3d/gem.png" width="36" alt=""> | **Cleanify** | Tame harsh vocals, restore soft attacks and repair individual stems in Studio mode. |
| <img src="ViPER4Windows/assets/icons3d/vinyl.png" width="36" alt=""> | **Remaster** | Apply your sound settings to a file and export WAV, MP3 or OGG Vorbis. |
| <img src="ViPER4Windows/assets/icons3d/mic.png" width="36" alt=""> | **Voice** | Reduce noise, change your voice or play soundboard clips and text to speech through your mic. |
| <img src="ViPER4Windows/assets/icons3d/faders.png" width="36" alt=""> | **Mixer** | Route games, chat and music to separate devices. Set different levels for yourself and your stream. |

<details>
<summary><strong>Music editing, kick design and mastering</strong></summary>

- **Zaagify** turns any song into a hard kick edit.
  - Pick a style: Uptempo, Hardstyle, Frenchcore, Terror, Industrial (kicks made of
    struck metal), Mix up (a new kick sound every 8 bars), KRACH (long, hard kicks that
    ring over the bar line), Long zaag, Latin zaag, Latin Growl and more. You can also
    mix styles.
  - It finds the tempo and key, adds kicks that follow the song's chords, builds, drops,
    fills and percussion, and masters the result.
  - *Make it yours*: *Simple* is big picture buttons (how loud, how fast, how crazy).
    *Advanced* has every setting, and can go past the usual limits.
  - Kicks can be recorded or synthesized, with long held kicks and three kick melody
    modes (follow the song, own melody, low motion).
  - *Kick designer*: make your own kick by pulling, drawing or letting the magic do it,
    then use it alone or together with the styles.
  - *Extra gallops* add a rolling gallop or a stutter roll to most styles.
  - Use your own kick samples, save your own styles, and change single kicks and parts
    afterwards in the editor.
  - The editor opens in its own window. *Simple*: click a part of the song, change its
    kicks, vocals, melody or ending, and hear it right away. *Studio*: a track for every
    sound, tools to draw, cut, stretch and erase notes, song parts you can drag to
    another place, a mixer, and magic buttons that finish the rest for you.
  - Play your own notes on a keyboard in the editor, and one button builds the song
    from them.
- **Cleanify** cleans up a song and makes it sharp. It is made for AI-generated songs
  and safe on any other.
  - It tunes an off-key song, tames harsh vocals, restores soft kicks and attacks, and
    masters it.
  - *Studio mode* first splits the song into stems with an offline AI model (downloaded
    on first use) and repairs each one on its own.
- **Remaster file** runs an audio file through your current sound settings and saves it
  as WAV (24-bit), MP3 or OGG Vorbis.

</details>

<details>
<summary><strong>Microphone effects, soundboard and speech</strong></summary>

- **Voice** makes your microphone sound better in every app: noise suppression, noise
  gate, voice EQ, compressor, ready-made voice presets, a voice changer, mic monitoring,
  and ducking of game or music while someone talks.
- **Text to speech**: type something and the app says it through your microphone
  (Windows, TikTok or offline Piper voices), with pitch, speed and voice changer.
- **Soundboard**: play sounds into your mic with shortcuts, at a safe volume, with an
  effect per sound. Your sounds are kept when you update.

</details>

<details>
<summary><strong>Mixer routing, Discord and OBS</strong></summary>

- **Mixer**: drag apps that are playing sound into the Game / Chat / Media / Aux
  channels. Each channel has its own output device, volume and mute, and a volume per app.
- **Stream mix (OBS)**: set a channel to *LIVE* and its apps are copied into a stream
  output that OBS captures (normally a virtual cable such as VB-CABLE). You keep hearing
  everything as before. Each channel has a **You** slider (what you hear) and a
  **Stream** slider (what viewers hear).
- **Microphone channel**: your real mic as a Mixer channel, so you can send mic and
  music together to a virtual cable and talk with music in Discord.
- **Mic mix**: set a channel to *MIC* and its apps are mixed straight into your real
  microphone. Voice chat and recording apps hear your voice plus the music, and no
  virtual cable is needed.

Step-by-step setup for all of these: **[docs/STREAMING.md](docs/STREAMING.md)**.
VB-CABLE is not bundled; install it yourself from vb-audio.com (donationware).

</details>

<details>
<summary><strong>Presets, shortcuts and Windows 11 repair</strong></summary>

- **A new look and a Home page**: big buttons for the things people do most, 3D icons
  and colour gradients across the app.
- **Presets**: starter presets (Gaming, Music, Movies, Bass Boost, Voice / Podcast),
  your own presets, and automatic presets per app.
- **Shortcuts, backups and updates**: global keyboard shortcuts, a setup wizard,
  diagnostics reports, copies of your settings, and one-click updates.
- **Windows 11 repair** (Devices page → *Repair* / *Repair all outputs*): fixes outputs
  where the effects never load (status stuck at "APO connected, idle", sample rate 0 Hz).

</details>

<details>
<summary><strong>Audio drivers, plug-ins and rendering tools</strong></summary>

- **Windows 11 repair** is also available as `tools\Repair-ViPER4Windows.ps1`. It removes
  effect slots that point at COM classes which are not installed, rewrites missing
  processing-mode lists, re-registers the APO metadata with the audio engine, then
  restarts audio.
- **Mixer** routing uses Windows' per-app default device, the same mechanism as
  *Settings → Sound → Volume mixer*. Settings are kept in
  `%APPDATA%\ViPER4Windows\mixer.json`.
- **Stream mix** copies with per-process loopback capture (Windows 10 2004+), so only
  the apps in LIVE channels reach the stream. Each channel can also have its own output
  (for example its own cable, giving a separate OBS track).
- **Microphone channel** has a level, mute and LIVE switch and its own output. A loop
  guard blocks feeding a cable back into itself. See
  [the guide](docs/STREAMING.md#voice-chat-with-music-the-microphone-channel--vb-cable).
- **Mic mix** is done by a small capture-side plug-in (a separate APO class that runs no
  ViPER effects). There's a level per channel and a Voice slider. It is set up and removed
  from the Mixer page (removal restores the mic's settings). See
  [the guide](docs/STREAMING.md#music-into-your-microphone-mic-mix).
- **`v4w-cli mixer …`** controls the mixer from the command line (assign apps, LIVE/MIC,
  levels, Mic mix setup, status).
- **Voice** noise suppression uses RNNoise.
- **Remaster file** uses `v4w-render.exe`, with a bundled LGPL ffmpeg build fetched by
  `make ffmpeg`.

</details>

## Reference

<details>
<summary><strong>Sound effects and processing</strong></summary>

### All sound effects

ViPER4Windows installs as a Windows Audio Processing Object (APO): it hooks into the
system audio pipeline and applies the ViPER effects in real time to everything you hear.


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

#### Other app features

- Fluent design UI with a system-tray icon
- Per-device profiles with automatic switching on output change
- Cross-platform preset format shared with ViPER4Android and ViPER4Mac
- Preset, DDC, convolver kernel, EQ, and Dynamic System import/export
- Command-line interface (`v4w-cli`)
- Optional start-at-boot
- In-app driver status and per-endpoint APO registration

</details>

<details>
<summary><strong>Build from source</strong></summary>

### Building from source

You need Visual Studio 2022 or later with the C++ desktop workload, Flutter 3.47+ and
Inno Setup 6. Ensure `MSBuild`, `flutter`, and `ISCC` are on your PATH, then:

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

</details>

<details>
<summary><strong>Import and export presets</strong></summary>

### Presets and Profiles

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

</details>

<details>
<summary><strong>Command-line interface (v4w-cli)</strong></summary>

### Command-line interface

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

</details>

<details>
<summary><strong>Per-device profiles</strong></summary>

### Per-Device Profiles

Each audio output device keeps its **own** full effect profile. When you switch outputs, the app
automatically loads the incoming device's profile, so your speakers and each pair of headphones
remember their own tuning.

#### How a device is identified

The active output is detected from the Windows Core Audio API (the default render endpoint), and
each device is keyed by its endpoint ID. The device's form factor (from its Windows properties)
determines whether it is treated as **headphone** or **speaker**.

#### When profiles are saved and loaded

- **On app background / close-to-tray / quit**: the current settings are saved to the active device's profile.
- **First time a device is seen**: a profile is created automatically from the current settings.

#### Managing profiles

Open the **Devices** page (or use `v4w-cli device ...`) to manage saved profiles: view the current
device, list known devices, or delete a device's saved settings.

</details>

<details>
<summary><strong>Uninstall and remove settings</strong></summary>

### Uninstall

Run the uninstaller from Add/Remove Programs. It removes all APO registrations, restores the
original audio endpoint effect chains and `DisableProtectedAudioDG` value, deletes the start-at-boot
shortcut, and cleans up registry entries.

The data folder in `%APPDATA%\ViPER4Windows\` is not removed automatically; delete it manually if
you want to clear your presets and profiles.

If you chose "Add v4w-cli to PATH" during installation, it is left in the system `Path` after uninstall,
remove it manually from System Properties > Environment Variables if you want to clear it.

</details>

## Using these tools in your own work

The tools made for this edition are **Zaagify, Cleanify, Voice, Mixer, Soundboard,
Text to speech, the Windows 11 fix and the new look**. They were created by, and remain
owned by, [projecthuman1](https://github.com/projecthuman1).

You are free to use them however you like:

- Use them, change them, and build your own software or products on top of them.
- Use them commercially. You may sell what you make, with no fee and no need to ask.
- There are no other restrictions.

The one thing that does not change is ownership: the original code of these tools stays
the work and property of projecthuman1, and may not be presented as someone else's
original work. A credit is appreciated, but not required.

This applies only to the parts written for this edition. ViPER4Windows itself, ViPERDSP
and the bundled third-party components (such as FFmpeg and ONNX Runtime) belong to their
own authors and keep their own terms.

## Credits

- **Projecthuman1 Edition** by [projecthuman1](https://github.com/projecthuman1): Zaagify, Cleanify, Voice, Mixer, Soundboard, Text to speech, the Windows 11 fix and the new look
- **ViPER4Android** by Zhuhang and ViPER520
- **ViPERDSP** reverse engineering by Martmists, Iscle, and likelikeslike ([ViPERDSP](https://github.com/likelikeslike/ViPERDSP))

---

<p align="center">All features are free. <a href="https://ko-fi.com/projectandbunny">Support development on Ko-fi</a> &nbsp; · &nbsp; <a href="#top">Back to top ↑</a></p>
