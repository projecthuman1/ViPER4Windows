#pragma once

// Voice changer for the microphone (2.10), run by VoiceChain after the
// cleanup stages, mono, sample by sample:
//   pitch shift -> ring modulator -> wobble -> bit crusher -> band filter
//   -> drive -> echo -> reverb -> + dry voice -> gain
// Real-time safe: buffers are allocated in Prepare().

#include <cstdint>
#include <vector>

struct VoiceFxParams {
    bool on = false;
    float pitch = 0;      // semitones, -12..12
    float ring_hz = 0;    // ring modulator frequency, 0 = off
    float ring_mix = 1;   // 0..1
    float wobble = 0;     // vibrato depth 0..1
    float crush = 0;      // bit crusher 0..1
    int band = 0;         // 0 none, 1 phone, 2 radio, 3 megaphone, 4 muffled
    float drive = 0;      // distortion 0..1
    float echo_ms = 0;    // 0 = off, up to 1000
    float echo_fb = 0.3f; // 0..0.9
    float echo_mix = 0.4f;
    float reverb = 0;     // 0..1
    float dry = 0;        // original voice mixed back in, 0..1
    float gain_db = 0;
};

class VoiceFx {
public:
    void Prepare(uint32_t rate);  // allocates
    void SetParams(const VoiceFxParams &p);
    void Reset();
    float Run(float x);
    bool On() const { return p_.on; }

    // Current delay of the pitch shifter's read head (samples).
    double PitchDelay() const { return pitch_on_ ? d_ : 0; }

private:
    struct Bq {
        double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
        bool on = false;
        double Run(double x) {
            const double y = b0 * x + z1;
            z1 = b1 * x - a1 * y + z2;
            z2 = b2 * x - a2 * y;
            return y;
        }
    };
    struct Comb {
        std::vector<float> buf;
        uint32_t pos = 0;
        float store = 0;
    };
    struct Allpass {
        std::vector<float> buf;
        uint32_t pos = 0;
    };

    static double Read(const std::vector<float> &buf, uint32_t write, double delay);

    uint32_t rate_ = 48000;
    VoiceFxParams p_;

    // Pitch shifter (SOLA style): one read head moves through a delay line
    // at `ratio`; when it runs out of room it jumps by about a pitch period,
    // to the offset whose waveform matches best, and crossfades.
    void PitchJump();
    std::vector<float> pbuf_;
    uint32_t pw_ = 0;
    bool pitch_on_ = false;
    double ratio_ = 1;
    double d_ = 0, d_old_ = 0;   // read head delays (samples behind write)
    uint32_t xf_ = 0;            // crossfade samples left
    uint32_t xf_len_ = 384;      // overlap (8 ms)
    uint32_t j_lo_ = 576, j_hi_ = 1344;  // jump search range (12..28 ms)
    double d_min_ = 0, d_max_ = 0;

    double ring_phase_ = 0, ring_step_ = 0;

    std::vector<float> wbuf_;  // wobble delay line
    uint32_t ww_ = 0;
    double wob_phase_ = 0, wob_step_ = 0;

    float crush_hold_ = 0;
    uint32_t crush_count_ = 0, crush_every_ = 1;
    double crush_step_ = 0;

    Bq band_[4];
    double drive_k_ = 1, drive_out_ = 1;

    std::vector<float> ebuf_;  // echo
    uint32_t ew_ = 0, edelay_ = 0;

    Comb comb_[4];
    Allpass ap_[2];
    double gain_ = 1;
};
