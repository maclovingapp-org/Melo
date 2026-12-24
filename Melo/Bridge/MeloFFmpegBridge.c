#include "MeloFFmpegBridge.h"

#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libswresample/swresample.h>
#include <libavutil/avutil.h>
#include <libavutil/opt.h>
#include <libavutil/dict.h>
#include <libavutil/channel_layout.h>

#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>
#include <math.h>
#include <ctype.h>

static void safe_copy_str(char *dst, size_t dst_size, const char *src) {
    if (!dst || dst_size == 0) return;
    if (!src) {
        dst[0] = '\0';
        return;
    }
    size_t len = strlen(src);
    if (len >= dst_size) len = dst_size - 1;
    memcpy(dst, src, len);
    dst[len] = '\0';
}

static bool contains_case_insensitive(const char *haystack, const char *needle) {
    if (!haystack || !needle || !*needle) return false;
    size_t nlen = strlen(needle);
    for (const char *p = haystack; *p; p++) {
        size_t i = 0;
        while (i < nlen && p[i] && tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nlen) return true;
    }
    return false;
}

static bool has_mp3pro_signature(const uint8_t *buf, int size) {
    if (!buf || size < 6) return false;
    for (int i = 0; i <= size - 6; i++) {
        if (memcmp(buf + i, "MP3PRO", 6) == 0 || memcmp(buf + i, "mp3PRO", 6) == 0) {
            return true;
        }
    }
    return false;
}

/// The length in seconds, or 0 when the file names an impossible one (over three years).
static double sane_duration(double seconds) {
    return (isfinite(seconds) && seconds > 0.0 && seconds < 1e8) ? seconds : 0.0;
}

static const char *lookup_tag(AVFormatContext *fmt, AVStream *stream, const char *key) {
    AVDictionaryEntry *entry = NULL;
    if (fmt && fmt->metadata) {
        entry = av_dict_get(fmt->metadata, key, NULL, 0);
        if (entry && entry->value && entry->value[0] != '\0') return entry->value;
    }
    if (stream && stream->metadata) {
        entry = av_dict_get(stream->metadata, key, NULL, 0);
        if (entry && entry->value && entry->value[0] != '\0') return entry->value;
    }
    return NULL;
}

static void format_channel_layout(int channels, char *out, size_t out_size) {
    switch (channels) {
        case 1: safe_copy_str(out, out_size, "Mono"); break;
        case 2: safe_copy_str(out, out_size, "Stereo"); break;
        case 3: safe_copy_str(out, out_size, "2.1"); break;
        case 4: safe_copy_str(out, out_size, "Quad"); break;
        case 6: safe_copy_str(out, out_size, "5.1"); break;
        case 8: safe_copy_str(out, out_size, "7.1"); break;
        default:
            snprintf(out, out_size, "%d ch", channels > 0 ? channels : 2);
            break;
    }
}

static bool is_lossless_codec(enum AVCodecID id) {
    switch (id) {
        case AV_CODEC_ID_FLAC:
        case AV_CODEC_ID_ALAC:
        case AV_CODEC_ID_APE:
        case AV_CODEC_ID_WAVPACK:
        case AV_CODEC_ID_TTA:
        case AV_CODEC_ID_TAK:
        case AV_CODEC_ID_SHORTEN:
        case AV_CODEC_ID_WMALOSSLESS:
        case AV_CODEC_ID_MLP:
        case AV_CODEC_ID_TRUEHD:
        case AV_CODEC_ID_OSQ:
        case AV_CODEC_ID_RKA:
        case AV_CODEC_ID_RALF:
        case AV_CODEC_ID_MP4ALS:
        case AV_CODEC_ID_WAVARC:
        case AV_CODEC_ID_DST:
        case AV_CODEC_ID_BONK:
        case AV_CODEC_ID_DSD_LSBF:
        case AV_CODEC_ID_DSD_MSBF:
        case AV_CODEC_ID_DSD_LSBF_PLANAR:
        case AV_CODEC_ID_DSD_MSBF_PLANAR:
            return true;
        default:
            if (id >= AV_CODEC_ID_FIRST_AUDIO && id < AV_CODEC_ID_ADPCM_IMA_QT) {
                return true; // All raw PCM codecs
            }
            return false;
    }
}

