# Changelog

## [1.5.1] - 2026-12-24

- The audio engine has its latest security fixes, and code for formats Melo doesn't play is gone.
- Cover art can no longer crash Melo.
- Your collections are kept if their file can't be read.
- MIDI files play from their first note.
- Melo lets your sound device rest when nothing plays, and long lists take less work to draw.

## [1.5.0] - 2026-12-23

- The display at the top is another 25% taller, with larger artwork, title and time. The window is a little taller to make room.
- New Settings window (⌘,), which used to be empty. It covers the window, time display, updates, sound, queue and default player.
- New "Open All with Melo" button in Settings makes Melo the default app for the files it plays. You can also pick only audio or only video files, and go back to your previous apps.
- Fixed: Play did nothing after the queue had finished.
- Fixed: with Shuffle and Repeat All, the last track of a round played twice in a row. Play Next now also works while shuffling.
- Fixed: the arrow keys and Forward Delete did nothing in the player window.
- Fixed: a missing file in the queue stopped playback instead of being skipped.
- Fixed: undoing a removed track made the music jump back.
- Fixed: tracks on a disconnected drive were removed from the queue.
- Fixed: changing headphones or speakers could restart the track, and Melo stopped following the system output after you had picked a device.
- Fixed: a change made just before quitting could be lost, and dropped files could land in the wrong order.

## [1.4.0] - 2026-12-23

- The display at the top is 25% taller, with larger artwork and text.
- The display is now lit by the music: layers of soft blue-white light swell with the sound and settle to a low glow when you pause. This replaces the L/R meters and the coloured gradient.

## [1.3.2] - 2026-12-19

- New app icon: a white turntable with a black record and Melo's green label.

## [1.3.1] - 2026-12-19

- Bigger play, previous, next and surrounding keys, and a brighter green for playback.
- Buttons show a short label when the pointer rests on them.
- The Scroll to Playing Track button appears only when the queue is longer than the window. `⌘L` always works.

## [1.3.0] - 2026-12-19

- New look modelled on a hardware recorder, at the same compact window size: graphite body, backlit display tinted by the album art, a green play key, and red accents in place of orange.
- The scrub bar is now a waveform of the whole track. Click or drag it to seek. MIDI files show a flat line.
- Added L/R level meters, and shuffle and repeat keys on the main window.
- Track info now opens for tracks without artwork too.
- Equalizer bands show half-decibel values instead of rounding them.
- Fixed the window resizing past its intended 320-480 pt width.

## [1.2.0] - 2026-12-16

- Native General MIDI playback (`.mid`, `.midi`, `.kar`, `.rmi`, `.smf`) powered by macOS `DLSSynth`, routed directly through Melo's 10-band parametric equalizer and live 3-band audio-reactive meter.
- Added 50+ missing audio, hi-res, broadcast, speech, and game formats already supported by FFmpeg, including W64, RF64, BWF, WSD, OSQ, RKA, QOA, Bonk, VOC, IRCAM, 3GP/3G2, DTS-HD, E-AC3/AC-4, SBC, aptX/aptX HD, G.722/G.726/G.729, iLBC, DSS, TwinVQ, xWMA, BRSTM/BFSTM, HCA, VAG, and FSB.
- Added XSPF, ASX, WPL, and CUE playlist import support alongside M3U, M3U8, and PLS.
- Updated Finder "Open With" file associations and friendly lossless/codec badges.

## [1.1.0] - 2026-12-03

- Redesigned 10-band parametric Equalizer with a live animated cubic-spline frequency curve, `+12 / 0 / -12` dB scale, Force Touch / Trackpad `0 dB` haptic detents, and double-click band and preamp reset.
- Real-time 3-band audio-reactive metering in `AudioEngine` driving the active track indicator bars and subtle header luminance breath.
- Album art jewel thumbnail in the Now Playing deck with a clickable Cover & Audio Inspector popover, CoreImage pre-blurred ambient header backdrop, and adaptive tinting.
- Unified single-row navigation bar with an expanding segmented pill (`Queue`, `Collections`, `EQ`) and contextual controls, freeing vertical space for more visible tracks and fixing the EQ preset double chevron.
- Native macOS dark vibrancy backdrop, window-focus awareness, scroll-edge fade masks, gliding active track highlight, and inline codec badges on hover.
- Undoable queue clearing and track removal via an inline Undo toast and `⌘Z`, plus `↑`/`↓` arrow-key queue navigation, Reduce Motion support, and VoiceOver labels/actions.
- Fixed square album art overflowing the header/collection banner and ensured smooth click-and-drag window movement across the header, transport, and navigation bars.

## [1.0.0] - 2026-12-02

- First release of Melo, a fast, compact native macOS music player.
- Plays virtually every audio format out of the box, including MP3, mp3PRO, WMA (Standard, Pro, Lossless, Voice), FLAC, ALAC, AAC, OGG Vorbis, Opus, WebM, APE, WavPack, DSD (DSF/DFF), Musepack, WAV, AIFF, and audio tracks from video containers.
- Compact dark floating player with live technical readout, high-contrast active track row, drag-and-drop playlists, saved Collections, M3U/M3U8/PLS import and export, and a 10-band parametric equalizer.
- Collapsible Mini-Player mode, audio output device switching, macOS Media Keys and Control Center Now Playing integration.
