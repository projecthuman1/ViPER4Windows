# Streaming your audio to OBS (Stream mix)

The Mixer can send your channels (Game, Chat, Media, Aux) to OBS or any other
streaming or recording app, separately from what you hear. Each channel has two
sliders:

| Slider | What it changes |
|--------|-----------------|
| 🎧 **You** | What *you* hear in your headset/speakers. Muting it (headset icon) mutes it only for you. |
| 📡 **Stream** | How loud that channel is on stream. Not affected by the **You** slider. |

**LIVE** turns a channel on or off for the stream. Your own listening doesn't change.

## 1. Install a virtual cable (one time)

Windows only lets signed drivers create audio devices, so ViPER4Windows uses
a virtual audio cable as the "pipe" to OBS. Any virtual cable works. These steps use
the free **VB-CABLE** by VB-Audio:

1. Download **VB-CABLE Driver Pack** from <https://vb-audio.com/Cable/>.
2. Unzip it, right-click **`VBCABLE_Setup_x64.exe` → Run as administrator** and
   click **Install Driver**. Reboot if the new devices don't show up.
3. **Important:** the installer often makes the cable your default playback
   device, and you then hear nothing. Open
   *Settings → System → Sound* and set your headset/speakers back as the
   **Output** device, and your real microphone back as the **Input** device.
   Check *Sound control panel → Communications* too.

You now have two new devices:

- **CABLE Input**: an *output*. ViPER4Windows plays the stream mix into it.
- **CABLE Output**: an *input*. OBS records from it.

> Never pick *CABLE Input* as your Windows default output or as a channel's own
> output. Audio sent there goes only to the stream, and you won't hear it.

For separate OBS tracks per channel (for example game and chat on their own
tracks), install more cables. VB-Audio's *VB-CABLE A+B / C+D* are donationware.

## 2. Set up the Mixer

1. Open **Mixer** in ViPER4Windows.
2. Drag the apps that make sound into channels, for example your game into
   **Game** and Discord into **Chat**.
3. In the **Stream mix** bar: switch it **on** and set **Output** to
   **CABLE Input (VB-Audio Virtual Cable)**.
4. Click **LIVE** on every channel that should be on stream. Use the
   **Stream** slider to balance it for viewers and the **You** slider for yourself.
5. The status line shows e.g. *"3 app stream(s) live"*.

Optional: pick a different output in a channel's **→ Stream mix** box to send
that channel to its own cable (its own OBS track).

## 3. Add it to OBS

1. *Sources → + → **Audio Input Capture***.
2. Device: **CABLE Output (VB-Audio Virtual Cable)**.
3. If you were capturing *Desktop Audio* before, disable it in
   *Settings → Audio*. Otherwise viewers hear everything twice.

## Voice chat with music: the Microphone channel + VB-CABLE

The **Microphone** column in the Mixer turns your real mic into a channel you
can send anywhere, like the app channels. The simplest way to talk *and* play
music in Discord (or any voice app):

1. Mixer → **Microphone**: choose your **real** microphone (e.g. *HyperX Cloud
   III*), not "CABLE Output". Set its **Level**.
2. Turn on **Stream mix** and set its **Output** to **CABLE Input**. You can also
   pick *CABLE Input* in the Microphone channel's own output box.
3. Click **LIVE** on the Microphone channel and on the channel with your music
   (e.g. **Media**, with Spotify / your browser in it). Balance them with the
   Microphone **Level** and the Media **Stream** slider.
4. In Discord (*Settings → Voice & Video → Input Device*) choose
   **CABLE Output (VB-Audio Virtual Cable)**. Others now hear your voice and the
   music. You still hear the music normally on your headset.

Notes:

- Keep your **real** mic as the Windows default input if other apps should use
  it directly. Only the voice app needs *CABLE Output*.
- If you pick "CABLE Output" as the Microphone channel's device while it sends
  to "CABLE Input", the Mixer blocks it. That would feed the cable back into
  itself.
- Discord's noise suppression can still remove music. Turn *Noise Suppression*
  off if the music cuts out.
- The same cable can feed OBS. If you want OBS and Discord to get different
  mixes, use a second cable (VB-Audio *A+B*) and give channels their own
  outputs.
- Command line: `v4w-cli mixer micin device hyperx`, `v4w-cli mixer micin out
  cable input`, `v4w-cli mixer micin live on`, `v4w-cli mixer micin level 120`,
  `v4w-cli mixer stream on`.

## Music into your microphone (Mic mix)

*Alternative without a virtual cable (advanced).* If it doesn't work with your
voice app, use the Microphone channel + VB-CABLE above instead.

Mic mix plays channels into **your normal microphone**, so Discord, games, OBS
and anything else that uses the mic hear your voice *and* the music. No virtual
cable and no changing the mic in each app.

1. In **Mixer → Mic mix**, pick your microphone (the default one is marked).
2. Click **Set up on this mic**. Windows audio restarts for a second. This adds
   a small mixing plug-in to that microphone and turns on its "audio
   enhancements", which plug-ins need. ViPER's sound effects are **not** applied
   to your voice.
3. Switch **Mic mix** on.
4. Put the music app (Spotify, a browser, …) into a channel, e.g. **Media**, and
   click **MIC** on that channel. The **Mic** slider sets how loud the music is
   for the people listening. The **Voice** slider in the Mic mix bar sets your
   own voice level.
5. The status says *"Mixing into the mic now"* while an app is using the mic.

Tips:

- **Discord:** turn off *Noise Suppression* (Krisp) and *Echo Cancellation* in
  Voice & Video settings, or they may filter the music out. With *Voice
  Activity*, music only gets through while the mic is "open"; disable automatic
  sensitivity or lower the threshold.
- Apps that already had the mic open when you clicked *Set up* may need to
  rejoin the call or re-select the mic once.
- Your own **You** slider doesn't change what goes into the mic, and the music
  level in the mic doesn't change what you hear.
- **Remove from mic** (same button) puts the microphone's settings back exactly as
  they were. Uninstalling ViPER4Windows does this too.

Command line: `v4w-cli mixer micmix install|on|off|remove`, `v4w-cli mixer mic
media on`, `v4w-cli mixer micvol media 40`, `v4w-cli mixer voice 100`,
`v4w-cli mixer status`.

## Notes

- Only apps placed in a **LIVE** channel are streamed. Apps left in *Default* are not.
- The stream copy is taken per app (Windows 10 version 2004 or newer) and adds
  about 40–60 ms of delay.
- ViPER4Windows effects (EQ, bass, etc.) apply to what you hear on the device
  where ViPER is registered, not to the stream copy.
- Muting a LIVE channel for yourself turns its volume down to −80 dB rather
  than a hard mute. That's inaudible for you, and the stream engine boosts it back
  so viewers still hear it.

## About VB-CABLE

VB-CABLE is © Vincent Burel / VB-Audio (<https://www.vb-cable.com>) and is
**donationware**: if you use it, consider supporting the author. It is **not**
included in this repository or in the ViPER4Windows installer. Its license
doesn't allow building it into another program's installer without the author's
agreement, so install it separately from the official site. Licensing details:
<https://vb-audio.com/Services/licensing.htm>.