static void resolve_friendly_codec_name(enum AVCodecID codec_id,
                                        const char *fmt_name,
                                        const char *path,
                                        bool is_mp3pro,
                                        char *out,
                                        size_t out_size) {
    // Check WebM container first to match VOX's crisp "WebM" badge when playing WebM audio
    bool is_webm = (fmt_name && contains_case_insensitive(fmt_name, "webm")) ||
                   (path && contains_case_insensitive(path, ".webm"));

    switch (codec_id) {
        case AV_CODEC_ID_FLAC:         safe_copy_str(out, out_size, "FLAC"); return;
        case AV_CODEC_ID_ALAC:         safe_copy_str(out, out_size, "ALAC"); return;
        case AV_CODEC_ID_MP3:          safe_copy_str(out, out_size, is_mp3pro ? "mp3PRO" : "MP3"); return;
        case AV_CODEC_ID_MP2:          safe_copy_str(out, out_size, "MP2"); return;
        case AV_CODEC_ID_MP1:          safe_copy_str(out, out_size, "MP1"); return;
        case AV_CODEC_ID_WMAV1:
        case AV_CODEC_ID_WMAV2:        safe_copy_str(out, out_size, "WMA"); return;
        case AV_CODEC_ID_WMAPRO:       safe_copy_str(out, out_size, "WMA Pro"); return;
        case AV_CODEC_ID_WMALOSSLESS:  safe_copy_str(out, out_size, "WMA Lossless"); return;
        case AV_CODEC_ID_WMAVOICE:     safe_copy_str(out, out_size, "WMA Voice"); return;
        case AV_CODEC_ID_AAC:
        case AV_CODEC_ID_AAC_LATM:     safe_copy_str(out, out_size, "AAC"); return;
        case AV_CODEC_ID_OPUS:         safe_copy_str(out, out_size, is_webm ? "WebM" : "Opus"); return;
        case AV_CODEC_ID_VORBIS:       safe_copy_str(out, out_size, is_webm ? "WebM" : "OGG"); return;
        case AV_CODEC_ID_APE:          safe_copy_str(out, out_size, "APE"); return;
        case AV_CODEC_ID_WAVPACK:      safe_copy_str(out, out_size, "WavPack"); return;
        case AV_CODEC_ID_TTA:          safe_copy_str(out, out_size, "TTA"); return;
        case AV_CODEC_ID_TAK:          safe_copy_str(out, out_size, "TAK"); return;
        case AV_CODEC_ID_SHORTEN:      safe_copy_str(out, out_size, "SHN"); return;
        case AV_CODEC_ID_MUSEPACK7:
        case AV_CODEC_ID_MUSEPACK8:    safe_copy_str(out, out_size, "MPC"); return;
        case AV_CODEC_ID_DSD_LSBF:
        case AV_CODEC_ID_DSD_MSBF:
        case AV_CODEC_ID_DSD_LSBF_PLANAR:
        case AV_CODEC_ID_DSD_MSBF_PLANAR:
                                       safe_copy_str(out, out_size, "DSD"); return;
        case AV_CODEC_ID_AC3:          safe_copy_str(out, out_size, "AC3"); return;
        case AV_CODEC_ID_EAC3:         safe_copy_str(out, out_size, "E-AC3"); return;
        case AV_CODEC_ID_DTS:          safe_copy_str(out, out_size, "DTS"); return;
        case AV_CODEC_ID_TRUEHD:       safe_copy_str(out, out_size, "TrueHD"); return;
        case AV_CODEC_ID_MLP:          safe_copy_str(out, out_size, "MLP"); return;
        case AV_CODEC_ID_SPEEX:        safe_copy_str(out, out_size, "Speex"); return;
        case AV_CODEC_ID_AMR_NB:
        case AV_CODEC_ID_AMR_WB:       safe_copy_str(out, out_size, "AMR"); return;
        case AV_CODEC_ID_ATRAC1:
        case AV_CODEC_ID_ATRAC3:
        case AV_CODEC_ID_ATRAC3P:
        case AV_CODEC_ID_ATRAC9:       safe_copy_str(out, out_size, "ATRAC"); return;
        case AV_CODEC_ID_OSQ:          safe_copy_str(out, out_size, "OSQ"); return;
        case AV_CODEC_ID_RKA:          safe_copy_str(out, out_size, "RKA"); return;
        case AV_CODEC_ID_RALF:         safe_copy_str(out, out_size, "RALF"); return;
        case AV_CODEC_ID_MP4ALS:       safe_copy_str(out, out_size, "ALS"); return;
        case AV_CODEC_ID_WAVARC:       safe_copy_str(out, out_size, "WavArc"); return;
        case AV_CODEC_ID_DST:          safe_copy_str(out, out_size, "DST"); return;
        case AV_CODEC_ID_BONK:         safe_copy_str(out, out_size, "Bonk"); return;
        case AV_CODEC_ID_QOA:          safe_copy_str(out, out_size, "QOA"); return;
        case AV_CODEC_ID_SBC:          safe_copy_str(out, out_size, "SBC"); return;
        case AV_CODEC_ID_APTX:         safe_copy_str(out, out_size, "aptX"); return;
        case AV_CODEC_ID_APTX_HD:      safe_copy_str(out, out_size, "aptX HD"); return;
        case AV_CODEC_ID_HCA:          safe_copy_str(out, out_size, "HCA"); return;
        case AV_CODEC_ID_DSS_SP:       safe_copy_str(out, out_size, "DSS"); return;
        case AV_CODEC_ID_ILBC:         safe_copy_str(out, out_size, "iLBC"); return;
        case AV_CODEC_ID_TWINVQ:       safe_copy_str(out, out_size, "TwinVQ"); return;
        case AV_CODEC_ID_RA_144:
        case AV_CODEC_ID_RA_288:
        case AV_CODEC_ID_COOK:
        case AV_CODEC_ID_SIPR:         safe_copy_str(out, out_size, "RealAudio"); return;
        case AV_CODEC_ID_ADPCM_G722:   safe_copy_str(out, out_size, "G.722"); return;
        case AV_CODEC_ID_ADPCM_G726:
        case AV_CODEC_ID_ADPCM_G726LE: safe_copy_str(out, out_size, "G.726"); return;
        case AV_CODEC_ID_G723_1:       safe_copy_str(out, out_size, "G.723"); return;
        case AV_CODEC_ID_G729:         safe_copy_str(out, out_size, "G.729"); return;
        default:
            if (codec_id >= AV_CODEC_ID_FIRST_AUDIO && codec_id < AV_CODEC_ID_ADPCM_IMA_QT) {
                if (fmt_name && contains_case_insensitive(fmt_name, "aiff")) {
                    safe_copy_str(out, out_size, "AIFF");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "caf")) {
                    safe_copy_str(out, out_size, "CAF");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "w64")) {
                    safe_copy_str(out, out_size, "W64");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "au")) {
                    safe_copy_str(out, out_size, "AU");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "voc")) {
                    safe_copy_str(out, out_size, "VOC");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "ircam")) {
                    safe_copy_str(out, out_size, "IRCAM");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "iff")) {
                    safe_copy_str(out, out_size, "IFF");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "sox")) {
                    safe_copy_str(out, out_size, "SoX");
                } else if (fmt_name && contains_case_insensitive(fmt_name, "nist")) {
                    safe_copy_str(out, out_size, "SPHERE");
                } else {
                    safe_copy_str(out, out_size, "WAV");
                }
                return;
            }
            {
                const AVCodecDescriptor *desc = avcodec_descriptor_get(codec_id);
                if (desc && desc->name) {
                    char upper[64];
                    size_t i = 0;
                    for (; desc->name[i] && i < sizeof(upper) - 1; i++) {
                        upper[i] = (char)toupper((unsigned char)desc->name[i]);
                    }
                    upper[i] = '\0';
                    safe_copy_str(out, out_size, upper);
                } else {
                    safe_copy_str(out, out_size, "AUDIO");
                }
            }
    }
}

