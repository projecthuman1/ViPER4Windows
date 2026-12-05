#pragma once

#include <array>
#include <cstdint>

// Static parametric EQ (Equalizer APO / AutoEq style): up to kMaxBands
// filters with free frequency, Q and gain, plus a preamp. RBJ cookbook
// biquads; Q means the same as in Equalizer APO ("LSC"/"HSC" shelves use the
// centre frequency and Q).
class ParametricEQ {
public:
    static constexpr uint32_t kMaxBands = 20;
    static constexpr uint32_t kMaxChannels = 8;

    enum Type : int32_t {
        PEAK = 0,
        LOW_SHELF = 1,
        HIGH_SHELF = 2,
        LOW_PASS = 3,   // "high cut"
        HIGH_PASS = 4,  // "low cut"
        NOTCH = 5,
    };

    struct Band {
        int32_t type = PEAK;
        float frequency = 1000.0f;
        float q = 1.0f;
        float gain_db = 0.0f;
    };

    void SetEnable(bool enable);
    bool GetEnable() const { return enable_; }
    void SetSamplingRate(uint32_t rate);
    // Applies all settings at once (recomputes coefficients; keeps filter
    // state so changes don't click).
    void Configure(float preamp_db, uint32_t band_count, const Band *bands);
    void Reset();

    // Applies a settings struct with enable, preamp, band_count and
    // bands[] {type, frequency, q, gain} (V4WParametricEq).
    template <class P>
    void ApplyFrom(const P &p) {
        Band b[kMaxBands];
        const uint32_t n = p.band_count < kMaxBands ? p.band_count : kMaxBands;
        for (uint32_t i = 0; i < n; ++i) {
            b[i].type = p.bands[i].type;
            b[i].frequency = p.bands[i].frequency;
            b[i].q = p.bands[i].q;
            b[i].gain_db = p.bands[i].gain;
        }
        Configure(p.preamp, n, b);
        SetEnable(p.enable);
    }
    // Interleaved; channels past kMaxChannels pass through.
    void Process(float *samples, uint32_t frames, uint32_t channels);

private:
    struct Coef {
        double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    };
    struct State {
        double z1 = 0, z2 = 0;
    };

    void Recompute();

    bool enable_ = false;
    uint32_t rate_ = 48000;
    float preamp_db_ = 0;
    double preamp_ = 1.0;
    uint32_t count_ = 0;
    std::array<Band, kMaxBands> bands_{};
    std::array<Coef, kMaxBands> coef_{};
    std::array<bool, kMaxBands> active_{};
    std::array<std::array<State, kMaxChannels>, kMaxBands> state_{};
};
