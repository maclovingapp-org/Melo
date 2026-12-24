# Licenses and Acknowledgements

© 2026 Macloving, a Space Cherries LLC product. All rights reserved.
Space Cherries LLC, 5242 Elbetee Lane, Alexandria, VA 22312, USA (https://www.spacecherries.com).

## Third-Party Software

### FFmpeg
Melo statically links an LGPL-configured audio-only build of FFmpeg 7.1.6 (`libavformat`, `libavcodec`, `libswresample`, `libavutil`, built without `--enable-gpl` or `--enable-nonfree`) licensed under the GNU Lesser General Public License (LGPL) version 2.1 or later.
- Source: https://ffmpeg.org/releases/ffmpeg-7.1.6.tar.xz
- Build script: `Scripts/build_ffmpeg.sh`
- License: https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html

### Sparkle
Melo uses Sparkle 2 for software updates, licensed under the MIT License.
- Source: https://github.com/sparkle-project/Sparkle
