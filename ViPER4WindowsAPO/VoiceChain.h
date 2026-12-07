#pragma once

// Microphone voice effects, run by the Mic Mix APO on a mono signal:
//   noise suppression (RNNoise) -> low cut -> gate -> EQ -> compressor -> gain
// Real-time safe: everything is allocated in Prepare().

#include <cstdint>
#include <vector>

#include "VoiceFx.h"

struct DenoiseState;

struct VoiceParams {
    bool enabled = false;
    bool ns = false;
    float ns_amount = 1.0f;
    bool ns_isolate = false;  // 2.10: mute everything that is not voice (claps, keys...)
    bool gate = false;
    float gate_threshold_db = -45.0f;
    bool comp = false;
    float comp_threshold_db = -20.0f;
    float comp_ratio = 3.0f;
    float comp_makeup_db = 6.0f;
    bool eq = false;
    float eq_lowcut_hz = 80.0f;
    float eq_bass_db = 0.0f;
    float eq_presence_db = 0.0f;
    float eq_air_db = 0.0f;
    float out_gain_db = 0.0f;
};

struct VoiceStats {
    float in_peak = 0;
    float out_peak = 0;
    float vad = 0;
    float gate_gain = 1;
    float comp_gr_db = 0;
    bool ns_active = false;
    bool talking = false;
};

class VoiceChain {
public:
    VoiceChain() = default;
    ~VoiceChain();
    VoiceChain(const VoiceChain &) = delete;
    VoiceChain &operator=(const VoiceChain &) = delete;

    // Not real-time: allocates. Call when the stream format is known.
    void Prepare(uint32_t rate);
    void Release();

    // Call when the parameters changed (recomputes filters). Not allocating.
    void SetParams(const VoiceParams &p);

    // Voice changer settings (2.10). Not allocating.
    void SetFx(const VoiceFxParams &p) { fx_.SetParams(p); }

    // In place, mono. Updates stats (peaks are the max of this call).
    void Process(float *x, uint32_t n, VoiceStats &st);

    // Noise suppression works for rates that are a multiple of 100 Hz.
    bool NsSupported() const { return dn_ != nullptr; }

private:
    struct Biquad {
        double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
        double z1 = 0, z2 = 0;
        bool on = false;
        float Run(float x) {
            const double y = b0 * x + z1;
            z1 = b1 * x - a1 * y + z2;
            z2 = b2 * x - a2 * y;
            return static_cast<float>(y);
        }
    };

    float Denoise(float x);
    void DenoiseBlock();
    void ResetState();

    uint32_t rate_ = 48000;
    VoiceParams p_;

    // RNNoise (always 480 samples @ 48 kHz); block_ = 10 ms at our rate.
    DenoiseState *dn_ = nullptr;
    uint32_t block_ = 480;
    uint32_t fill_ = 0;
    std::vector<float> in_, out_, dry_, up_, den_;
    float prev_in_ = 0, prev_den_ = 0;
    float vad_ = 0;

    // Voice isolation (2.10): RNNoise's voice probability drives a gate that
    // mutes everything between words (claps, keys, clicks). The output is
    // delayed kIsoLook blocks so the gate can open before a word starts.
    static constexpr uint32_t kIsoLook = 2;
    static constexpr uint32_t kIsoSlots = kIsoLook + 1;
    void IsolateBlock();
    std::vector<float> iso_ring_;        // kIsoSlots blocks of denoised audio
    float iso_vad_[kIsoSlots] = {};      // voice probability of each block
    float iso_rms_[kIsoSlots] = {};
    uint32_t iso_w_ = 0;                 // slot of the newest block
    float iso_next_vad_ = 0;             // vad of the frame after the newest
    double iso_gain_ = 1;
    uint32_t iso_hold_ = 0;              // blocks
    double iso_speech_rms_ = 0.05;
    bool iso_was_on_ = false;

    Biquad lowcut_, bass_, presence_, air_;
    VoiceFx fx_;

    // gate
    double gate_env_ = 0, gate_gain_ = 1;
    uint32_t gate_hold_ = 0;
    // compressor
    double comp_env_db_ = -120;
    float comp_gr_ = 0;
    // talking detector
    uint32_t talk_hold_ = 0;
    double talk_env_ = 0;
};
