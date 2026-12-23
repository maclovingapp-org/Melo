#ifndef MeloFFmpegBridge_h
#define MeloFFmpegBridge_h

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MeloAudioMetadata {
    char title[512];
    char artist[512];
    char album[512];
    char codec_name[64];
    char container_name[64];
    char channel_layout[64];
    double duration_seconds;
    int64_t bitrate_bps;
    int32_t sample_rate;
    int32_t bit_depth;      // 0 for lossy codecs without fixed bit depth
    int32_t channels;
    bool is_lossless;
    bool is_mp3pro;
    bool has_artwork;
} MeloAudioMetadata;

typedef struct MeloArtwork {
    uint8_t * _Nullable data;
    size_t size;
} MeloArtwork;

typedef struct MeloDecoder MeloDecoder;

/// Initialize FFmpeg logging once (silences noisy stderr logs).
void melo_ffmpeg_init(void);

/// Returns true if the given FFmpeg decoder name is compiled into Melo.
bool melo_has_decoder(const char * _Nonnull codec_name);

/// Fast metadata probe without decoding the full audio stream.
/// Returns true on success (valid audio stream found).
bool melo_probe_file(const char * _Nonnull path, MeloAudioMetadata * _Nonnull out_meta);

/// Extract embedded album art (JPEG/PNG) if present.
/// Caller must free with melo_artwork_free().
bool melo_extract_artwork(const char * _Nonnull path, MeloArtwork * _Nonnull out_artwork);
void melo_artwork_free(MeloArtwork * _Nonnull artwork);

/// Open an audio file for streaming PCM decoding.
/// Decodes and resamples cleanly into planar Float32 stereo at `target_sample_rate`.
/// Returns NULL on failure.
MeloDecoder * _Nullable melo_decoder_open(const char * _Nonnull path,
                                          int32_t target_sample_rate,
                                          char * _Nullable err_buf,
                                          size_t err_buf_size);

/// Close and free all FFmpeg resources held by the decoder.
void melo_decoder_close(MeloDecoder * _Nullable dec);

/// Read up to `max_frames` of planar Float32 stereo PCM into `out_left` and `out_right`.
/// Returns:
///   > 0 : number of audio frames written
///     0 : clean EOF reached
///   < 0 : unrecoverable decode error
int32_t melo_decoder_read_planar_f32(MeloDecoder * _Nonnull dec,
                                     float * _Nonnull out_left,
                                     float * _Nonnull out_right,
                                     int32_t max_frames);

/// Seek to `seconds` (clamped to [0, duration]).
/// Flushes codec and resampler buffers cleanly.
/// Returns actual landed timestamp in seconds via `out_actual_seconds` (if non-NULL).
bool melo_decoder_seek(MeloDecoder * _Nonnull dec,
                       double seconds,
                       double * _Nullable out_actual_seconds);

/// Returns total duration of the opened stream in seconds.
double melo_decoder_duration(const MeloDecoder * _Nonnull dec);

#ifdef __cplusplus
}
#endif

#endif /* MeloFFmpegBridge_h */
