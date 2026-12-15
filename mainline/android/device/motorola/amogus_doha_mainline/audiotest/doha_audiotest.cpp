/*
 * doha on a mainline kernel (doha_android#189, M8a): play a tone and
 * record through the Android framework (AAudio -> AudioFlinger -> audio
 * HAL), from the shell, for unattended tests. tinyplay/tinycap talk to
 * ALSA directly and bypass all of that.
 *
 *   doha_audiotest play [-f HZ] [-a DBFS] [-n BEEPS] [-t ON_MS] [-p OFF_MS]
 *       Beeps of a sine (default 3 x 800 ms of 1 kHz at -20 dBFS, 400 ms
 *       apart, as #155's test tone), both channels, 48 kHz 16-bit stereo,
 *       usage MEDIA, so it is scaled by the music volume.
 *   doha_audiotest record SECONDS OUT.wav
 *       Records 48 kHz 16-bit stereo from the default input (built-in
 *       mic), writes a WAV file and prints the RMS of each 100 ms block
 *       and the peak, per channel.
 *
 * Needs RECORD_AUDIO for "record": run it as root (adb root).
 */
#include <aaudio/AAudio.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace {

constexpr int32_t kRate = 48000;
constexpr int32_t kChannels = 2;
constexpr int64_t kTimeoutNs = 2000000000LL;

int usage() {
    fprintf(stderr,
            "usage: doha_audiotest play [-f HZ] [-a DBFS] [-n BEEPS] [-t ON_MS] [-p OFF_MS]\n"
            "       doha_audiotest record SECONDS OUT.wav\n");
    return 2;
}

