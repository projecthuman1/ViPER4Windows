#ifndef VIPER4WINDOWS_SHARED_PARAMS_H
#define VIPER4WINDOWS_SHARED_PARAMS_H

#include <cstddef>
#include <cstdint>

#include "include/ViPERParams.h"

#define VIPER_PARAMS_SHM_NAME L"Global\\ViPER4Windows_Params"
#define VIPER_STATUS_SHM_NAME L"Global\\ViPER4Windows_Status"
#define VIPER_EVENT_NAME L"Global\\ViPER4Windows_ParamsChanged"

#define VIPER_PARAMS_SHM_SIZE 4096
#define VIPER_STATUS_SHM_SIZE 256
#define VIPER_FORMAT_VERSION 2
#define VIPER_SHM_MAGIC 0x534D3456 // 'V4MS' little-endian-ish

#pragma pack(push, 4)
struct V4WHeader {
    uint32_t magic;
    uint32_t version;
    uint32_t active_index;
    uint32_t update_count;
    uint32_t master_enabled;
    uint32_t delay_ms;  // output delay / latency offset in ms (was padding; 0 = off)
};

constexpr uint32_t kV4WMaxDelayMs = 1000;
#pragma pack(pop)
static_assert(sizeof(V4WHeader) == 24, "V4WHeader must be 24 bytes");

// 2.9: parametric EQ (Equalizer APO / AutoEq style). It lives in the fork's
// own code, not in ViPERDSP, so each settings slot is ViPERParams followed by
// these values. The app writes the offsets by hand (viper_params_layout.dart,
// ParametricEqLayout): keep in sync.
struct V4WParametricEqBand {
    int32_t type;       // 0 peak, 1 low shelf, 2 high shelf, 3 low pass, 4 high pass, 5 notch
    float frequency;    // Hz
    float q;
    float gain;         // dB
};

struct V4WParametricEq {
    bool enable;
    float preamp;       // dB
    uint32_t band_count;
    V4WParametricEqBand bands[20];
};

struct V4WParamsSlot {
    viper::ViPERParams viper;
    V4WParametricEq peq;
};

static_assert(sizeof(V4WParametricEqBand) == 16, "layout");
static_assert(offsetof(V4WParametricEq, preamp) == 4, "layout");
static_assert(offsetof(V4WParametricEq, band_count) == 8, "layout");
static_assert(offsetof(V4WParametricEq, bands) == 12, "layout");
static_assert(sizeof(V4WParametricEq) == 332, "layout");
static_assert(sizeof(viper::ViPERParams) == 1144, "ViPERDSP layout changed");
static_assert(offsetof(V4WParamsSlot, peq) == 1144, "layout");
static_assert(sizeof(V4WParamsSlot) == 1476, "layout");

constexpr uint32_t kV4WSlotAOffset = sizeof(V4WHeader);
constexpr uint32_t kV4WSlotBOffset = kV4WSlotAOffset + sizeof(V4WParamsSlot);

static_assert(
    kV4WSlotBOffset + sizeof(V4WParamsSlot) <= VIPER_PARAMS_SHM_SIZE,
    "Two settings slots + V4WHeader must fit in shm_params"
);

#pragma pack(push, 4)
struct V4WStatus {
    uint32_t magic;
    uint32_t version;
    uint32_t status_seq;

    uint32_t enabled;
    uint32_t configured;
    uint32_t sample_rate;
    uint64_t processedFrames;

    char version_name[32];
    char arch_string[16];

    // 2.6: written by the app
    uint32_t compare_mode;   // 1 = A/B compare: bypass effects at matched loudness
    // 2.6: written by the APO (level meters, linear amplitude)
    uint32_t meter_seq;
    float in_peak;
    float in_rms;
    float out_peak;
    float out_rms;
    float compare_gain;      // loudness-match gain used while comparing
    uint32_t meter_owner;    // instance currently publishing meters
    uint64_t meter_tick;     // GetTickCount64() of the last meter update
};
#pragma pack(pop)

