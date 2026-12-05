#include "ParametricEQ.h"

#include <algorithm>
#include <cmath>

namespace {
constexpr double kPi = 3.14159265358979323846;
}

void ParametricEQ::SetEnable(const bool enable) {
    if (enable && !enable_) Reset();
    enable_ = enable;
}

void ParametricEQ::SetSamplingRate(const uint32_t rate) {
    if (rate == 0 || rate == rate_) return;
    rate_ = rate;
    Recompute();
    Reset();
}

void ParametricEQ::Configure(const float preamp_db, uint32_t band_count, const Band *bands) {
    band_count = std::min(band_count, kMaxBands);
    preamp_db_ = std::clamp(preamp_db, -40.0f, 20.0f);
    count_ = band_count;
    for (uint32_t i = 0; i < band_count; ++i) bands_[i] = bands[i];
    Recompute();
}

void ParametricEQ::Reset() {
    for (auto &s : state_) s = {};
}

void ParametricEQ::Recompute() {
    preamp_ = std::pow(10.0, preamp_db_ / 20.0);
    const double fs = rate_;
    for (uint32_t i = 0; i < count_; ++i) {
        const Band &b = bands_[i];
        Coef &c = coef_[i];
        const double f = std::clamp(static_cast<double>(b.frequency), 10.0, fs * 0.49);
        const double q = std::clamp(static_cast<double>(b.q), 0.05, 50.0);
        const double gain = std::clamp(static_cast<double>(b.gain_db), -30.0, 30.0);
        const bool gain_type = b.type == PEAK || b.type == LOW_SHELF || b.type == HIGH_SHELF;
        // A peak / shelf with 0 dB does nothing: skip it.
        active_[i] = !(gain_type && std::fabs(gain) < 0.01) && b.frequency < fs * 0.49;
        if (!active_[i]) continue;

        const double A = std::pow(10.0, gain / 40.0);
        const double w = 2 * kPi * f / fs, cw = std::cos(w), sw = std::sin(w);
        const double al = sw / (2 * q);
        double b0, b1, b2, a0, a1, a2;
        switch (b.type) {
            case LOW_SHELF: {
                const double sa = 2 * std::sqrt(A) * al;
                b0 = A * ((A + 1) - (A - 1) * cw + sa);
                b1 = 2 * A * ((A - 1) - (A + 1) * cw);
                b2 = A * ((A + 1) - (A - 1) * cw - sa);
                a0 = (A + 1) + (A - 1) * cw + sa;
                a1 = -2 * ((A - 1) + (A + 1) * cw);
                a2 = (A + 1) + (A - 1) * cw - sa;
                break;
            }
            case HIGH_SHELF: {
                const double sa = 2 * std::sqrt(A) * al;
                b0 = A * ((A + 1) + (A - 1) * cw + sa);
                b1 = -2 * A * ((A - 1) + (A + 1) * cw);
                b2 = A * ((A + 1) + (A - 1) * cw - sa);
                a0 = (A + 1) - (A - 1) * cw + sa;
                a1 = 2 * ((A - 1) - (A + 1) * cw);
                a2 = (A + 1) - (A - 1) * cw - sa;
                break;
            }
            case LOW_PASS:
                b0 = (1 - cw) / 2;
                b1 = 1 - cw;
                b2 = (1 - cw) / 2;
                a0 = 1 + al;
                a1 = -2 * cw;
                a2 = 1 - al;
                break;
            case HIGH_PASS:
                b0 = (1 + cw) / 2;
                b1 = -(1 + cw);
                b2 = (1 + cw) / 2;
                a0 = 1 + al;
                a1 = -2 * cw;
                a2 = 1 - al;
                break;
            case NOTCH:
                b0 = 1;
                b1 = -2 * cw;
                b2 = 1;
                a0 = 1 + al;
                a1 = -2 * cw;
                a2 = 1 - al;
                break;
            case PEAK:
            default:
                b0 = 1 + al * A;
                b1 = -2 * cw;
                b2 = 1 - al * A;
                a0 = 1 + al / A;
                a1 = -2 * cw;
                a2 = 1 - al / A;
                break;
        }
        c.b0 = b0 / a0;
        c.b1 = b1 / a0;
        c.b2 = b2 / a0;
        c.a1 = a1 / a0;
        c.a2 = a2 / a0;
    }
}

void ParametricEQ::Process(float *samples, const uint32_t frames, const uint32_t channels) {
    if (!enable_ || channels == 0) return;
    const uint32_t nch = std::min(channels, kMaxChannels);
    const bool pre = std::fabs(preamp_ - 1.0) > 1e-6;
    if (pre) {
        const auto g = static_cast<float>(preamp_);
        for (uint32_t i = 0; i < frames * channels; ++i) samples[i] *= g;
    }
    for (uint32_t b = 0; b < count_; ++b) {
        if (!active_[b]) continue;
        const Coef c = coef_[b];
        for (uint32_t ch = 0; ch < nch; ++ch) {
            State s = state_[b][ch];
            float *p = samples + ch;
            for (uint32_t i = 0; i < frames; ++i, p += channels) {
                const double x = *p;
                const double y = c.b0 * x + s.z1;
                s.z1 = c.b1 * x - c.a1 * y + s.z2;
                s.z2 = c.b2 * x - c.a2 * y;
                *p = static_cast<float>(y);
            }
            // Flush denormals / recover from NaN.
            if (!std::isfinite(s.z1) || !std::isfinite(s.z2)) s = {};
            if (std::fabs(s.z1) < 1e-30) s.z1 = 0;
            if (std::fabs(s.z2) < 1e-30) s.z2 = 0;
            state_[b][ch] = s;
        }
    }
}