AAudioStream* openStream(aaudio_direction_t dir) {
    AAudioStreamBuilder* b = nullptr;
    if (AAudio_createStreamBuilder(&b) != AAUDIO_OK) return nullptr;
    AAudioStreamBuilder_setDirection(b, dir);
    AAudioStreamBuilder_setSampleRate(b, kRate);
    AAudioStreamBuilder_setChannelCount(b, kChannels);
    AAudioStreamBuilder_setFormat(b, AAUDIO_FORMAT_PCM_I16);
    AAudioStreamBuilder_setSharingMode(b, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setPerformanceMode(b, AAUDIO_PERFORMANCE_MODE_NONE);
    if (dir == AAUDIO_DIRECTION_OUTPUT) {
        AAudioStreamBuilder_setUsage(b, AAUDIO_USAGE_MEDIA);
        AAudioStreamBuilder_setContentType(b, AAUDIO_CONTENT_TYPE_MUSIC);
    } else {
        AAudioStreamBuilder_setInputPreset(b, AAUDIO_INPUT_PRESET_GENERIC);
    }
    AAudioStream* s = nullptr;
    aaudio_result_t r = AAudioStreamBuilder_openStream(b, &s);
    AAudioStreamBuilder_delete(b);
    if (r != AAUDIO_OK) {
        fprintf(stderr, "openStream: %s\n", AAudio_convertResultToText(r));
        return nullptr;
    }
    printf("stream: %s, device %d, %d Hz, %d ch, format %d, burst %d frames, buffer %d/%d\n",
           dir == AAUDIO_DIRECTION_OUTPUT ? "output" : "input", AAudioStream_getDeviceId(s),
           AAudioStream_getSampleRate(s), AAudioStream_getChannelCount(s),
           AAudioStream_getFormat(s), AAudioStream_getFramesPerBurst(s),
           AAudioStream_getBufferSizeInFrames(s), AAudioStream_getBufferCapacityInFrames(s));
    if (AAudioStream_getSampleRate(s) != kRate || AAudioStream_getChannelCount(s) != kChannels ||
        AAudioStream_getFormat(s) != AAUDIO_FORMAT_PCM_I16) {
        fprintf(stderr, "openStream: got another format than 48 kHz 16-bit stereo\n");
        AAudioStream_close(s);
        return nullptr;
    }
    return s;
}

int play(int argc, char** argv) {
    double freq = 1000, dbfs = -20;
    int beeps = 3, onMs = 800, offMs = 400;
    for (int i = 0; i + 1 < argc; i += 2) {
        const char* v = argv[i + 1];
        if (!strcmp(argv[i], "-f")) freq = atof(v);
        else if (!strcmp(argv[i], "-a")) dbfs = atof(v);
        else if (!strcmp(argv[i], "-n")) beeps = atoi(v);
        else if (!strcmp(argv[i], "-t")) onMs = atoi(v);
        else if (!strcmp(argv[i], "-p")) offMs = atoi(v);
        else return usage();
    }
    if (argc % 2 || freq <= 0 || freq >= kRate / 2 || dbfs > 0 || beeps < 1 || beeps > 100 ||
        onMs < 1 || onMs > 60000 || offMs < 0 || offMs > 60000)
        return usage();
    // The whole signal, with 200 ms of silence before and after so that
    // the beeps aren't cut by the stream's start and stop.
    const double amp = 32767.0 * pow(10.0, dbfs / 20.0);
    const int64_t onFrames = (int64_t)kRate * onMs / 1000, offFrames = (int64_t)kRate * offMs / 1000;
    const int64_t pad = kRate / 5;
    std::vector<int16_t> pcm;
    pcm.resize((size_t)(2 * pad + beeps * onFrames + (beeps - 1) * offFrames) * kChannels);
    int64_t f = pad;
    for (int b = 0; b < beeps; b++) {
        for (int64_t i = 0; i < onFrames; i++, f++) {
            // 5 ms raised-cosine ramps: no clicks at the edges
            double env = 1.0;
            const int64_t ramp = kRate / 200;
            if (i < ramp) env = 0.5 - 0.5 * cos(M_PI * i / ramp);
            else if (onFrames - 1 - i < ramp) env = 0.5 - 0.5 * cos(M_PI * (onFrames - 1 - i) / ramp);
            const int16_t v = (int16_t)lrint(amp * env * sin(2 * M_PI * freq * i / kRate));
            pcm[f * kChannels] = v;
            pcm[f * kChannels + 1] = v;
        }
        if (b + 1 < beeps) f += offFrames;
    }
    printf("play: %d x %d ms of %.0f Hz at %.1f dBFS, %d ms apart\n", beeps, onMs, freq, dbfs,
           offMs);
    AAudioStream* s = openStream(AAUDIO_DIRECTION_OUTPUT);
    if (!s) return 1;
    aaudio_result_t r = AAudioStream_requestStart(s);
    if (r != AAUDIO_OK) {
        fprintf(stderr, "requestStart: %s\n", AAudio_convertResultToText(r));
        AAudioStream_close(s);
        return 1;
    }
    const int32_t total = (int32_t)(pcm.size() / kChannels);
    int32_t done = 0;
    while (done < total) {
        const int32_t chunk = std::min<int32_t>(total - done, kRate / 10);
        r = AAudioStream_write(s, &pcm[(size_t)done * kChannels], chunk, kTimeoutNs);
        if (r < 0) {
            fprintf(stderr, "write: %s\n", AAudio_convertResultToText(r));
            break;
        }
        if (r == 0) {
            fprintf(stderr, "write: timeout after %d frames\n", done);
            break;
        }
        done += r;
    }
    // Let the buffered frames play out before stopping.
    AAudioStream_requestStop(s);
    aaudio_stream_state_t st = AAUDIO_STREAM_STATE_UNINITIALIZED;
    AAudioStream_waitForStateChange(s, AAUDIO_STREAM_STATE_STOPPING, &st, kTimeoutNs);
    printf("play: wrote %d of %d frames, xruns %d, state %s\n", done, total,
           AAudioStream_getXRunCount(s), AAudio_convertStreamStateToText(st));
    AAudioStream_close(s);
    return done == total ? 0 : 1;
}

void le16(FILE* f, uint16_t v) { fputc(v & 0xff, f); fputc(v >> 8, f); }
void le32(FILE* f, uint32_t v) { le16(f, v & 0xffff); le16(f, v >> 16); }

int record(int argc, char** argv) {
    if (argc != 2) return usage();
    const int seconds = atoi(argv[0]);
    if (seconds < 1 || seconds > 600) return usage();
    AAudioStream* s = openStream(AAUDIO_DIRECTION_INPUT);
    if (!s) return 1;
    aaudio_result_t r = AAudioStream_requestStart(s);
    if (r != AAUDIO_OK) {
        fprintf(stderr, "requestStart: %s\n", AAudio_convertResultToText(r));
        AAudioStream_close(s);
        return 1;
    }
    const int32_t total = kRate * seconds;
    std::vector<int16_t> pcm((size_t)total * kChannels);
    int32_t done = 0;
    while (done < total) {
        r = AAudioStream_read(s, &pcm[(size_t)done * kChannels],
                              std::min<int32_t>(total - done, kRate / 10), kTimeoutNs);
        if (r < 0) {
            fprintf(stderr, "read: %s\n", AAudio_convertResultToText(r));
            break;
        }
        if (r == 0) {
            fprintf(stderr, "read: timeout after %d frames\n", done);
            break;
        }
        done += r;
    }
    AAudioStream_requestStop(s);
    printf("record: read %d of %d frames, xruns %d\n", done, total, AAudioStream_getXRunCount(s));
    AAudioStream_close(s);

    FILE* out = fopen(argv[1], "wb");
    if (!out) {
        perror(argv[1]);
        return 1;
    }
    const uint32_t bytes = (uint32_t)done * kChannels * 2;
    fwrite("RIFF", 1, 4, out); le32(out, 36 + bytes); fwrite("WAVEfmt ", 1, 8, out);
    le32(out, 16); le16(out, 1); le16(out, kChannels); le32(out, kRate);
    le32(out, kRate * kChannels * 2); le16(out, kChannels * 2); le16(out, 16);
    fwrite("data", 1, 4, out); le32(out, bytes);
    fwrite(pcm.data(), 1, bytes, out);
    fclose(out);

    for (int c = 0; c < kChannels; c++) {
        int peak = 0;
        std::string line;
        for (int32_t b = 0; b + kRate / 10 <= done; b += kRate / 10) {
            double sum = 0;
            for (int32_t i = b; i < b + kRate / 10; i++) {
                const int v = pcm[(size_t)i * kChannels + c];
                sum += (double)v * v;
                peak = std::max(peak, std::abs(v));
            }
            line += " " + std::to_string(lrint(sqrt(sum / (kRate / 10))));
        }
        printf("record: channel %d peak %d, rms per 100 ms:%s\n", c, peak, line.c_str());
    }
    return done == total ? 0 : 1;
}

}  // namespace

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (argc >= 2 && !strcmp(argv[1], "play")) return play(argc - 2, argv + 2);
    if (argc >= 2 && !strcmp(argv[1], "record")) return record(argc - 2, argv + 2);
    return usage();
}
