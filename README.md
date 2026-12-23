<p align="center">
  <a href="https://macloving.app/apps/melo"><img src="docs/icon.png" width="128" height="128" alt="Melo app icon"></a>
</p>

<h1 align="center">Melo for Mac</h1>

<p align="center"><strong>A fast, compact native macOS music player that plays virtually every audio format out of the box.</strong></p>

<p align="center">
  <img alt="macOS: 14+" src="https://img.shields.io/badge/macOS-14%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/melo"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/melo">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Play MP3, FLAC, ALAC, WMA, OGG, Opus, APE, DSD, and more in a compact dark floating player with playlists, Collections, and a 10-band EQ.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Melo is a fast, lightweight native macOS music player built for local audio libraries. Drop in files or entire folders and listen immediately without importing into a bloated library or converting formats first.

Backed by CoreAudio and statically linked FFmpeg, Melo plays virtually every audio format out of the box, including MP3, mp3PRO, WMA, FLAC, ALAC, AAC, OGG Vorbis, Opus, WebM, APE, WavPack, DSD (DSF/DFF), Musepack, WAV, AIFF, and audio tracks from video containers. It shows live codec, bitrate, bit depth, sample rate, and channel readouts.

Stay focused with a compact dark floating player and collapsible Mini-Player mode, shape your sound with a 10-band parametric equalizer, organize saved Collections, import or export M3U/M3U8/PLS playlists, switch CoreAudio output devices on the fly, and control playback with macOS Media Keys and Control Center.

Use it to:

- Play lossless FLAC, ALAC, APE, WavPack, and DSD files on macOS without converting them.
- Drop folders of MP3, WMA, OGG, or Opus files straight into a clean, instant queue.
- Keep a compact floating player or Mini-Player tucked at the edge of your screen while working.
- Tune playback in real time with a 10-band parametric equalizer and built-in presets.
- Organize favorite albums and queues into saved Collections and export M3U8 or PLS playlists.

## Features

- **Universal format playback:** Plays MP3, mp3PRO, WMA (Standard, Pro, Lossless, Voice), FLAC, ALAC, AAC, OGG Vorbis, Opus, WebM, APE, WavPack, DSD (DSF/DFF), Musepack, WAV, AIFF, and audio tracks from video containers.
- **Compact dark floating player:** Frameless dark charcoal deck with blurred album-art header tint, live technical readout, marquee titles, glowing scrub bar, and a high-contrast active track row.
- **Collapsible Mini-Player:** Toggle Mini-Player mode with ⌘M to keep album art, technical specs, and transport controls always within reach.
- **Playlists and saved Collections:** Drag and drop files or folders, reorder tracks, filter with inline search (⌘F), save Collections with album-art banners, and import or export M3U, M3U8, and PLS playlists.
- **10-band parametric equalizer:** Real-time 10-band EQ with preamp and built-in presets powered by AVAudioUnitEQ.
- **Native macOS integration:** Supports macOS Media Keys, Control Center and Lock Screen Now Playing, live CoreAudio output device switching, scroll-wheel volume control, and Finder Open With.

## Install

1. [Download Melo](https://macloving.app/download/melo) from macloving.app.
2. Open the disk image and drag Melo to Applications.
3. Open it. Melo checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 14 or later
- A Mac with Apple silicon
- No account or external codecs required.

## Privacy

- **Network:** Melo connects only to Macloving's update feed to check for new versions. No analytics or tracking.
- **Your data:** Your music files, playlists, and saved Collections stay on your Mac. Melo has no account and never uploads audio or listening history.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Which audio formats does Melo support?

Melo plays MP3, mp3PRO, WMA (Standard, Pro, Lossless, Voice), FLAC, ALAC, AAC, OGG Vorbis, Opus, WebM, APE, WavPack, DSD (DSF/DFF), Musepack, TTA, TAK, AC3/E-AC3, DTS, WAV, AIFF, CAF, and audio tracks from video containers.

### Does Melo copy my music into a separate library?

No. Melo plays your audio files directly where they live on disk, so you can drag in files or folders and start listening immediately.

### Can I import and export playlists?

Yes. Melo supports importing and exporting M3U, M3U8, and PLS playlists, as well as saving queues as Collections inside the app.

### Does Melo require an account or send listening data?

No. Everything stays local on your Mac; Melo only connects to Macloving's update feed to check for app updates.

## Build from source

You need Xcode 27 or later. The first step builds FFmpeg, which takes a few minutes.

```bash
git clone https://github.com/maclovingapp-org/Melo.git
cd Melo
./Scripts/build_ffmpeg.sh
open Melo.xcodeproj
```

Pick the **Melo** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/Melo/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [Keyclack](https://github.com/maclovingapp-org/Keyclack): Hear the sound of a mechanical keyboard as you type, on the keyboard you already have.
- [MIDI Maker AI](https://macloving.app/apps/midimaker): Turn a recording into MIDI you can edit.
- [MIDI Studio](https://github.com/maclovingapp-org/MIDIStudio): Write, edit and export MIDI songs.
- [Murmura](https://github.com/maclovingapp-org/Murmura): Mix rain, wind, a café, a fire, waves and coloured noise into the room you work best in.

See [all apps](https://macloving.app/apps).

## License

Melo is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Melo names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