void melo_ffmpeg_init(void) {
    av_log_set_level(AV_LOG_QUIET);
}

bool melo_has_decoder(const char *codec_name) {
    if (!codec_name) return false;
    return avcodec_find_decoder_by_name(codec_name) != NULL;
}

/// Opens a local file and finds its streams. Returns 0, or an FFmpeg error with `*fmt` NULL.
static int open_local_file(AVFormatContext **fmt, const char *path) {
    *fmt = NULL;
    // Only files on this Mac, whatever the path looks like and whatever the file points to.
    size_t size = strlen(path) + sizeof("file:");
    char *url = (char *)malloc(size);
    if (!url) return AVERROR(ENOMEM);
    snprintf(url, size, "file:%s", path);
    AVDictionary *options = NULL;
    av_dict_set(&options, "protocol_whitelist", "file", 0);
    int ret = avformat_open_input(fmt, url, NULL, &options);
    av_dict_free(&options);
    free(url);
    if (ret < 0) return ret;

    // Melo has no picture decoders. FFmpeg would read megabytes looking for the size of a cover, so give it one.
    for (unsigned int i = 0; i < (*fmt)->nb_streams; i++) {
        AVStream *stream = (*fmt)->streams[i];
        if ((stream->disposition & AV_DISPOSITION_ATTACHED_PIC) && stream->codecpar->width <= 0) {
            stream->codecpar->width = 1;
            stream->codecpar->height = 1;
        }
    }
    ret = avformat_find_stream_info(*fmt, NULL);
    if (ret < 0) avformat_close_input(fmt);
    return ret;
}

