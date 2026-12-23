# Working on Melo

## Features

- **Universal Audio & MIDI Format Support**: Native General MIDI (`.mid`, `.midi`, `.kar`, `.rmi`, `.smf`) via macOS `DLSSynth`, plus MP3, mp3PRO, WMA (Standard, Pro, Lossless, Voice, xWMA), FLAC, ALAC, AAC/HE-AAC, OGG Vorbis, Opus, WebM/Matroska, APE, WavPack, DSD (`.dsf`/`.dff`/`.wsd`), Musepack, TTA, TAK, OSQ, RKA, AC3/E-AC3/AC-4, DTS/DTS-HD, WAV/W64/RF64/BWF, AIFF, CAF, 3GP/3G2, SBC/aptX, speech codecs (AMR, G.722/G.726/G.729, iLBC, DSS), game audio (BRSTM/BFSTM, HCA, VAG, FSB), and audio tracks from video containers.
- **Compact Dark Floating Player**: Frameless hardware-style deck with a display lit by a live spectrum of the music, an elapsed counter, a seekable waveform of the whole track, glass transport keys, and collapsible Mini-Player mode (`⌘M`).
- **Playlists & Collections**: Drag-and-drop files and folders, drag-to-reorder tracks, inline search (`⌘F`), saved Collections with blurred album-art banners, and M3U/M3U8/PLS/XSPF/ASX/WPL/CUE import & M3U8/PLS export.
- **10-Band Parametric Equalizer**: Built-in presets, preamp, and live real-time DSP via `AVAudioUnitEQ`.
- **Native macOS Integration**: Media keys, Control Center & Lock Screen Now Playing, live CoreAudio output device switching, scroll-wheel volume control, and Finder "Open With Melo".

## Building from Source

```bash
./Scripts/build_app.sh
```