static_assert(
    sizeof(V4WStatus) <= VIPER_STATUS_SHM_SIZE, "V4WStatus must fit in shm_status"
);

#define VIPER_BULK_SHM_NAME L"Global\\ViPER4Windows_BulkData"
#define VIPER_BULK_EVENT_NAME L"Global\\ViPER4Windows_BulkDataReady"
#define VIPER_BULK_SHM_SIZE (4 * 1024 * 1024)

#define VIPER_BULK_CMD_DDC 1
#define VIPER_BULK_CMD_CONVOLVER_KERNEL 2

#pragma pack(push, 4)
struct ViPERBulkHeader {
    uint32_t magic;
    uint32_t version;
    uint32_t seq;
    uint32_t command;
    uint32_t data_size;

    uint32_t arg1;
    uint32_t arg2;
    uint32_t arg3;
};
#pragma pack(pop)

static_assert(sizeof(ViPERBulkHeader) == 32, "BulkHeader must be 32 bytes");

constexpr uint32_t kBulkDdcBase = 0;
constexpr uint32_t kBulkDdcRegionSize = 2 * 1024 * 1024;
constexpr uint32_t kBulkConvolverBase = kBulkDdcRegionSize;
constexpr uint32_t kBulkConvolverRegionSize = 2 * 1024 * 1024;

// ---------------------------------------------------------------------------
// Mic Mix: the app writes 48 kHz stereo float audio (apps from channels set to
// MIC) into this ring; the Mic Mix APO on the microphone mixes it into what
// the microphone records.
// ---------------------------------------------------------------------------
#define VIPER_MICMIX_SHM_NAME L"Global\\ViPER4Windows_MicMix"
constexpr uint32_t kMicMixRate = 48000;
constexpr uint32_t kMicMixChannels = 2;
constexpr uint32_t kMicMixCapacityFrames = 48000;  // 1 s
constexpr uint32_t kMicMixHeaderSize = 64;
constexpr uint32_t kMicMixShmSize =
    kMicMixHeaderSize + kMicMixCapacityFrames * kMicMixChannels * sizeof(float);

#pragma pack(push, 8)
struct V4WMicMixHeader {
    uint32_t magic;
    uint32_t version;
    uint32_t enabled;         // app: 1 while it is feeding the ring
    uint32_t capacity;        // frames
    volatile int64_t write_pos;  // app: total frames written (monotonic)
    float voice_gain;         // app: gain applied to the real microphone signal
    float music_gain;         // app: extra gain for the mixed-in audio
    volatile uint64_t apo_heartbeat;  // APO: GetTickCount64() of last process call
    uint32_t apo_rate;        // APO: microphone engine sample rate
    uint32_t apo_channels;    // APO: microphone channel count
    uint32_t _reserved[4];
};
#pragma pack(pop)
static_assert(sizeof(V4WMicMixHeader) <= kMicMixHeaderSize, "MicMix header too big");

// ---------------------------------------------------------------------------
// Voice: microphone effects run by the Mic Mix APO (noise suppression, gate,
// EQ, compressor). The app creates this mapping and writes the settings; the
// APO writes levels / voice activity back and, while monitoring is on, a copy
// of the processed voice (mono, at the microphone rate) into the ring after
// the header, which the app plays to your headphones.
// ---------------------------------------------------------------------------
#define VIPER_VOICE_SHM_NAME L"Global\\ViPER4Windows_Voice"
constexpr uint32_t kVoiceVersion = 1;
constexpr uint32_t kVoiceHeaderSize = 256;
constexpr uint32_t kVoiceMonitorCapacity = 96000;  // frames (mono)
constexpr uint32_t kVoiceShmSize = kVoiceHeaderSize + kVoiceMonitorCapacity * sizeof(float);