bool melo_probe_file(const char *path, MeloAudioMetadata *out_meta) {
    if (!path || !out_meta) return false;
    memset(out_meta, 0, sizeof(MeloAudioMetadata));

    AVFormatContext *fmt = NULL;
    if (open_local_file(&fmt, path) < 0) return false;

    int stream_idx = av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (stream_idx < 0) {
        avformat_close_input(&fmt);
        return false;
    }

    AVStream *stream = fmt->streams[stream_idx];
    AVCodecParameters *par = stream->codecpar;

    // Tags
    const char *title = lookup_tag(fmt, stream, "title");
    const char *artist = lookup_tag(fmt, stream, "artist");
    if (!artist) artist = lookup_tag(fmt, stream, "album_artist");
    if (!artist) artist = lookup_tag(fmt, stream, "author");
    const char *album = lookup_tag(fmt, stream, "album");
    const char *encoder = lookup_tag(fmt, stream, "encoder");
    const char *encoded_by = lookup_tag(fmt, stream, "encoded_by");

    safe_copy_str(out_meta->title, sizeof(out_meta->title), title);
    safe_copy_str(out_meta->artist, sizeof(out_meta->artist), artist);
    safe_copy_str(out_meta->album, sizeof(out_meta->album), album);

    // Check mp3PRO via extension, tags, or first few packets ancillary data
    bool is_mp3pro = false;
    if (par->codec_id == AV_CODEC_ID_MP3) {
        if (contains_case_insensitive(path, ".mp3pro") ||
            contains_case_insensitive(encoder, "mp3pro") ||
            contains_case_insensitive(encoded_by, "mp3pro")) {
            is_mp3pro = true;
        } else {
            AVPacket *pkt = av_packet_alloc();
            if (pkt) {
                for (int i = 0; i < 6; i++) {
                    if (av_read_frame(fmt, pkt) < 0) break;
                    if (pkt->stream_index == stream_idx && has_mp3pro_signature(pkt->data, pkt->size)) {
                        is_mp3pro = true;
                        av_packet_unref(pkt);
                        break;
                    }
                    av_packet_unref(pkt);
                }
                av_packet_free(&pkt);
            }
        }
    }
    out_meta->is_mp3pro = is_mp3pro;

    // Duration
    double duration = 0.0;
    if (stream->duration != AV_NOPTS_VALUE && stream->duration > 0) {
        duration = (double)stream->duration * av_q2d(stream->time_base);
    } else if (fmt->duration != AV_NOPTS_VALUE && fmt->duration > 0) {
        duration = (double)fmt->duration / (double)AV_TIME_BASE;
    }
    out_meta->duration_seconds = sane_duration(duration);

    // Technical parameters
    int64_t bitrate = par->bit_rate > 0 ? par->bit_rate : fmt->bit_rate;
    out_meta->bitrate_bps = bitrate > 0 ? bitrate : 0;
    out_meta->sample_rate = par->sample_rate > 0 ? par->sample_rate : 44100;
    out_meta->channels = par->ch_layout.nb_channels > 0 ? par->ch_layout.nb_channels : 2;
    format_channel_layout(out_meta->channels, out_meta->channel_layout, sizeof(out_meta->channel_layout));

    bool lossless = is_lossless_codec(par->codec_id);
    out_meta->is_lossless = lossless;

    if (lossless) {
        int bits = par->bits_per_raw_sample;
        if (bits <= 0) bits = par->bits_per_coded_sample;
        if (bits <= 0) bits = av_get_bits_per_sample(par->codec_id);
        if (par->codec_id == AV_CODEC_ID_DSD_LSBF ||
            par->codec_id == AV_CODEC_ID_DSD_MSBF ||
            par->codec_id == AV_CODEC_ID_DSD_LSBF_PLANAR ||
            par->codec_id == AV_CODEC_ID_DSD_MSBF_PLANAR) {
            bits = 1;
        }
        out_meta->bit_depth = bits;
    } else {
        out_meta->bit_depth = 0;
    }

    const char *fmt_name = (fmt->iformat && fmt->iformat->name) ? fmt->iformat->name : "";
    safe_copy_str(out_meta->container_name, sizeof(out_meta->container_name), fmt_name);
    resolve_friendly_codec_name(par->codec_id, fmt_name, path, is_mp3pro, out_meta->codec_name, sizeof(out_meta->codec_name));

    // Check embedded artwork presence
    for (unsigned int i = 0; i < fmt->nb_streams; i++) {
        if (fmt->streams[i]->disposition & AV_DISPOSITION_ATTACHED_PIC) {
            out_meta->has_artwork = true;
            break;
        }
    }

    avformat_close_input(&fmt);
    return true;
}

bool melo_extract_artwork(const char *path, MeloArtwork *out_artwork) {
    if (!path || !out_artwork) return false;
    out_artwork->data = NULL;
    out_artwork->size = 0;

    AVFormatContext *fmt = NULL;
    if (open_local_file(&fmt, path) < 0) return false;

    bool found = false;
    for (unsigned int i = 0; i < fmt->nb_streams; i++) {
        AVStream *st = fmt->streams[i];
        if ((st->disposition & AV_DISPOSITION_ATTACHED_PIC) && st->attached_pic.size > 0 && st->attached_pic.data) {
            size_t sz = (size_t)st->attached_pic.size;
            uint8_t *copy = (uint8_t *)malloc(sz);
            if (copy) {
                memcpy(copy, st->attached_pic.data, sz);
                out_artwork->data = copy;
                out_artwork->size = sz;
                found = true;
            }
            break;
        }
    }

    avformat_close_input(&fmt);
    return found;
}

void melo_artwork_free(MeloArtwork *artwork) {
    if (!artwork) return;
    if (artwork->data) {
        free(artwork->data);
        artwork->data = NULL;
    }
    artwork->size = 0;
}

// MARK: - Streaming PCM Decoder

struct MeloDecoder {
    AVFormatContext *fmt;
    AVCodecContext *codec_ctx;
    SwrContext *swr;
    AVPacket *pkt;
    AVFrame *frame;
    int stream_idx;
    int32_t target_sample_rate;
    int32_t swr_in_rate;
    int32_t swr_in_channels;
    enum AVSampleFormat swr_in_fmt;
    double duration_seconds;

    // Residual planar float32 buffer between FFmpeg frames and CoreAudio chunk reads
    float *buf_left;
    float *buf_right;
    int32_t buf_capacity;
    int32_t buf_read_pos;
    int32_t buf_count;

    bool demux_eof;
    bool codec_eof;
};

static bool ensure_residual_capacity(MeloDecoder *dec, int32_t needed_total) {
    if (needed_total <= dec->buf_capacity) return true;
    int32_t new_cap = dec->buf_capacity > 0 ? dec->buf_capacity : 16384;
    while (new_cap < needed_total) new_cap *= 2;

    float *new_l = (float *)realloc(dec->buf_left, (size_t)new_cap * sizeof(float));
    if (!new_l) return false;
    dec->buf_left = new_l;

    float *new_r = (float *)realloc(dec->buf_right, (size_t)new_cap * sizeof(float));
    if (!new_r) return false;
    dec->buf_right = new_r;

    dec->buf_capacity = new_cap;
    return true;
}

static void compact_residual(MeloDecoder *dec) {
    if (dec->buf_read_pos > 0) {
        if (dec->buf_count > 0) {
            memmove(dec->buf_left, dec->buf_left + dec->buf_read_pos, (size_t)dec->buf_count * sizeof(float));
            memmove(dec->buf_right, dec->buf_right + dec->buf_read_pos, (size_t)dec->buf_count * sizeof(float));
        }
        dec->buf_read_pos = 0;
    }
}