#pragma pack(push, 8)
struct V4WVoiceHeader {
    uint32_t magic;    // VIPER_SHM_MAGIC
    uint32_t version;  // kVoiceVersion
    // ---- app -> APO
    uint32_t enabled;          // 8   master switch of the voice effects
    uint32_t ns_enabled;       // 12  noise suppression (RNNoise)
    float ns_amount;           // 16  0..1 (1 = full suppression)
    uint32_t gate_enabled;     // 20
    float gate_threshold_db;   // 24
    uint32_t comp_enabled;     // 28
    float comp_threshold_db;   // 32
    float comp_ratio;          // 36
    float comp_makeup_db;      // 40
    uint32_t eq_enabled;       // 44
    float eq_lowcut_hz;        // 48  0 = off
    float eq_bass_db;          // 52  low shelf 150 Hz
    float eq_presence_db;      // 56  peak 3.5 kHz
    float eq_air_db;           // 60  high shelf 10 kHz
    float out_gain_db;         // 64
    uint32_t monitor_enabled;  // 68  APO copies the processed voice to the ring
    uint32_t params_seq;       // 72  bumped by the app after every change
    uint32_t ns_isolate;       // 76  2.10: mute everything that is not voice
    uint32_t _app_reserved[8]; // 80
    // ---- APO -> app
    volatile uint64_t apo_heartbeat;  // 112 GetTickCount64() of the last process call
    uint32_t apo_rate;                // 120
    uint32_t apo_channels;            // 124
    float in_peak;                    // 128 microphone level before the effects
    float out_peak;                   // 132 after
    float vad;                        // 136 voice probability 0..1
    float gate_gain;                  // 140 0 = closed, 1 = open
    float comp_gr_db;                 // 144 compressor gain reduction (dB, >= 0)
    uint32_t ns_active;               // 148 1 while noise suppression really runs
    uint32_t talking;                 // 152 1 while you are talking (with hold)
    // Several streams can record the mic at once (one APO instance each);
    // only the owner publishes levels and the monitor copy.
    volatile uint32_t apo_owner;      // 156 instance id of the publisher
    volatile uint32_t apo_owner_tick; // 160 its last GetTickCount
    uint32_t _apo_reserved[1];        // 164
    // ---- monitor ring
    volatile int64_t mon_write_pos;   // 168 total frames written (monotonic)
    uint32_t mon_capacity;            // 176
    uint32_t mon_rate;                // 180
    // ---- app -> APO, 2.10 voice changer (VoiceFx); read with params_seq
    uint32_t fx_enabled;              // 184
    float fx_pitch;                   // 188 semitones
    float fx_ring_hz;                 // 192 0 = off
    float fx_ring_mix;                // 196
    float fx_wobble;                  // 200
    float fx_crush;                   // 204
    uint32_t fx_band;                 // 208 0 none, 1 phone, 2 radio, 3 megaphone, 4 muffled
    float fx_drive;                   // 212
    float fx_echo_ms;                 // 216
    float fx_echo_fb;                 // 220
    float fx_echo_mix;                // 224
    float fx_reverb;                  // 228
    float fx_dry;                     // 232
    float fx_gain_db;                 // 236
    uint32_t _fx_reserved[4];         // 240
};
#pragma pack(pop)
static_assert(sizeof(V4WVoiceHeader) <= kVoiceHeaderSize, "Voice header too big");
static_assert(offsetof(V4WVoiceHeader, apo_heartbeat) == 112, "Voice layout");
static_assert(offsetof(V4WVoiceHeader, mon_write_pos) == 168, "Voice layout");
static_assert(offsetof(V4WVoiceHeader, apo_owner) == 156, "Voice layout");
static_assert(offsetof(V4WVoiceHeader, fx_enabled) == 184, "Voice layout");
static_assert(offsetof(V4WVoiceHeader, fx_gain_db) == 236, "Voice layout");
static_assert(sizeof(V4WVoiceHeader) == 256, "Voice layout");

constexpr uint32_t kBulkHeaderSize = sizeof(ViPERBulkHeader);
constexpr uint32_t kBulkDdcMaxPayload = kBulkDdcRegionSize - kBulkHeaderSize;
constexpr uint32_t kBulkConvolverMaxPayload = kBulkConvolverRegionSize - kBulkHeaderSize;

#endif