MeloDecoder *melo_decoder_open(const char *path,
                               int32_t target_sample_rate,
                               char *err_buf,
                               size_t err_buf_size) {
    if (!path || target_sample_rate <= 0) {
        safe_copy_str(err_buf, err_buf_size, "Invalid arguments");
        return NULL;
    }

    MeloDecoder *dec = (MeloDecoder *)calloc(1, sizeof(MeloDecoder));
    if (!dec) {
        safe_copy_str(err_buf, err_buf_size, "Out of memory");
        return NULL;
    }
    dec->stream_idx = -1;
    dec->target_sample_rate = target_sample_rate;

    int ret = open_local_file(&dec->fmt, path);
    if (ret < 0) {
        if (err_buf && err_buf_size > 0) av_strerror(ret, err_buf, err_buf_size);
        melo_decoder_close(dec);
        return NULL;
    }

    const AVCodec *codec = NULL;
    dec->stream_idx = av_find_best_stream(dec->fmt, AVMEDIA_TYPE_AUDIO, -1, -1, &codec, 0);
    if (dec->stream_idx < 0 || !codec) {
        safe_copy_str(err_buf, err_buf_size, "No playable audio stream found");
        melo_decoder_close(dec);
        return NULL;
    }

    AVStream *stream = dec->fmt->streams[dec->stream_idx];
    dec->codec_ctx = avcodec_alloc_context3(codec);
    if (!dec->codec_ctx) {
        safe_copy_str(err_buf, err_buf_size, "Failed to allocate codec context");
        melo_decoder_close(dec);
        return NULL;
    }

    ret = avcodec_parameters_to_context(dec->codec_ctx, stream->codecpar);
    if (ret < 0) {
        if (err_buf && err_buf_size > 0) av_strerror(ret, err_buf, err_buf_size);
        melo_decoder_close(dec);
        return NULL;
    }

    dec->codec_ctx->pkt_timebase = stream->time_base;
    ret = avcodec_open2(dec->codec_ctx, codec, NULL);
    if (ret < 0) {
        if (err_buf && err_buf_size > 0) av_strerror(ret, err_buf, err_buf_size);
        melo_decoder_close(dec);
        return NULL;
    }

    // Configure SwrContext: input format -> Planar Float32 Stereo at target_sample_rate
    AVChannelLayout out_layout = AV_CHANNEL_LAYOUT_STEREO;
    AVChannelLayout in_layout;
    if (dec->codec_ctx->ch_layout.nb_channels > 0) {
        av_channel_layout_copy(&in_layout, &dec->codec_ctx->ch_layout);
    } else {
        av_channel_layout_default(&in_layout, 2);
    }

    int in_sr = dec->codec_ctx->sample_rate > 0 ? dec->codec_ctx->sample_rate : 44100;
    enum AVSampleFormat in_fmt = dec->codec_ctx->sample_fmt;
    if (in_fmt == AV_SAMPLE_FMT_NONE) in_fmt = AV_SAMPLE_FMT_FLTP;

    dec->swr_in_rate = in_sr;
    dec->swr_in_channels = dec->codec_ctx->ch_layout.nb_channels > 0 ? dec->codec_ctx->ch_layout.nb_channels : 2;
    dec->swr_in_fmt = in_fmt;

    ret = swr_alloc_set_opts2(
        &dec->swr,
        &out_layout,
        AV_SAMPLE_FMT_FLTP,
        target_sample_rate,
        &in_layout,
        in_fmt,
        in_sr,
        0,
        NULL
    );
    av_channel_layout_uninit(&in_layout);

    if (ret < 0 || !dec->swr) {
        safe_copy_str(err_buf, err_buf_size, "Failed to configure audio resampler");
        melo_decoder_close(dec);
        return NULL;
    }

    ret = swr_init(dec->swr);
    if (ret < 0) {
        if (err_buf && err_buf_size > 0) av_strerror(ret, err_buf, err_buf_size);
        melo_decoder_close(dec);
        return NULL;
    }

    dec->pkt = av_packet_alloc();
    dec->frame = av_frame_alloc();
    if (!dec->pkt || !dec->frame) {
        safe_copy_str(err_buf, err_buf_size, "Failed to allocate packet/frame");
        melo_decoder_close(dec);
        return NULL;
    }

    double duration = 0.0;
    if (stream->duration != AV_NOPTS_VALUE && stream->duration > 0) {
        duration = (double)stream->duration * av_q2d(stream->time_base);
    } else if (dec->fmt->duration != AV_NOPTS_VALUE && dec->fmt->duration > 0) {
        duration = (double)dec->fmt->duration / (double)AV_TIME_BASE;
    }
    dec->duration_seconds = sane_duration(duration);

    if (!ensure_residual_capacity(dec, 32768)) {
        safe_copy_str(err_buf, err_buf_size, "Failed to allocate PCM buffer");
        melo_decoder_close(dec);
        return NULL;
    }

    return dec;
}

void melo_decoder_close(MeloDecoder *dec) {
    if (!dec) return;
    if (dec->pkt) av_packet_free(&dec->pkt);
    if (dec->frame) av_frame_free(&dec->frame);
    if (dec->swr) swr_free(&dec->swr);
    if (dec->codec_ctx) avcodec_free_context(&dec->codec_ctx);
    if (dec->fmt) avformat_close_input(&dec->fmt);
    if (dec->buf_left) free(dec->buf_left);
    if (dec->buf_right) free(dec->buf_right);
    free(dec);
}

/// Full scale is 1. Float files can go a little over that, but damaged ones hold values that aren't numbers, and one of
/// those would silence the equalizer's filters for good.
static void clean_samples(float *samples, int count) {
    const float loudest = 8.0f;
    for (int i = 0; i < count; i++) {
        if (!(fabsf(samples[i]) <= loudest)) {
            samples[i] = isnan(samples[i]) ? 0.0f : copysignf(loudest, samples[i]);
        }
    }
}

static bool append_resampled_frame(MeloDecoder *dec, const AVFrame *frame) {
    // The stream changed to a format that can't be converted: skip its frames.
    if (!dec->swr || !swr_is_initialized(dec->swr)) return true;

    int in_samples = frame ? frame->nb_samples : 0;
    int in_rate = dec->swr_in_rate > 0 ? dec->swr_in_rate : 44100;
    int64_t delay = swr_get_delay(dec->swr, in_rate);
    int64_t out_est = av_rescale_rnd(delay + in_samples, dec->target_sample_rate, in_rate, AV_ROUND_UP) + 64;
    // One frame of a damaged file can claim hours of sound.
    if (out_est <= 0 || out_est > (1 << 24)) return false;

    compact_residual(dec);
    if (!ensure_residual_capacity(dec, dec->buf_count + (int32_t)out_est)) {
        return false;
    }

    uint8_t *out_planes[2] = {
        (uint8_t *)(dec->buf_left + dec->buf_count),
        (uint8_t *)(dec->buf_right + dec->buf_count)
    };

    const uint8_t **in_planes = frame ? (const uint8_t **)frame->extended_data : NULL;
    int converted = swr_convert(dec->swr, out_planes, (int)out_est, in_planes, in_samples);
    if (converted > 0) {
        clean_samples((float *)out_planes[0], converted);
        clean_samples((float *)out_planes[1], converted);
        dec->buf_count += converted;
    }
    return converted >= 0;
}

int32_t melo_decoder_read_planar_f32(MeloDecoder *dec,
                                     float *out_left,
                                     float *out_right,
                                     int32_t max_frames) {
    if (!dec || !out_left || !out_right || max_frames <= 0) return -1;

    while (dec->buf_count < max_frames && !dec->codec_eof) {
        int ret = avcodec_receive_frame(dec->codec_ctx, dec->frame);
        if (ret == 0) {
            // Re-init resampler if stream dynamically switched sample rate/format/channels (e.g., HE-AAC SBR)
            int frame_sr = dec->frame->sample_rate > 0 ? dec->frame->sample_rate : dec->swr_in_rate;
            int frame_ch = dec->frame->ch_layout.nb_channels > 0 ? dec->frame->ch_layout.nb_channels : dec->swr_in_channels;
            enum AVSampleFormat frame_fmt = (enum AVSampleFormat)dec->frame->format;
            if (frame_fmt == AV_SAMPLE_FMT_NONE) frame_fmt = dec->swr_in_fmt;

            if (frame_sr != dec->swr_in_rate || frame_ch != dec->swr_in_channels || frame_fmt != dec->swr_in_fmt) {
                AVChannelLayout out_layout = AV_CHANNEL_LAYOUT_STEREO;
                AVChannelLayout in_layout;
                if (dec->frame->ch_layout.nb_channels > 0) {
                    av_channel_layout_copy(&in_layout, &dec->frame->ch_layout);
                } else {
                    av_channel_layout_default(&in_layout, frame_ch);
                }
                swr_free(&dec->swr);
                if (swr_alloc_set_opts2(&dec->swr, &out_layout, AV_SAMPLE_FMT_FLTP, dec->target_sample_rate,
                                        &in_layout, frame_fmt, frame_sr, 0, NULL) == 0 &&
                    swr_init(dec->swr) == 0) {
                    dec->swr_in_rate = frame_sr;
                    dec->swr_in_channels = frame_ch;
                    dec->swr_in_fmt = frame_fmt;
                    dec->codec_ctx->sample_rate = frame_sr;
                }
                av_channel_layout_uninit(&in_layout);
            }
            if (!append_resampled_frame(dec, dec->frame)) {
                av_frame_unref(dec->frame);
                return -1;
            }
            av_frame_unref(dec->frame);
            continue;
        } else if (ret == AVERROR_EOF) {
            // Flush resampler tail
            append_resampled_frame(dec, NULL);
            dec->codec_eof = true;
            break;
        } else if (ret != AVERROR(EAGAIN)) {
            // Tolerate corrupt packet frames gracefully instead of aborting playback
            if (dec->demux_eof) {
                dec->codec_eof = true;
                break;
            }
        }

        if (dec->demux_eof) {
            dec->codec_eof = true;
            break;
        }

        // Read next packet belonging to audio stream
        int pkt_ret = av_read_frame(dec->fmt, dec->pkt);
        if (pkt_ret < 0) {
            dec->demux_eof = true;
            avcodec_send_packet(dec->codec_ctx, NULL); // flush decoder
            continue;
        }

        if (pkt_ret == 0) {
            if (dec->pkt->stream_index == dec->stream_idx) {
                int send_ret = avcodec_send_packet(dec->codec_ctx, dec->pkt);
                (void)send_ret; // Ignore transient malformed packet errors; decoder will resync
            }
            av_packet_unref(dec->pkt);
        }
    }

    if (dec->buf_count == 0) {
        return 0; // Clean EOF
    }

    int32_t to_copy = dec->buf_count < max_frames ? dec->buf_count : max_frames;
    memcpy(out_left, dec->buf_left + dec->buf_read_pos, (size_t)to_copy * sizeof(float));
    memcpy(out_right, dec->buf_right + dec->buf_read_pos, (size_t)to_copy * sizeof(float));
    dec->buf_read_pos += to_copy;
    dec->buf_count -= to_copy;
    if (dec->buf_count == 0) {
        dec->buf_read_pos = 0;
    }

    return to_copy;
}

bool melo_decoder_seek(MeloDecoder *dec, double seconds, double *out_actual_seconds) {
    if (!dec || !dec->fmt || !dec->codec_ctx) return false;

    double clamped = seconds;
    if (!(clamped > 0.0)) clamped = 0.0;
    if (dec->duration_seconds > 0.0 && clamped > dec->duration_seconds) {
        clamped = dec->duration_seconds;
    }

    AVStream *stream = dec->fmt->streams[dec->stream_idx];
    int64_t target_ts = (int64_t)(clamped / av_q2d(stream->time_base));
    if (stream->start_time != AV_NOPTS_VALUE) {
        target_ts += stream->start_time;
    }

    int ret = av_seek_frame(dec->fmt, dec->stream_idx, target_ts, AVSEEK_FLAG_BACKWARD);
    if (ret < 0) {
        // Fallback seek in AV_TIME_BASE
        int64_t fallback_ts = (int64_t)(clamped * (double)AV_TIME_BASE);
        ret = avformat_seek_file(dec->fmt, -1, INT64_MIN, fallback_ts, fallback_ts, 0);
        if (ret < 0) return false;
    }

    avcodec_flush_buffers(dec->codec_ctx);
    if (dec->swr) swr_init(dec->swr); // resets internal resampler FIFO cleanly

    dec->buf_read_pos = 0;
    dec->buf_count = 0;
    dec->demux_eof = false;
    dec->codec_eof = false;

    if (out_actual_seconds) {
        *out_actual_seconds = clamped;
    }
    return true;
}

double melo_decoder_duration(const MeloDecoder *dec) {
    if (!dec) return 0.0;
    return dec->duration_seconds;
}
