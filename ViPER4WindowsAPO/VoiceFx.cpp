#include "VoiceFx.h"

#include <algorithm>
#include <cmath>

namespace {
constexpr double kPi = 3.14159265358979323846;
}

void VoiceFx::Prepare(uint32_t rate) {
    rate_ = rate ? rate : 48000;
    xf_len_ = std::max<uint32_t>(16, rate_ * 8 / 1000);
    j_lo_ = std::max<uint32_t>(8, rate_ * 12 / 1000);
    j_hi_ = std::max<uint32_t>(j_lo_ + 8, rate_ * 28 / 1000);
    pbuf_.assign(rate_ / 10 + 4, 0.f);  // 100 ms
    wbuf_.assign(rate_ * 20 / 1000 + 4, 0.f);  // up to 20 ms wobble delay
    ebuf_.assign(rate_ + 4, 0.f);              // 1 s echo
    // Freeverb-style tunings (44.1 kHz) scaled to our rate.
    const uint32_t combs[4] = {1116, 1188, 1277, 1356};
    const uint32_t aps[2] = {556, 441};
    for (int i = 0; i < 4; ++i) {
        comb_[i].buf.assign(std::max<uint32_t>(1, combs[i] * rate_ / 44100), 0.f);
    }
    for (int i = 0; i < 2; ++i) {
        ap_[i].buf.assign(std::max<uint32_t>(1, aps[i] * rate_ / 44100), 0.f);
    }
    Reset();
    SetParams(p_);
}

void VoiceFx::Reset() {
    std::fill(pbuf_.begin(), pbuf_.end(), 0.f);
    std::fill(wbuf_.begin(), wbuf_.end(), 0.f);
    std::fill(ebuf_.begin(), ebuf_.end(), 0.f);
    pw_ = ww_ = ew_ = 0;
    ring_phase_ = wob_phase_ = 0;
    xf_ = 0;
    d_ = d_old_ = (ratio_ > 1 ? d_min_ + j_hi_ : d_min_ + 1);
    crush_hold_ = 0;
    crush_count_ = 0;
    for (auto &b : band_) b.z1 = b.z2 = 0;
    for (auto &c : comb_) {
        std::fill(c.buf.begin(), c.buf.end(), 0.f);
        c.pos = 0;
        c.store = 0;
    }
    for (auto &a : ap_) {
        std::fill(a.buf.begin(), a.buf.end(), 0.f);
        a.pos = 0;
    }
}

void VoiceFx::SetParams(const VoiceFxParams &in) {
    VoiceFxParams p = in;
    p.pitch = std::clamp(p.pitch, -12.f, 12.f);
    p.ring_hz = std::clamp(p.ring_hz, 0.f, 2000.f);
    p.ring_mix = std::clamp(p.ring_mix, 0.f, 1.f);
    p.wobble = std::clamp(p.wobble, 0.f, 1.f);
    p.crush = std::clamp(p.crush, 0.f, 1.f);
    p.band = std::clamp(p.band, 0, 4);
    p.drive = std::clamp(p.drive, 0.f, 1.f);
    p.echo_ms = std::clamp(p.echo_ms, 0.f, 1000.f);
    p.echo_fb = std::clamp(p.echo_fb, 0.f, 0.9f);
    p.echo_mix = std::clamp(p.echo_mix, 0.f, 1.f);
    p.reverb = std::clamp(p.reverb, 0.f, 1.f);
    p.dry = std::clamp(p.dry, 0.f, 1.f);
    p.gain_db = std::clamp(p.gain_db, -24.f, 24.f);
    const bool was_on = p_.on;
    p_ = p;
    if (p_.on && !was_on) Reset();

    const double fs = rate_;
    // Pitch: the read heads move through the window at (1 - ratio) per
    // sample; the delay shrinks when shifting up and grows when shifting down.
    const bool pitch_was_on = pitch_on_;
    ratio_ = std::pow(2.0, p_.pitch / 12.0);
    pitch_on_ = std::fabs(p_.pitch) > 0.01;
    // Room the head needs: the crossfade reads xf_len_ samples ahead and
    // moves (ratio - 1) per sample towards the write position.
    d_min_ = xf_len_ * std::max(ratio_ - 1.0, 1.0) + 2;
    d_max_ = std::min<double>(pbuf_.size() - 4, d_min_ + j_hi_ * 2.0);
    if (pitch_on_ && !pitch_was_on) {
        xf_ = 0;
        d_ = d_old_ = ratio_ > 1 ? d_min_ + j_hi_ : d_min_ + 1;
    }
    d_ = std::clamp(d_, d_min_, d_max_);

    ring_step_ = p_.ring_hz / fs;
    wob_step_ = 5.0 / fs;  // 5 Hz vibrato

    const double bits = 16 - p_.crush * 12;  // 16 .. 4 bits
    crush_step_ = 2.0 / std::pow(2.0, bits);
    crush_every_ = 1 + static_cast<uint32_t>(p_.crush * 7 + 0.5);  // hold 1..8

    // RBJ biquads for the band modes.
    auto hp = [&](Bq &q, double f) {
        const double w = 2 * kPi * f / fs, c = std::cos(w), al = std::sin(w) / (2 * 0.7071);
        const double a0 = 1 + al;
        q = {(1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - al) / a0, 0, 0, true};
    };
    auto lp = [&](Bq &q, double f) {
        const double w = 2 * kPi * f / fs, c = std::cos(w), al = std::sin(w) / (2 * 0.7071);
        const double a0 = 1 + al;
        q = {(1 - c) / 2 / a0, (1 - c) / a0, (1 - c) / 2 / a0, -2 * c / a0, (1 - al) / a0, 0, 0, true};
    };
    auto pk = [&](Bq &q, double f, double db, double Q) {
        const double A = std::pow(10.0, db / 40), w = 2 * kPi * f / fs;
        const double c = std::cos(w), al = std::sin(w) / (2 * Q), a0 = 1 + al / A;
        q = {(1 + al * A) / a0, -2 * c / a0, (1 - al * A) / a0, -2 * c / a0, (1 - al / A) / a0, 0, 0, true};
    };
    for (auto &b : band_) b = Bq{};
    switch (p_.band) {
        case 1:  // phone: 300 - 3400 Hz
            hp(band_[0], 300);
            hp(band_[1], 300);
            lp(band_[2], 3400);
            lp(band_[3], 3400);
            break;
        case 2:  // radio / walkie-talkie
            hp(band_[0], 450);
            hp(band_[1], 450);
            lp(band_[2], 2600);
            pk(band_[3], 1500, 5, 1.0);
            break;
        case 3:  // megaphone: narrow, honky
            hp(band_[0], 700);
            hp(band_[1], 700);
            lp(band_[2], 3800);
            pk(band_[3], 2000, 9, 1.4);
            break;
        case 4:  // muffled (through a wall / underwater)
            lp(band_[0], 550);
            lp(band_[1], 550);
            break;
        default:
            break;
    }
    drive_k_ = 1 + p_.drive * 15;
    drive_out_ = (1 + p_.drive * 2) / drive_k_;
    edelay_ = static_cast<uint32_t>(p_.echo_ms * 0.001 * fs);
    edelay_ = std::min<uint32_t>(edelay_, static_cast<uint32_t>(ebuf_.size()) - 2);
    gain_ = std::pow(10.0, p_.gain_db / 20.0);
}

// Linear interpolation, `delay` samples behind the write position.
double VoiceFx::Read(const std::vector<float> &buf, uint32_t write, double delay) {
    const auto n = static_cast<uint32_t>(buf.size());
    double pos = static_cast<double>(write) - delay;
    while (pos < 0) pos += n;
    const auto i0 = static_cast<uint32_t>(pos) % n;
    const uint32_t i1 = (i0 + 1) % n;
    const double fr = pos - std::floor(pos);
    return buf[i0] + (buf[i1] - buf[i0]) * fr;
}

// Moves the read head by about one pitch period (12..28 ms): back in time
// when shifting up (the head caught up with the input), forward when
// shifting down. Of all jump lengths, takes the one where the waveform at
// the new position best matches what the head is about to play, so the
// crossfade joins two similar waves (no warble, no phase cancellation).
void VoiceFx::PitchJump() {
    const auto n = static_cast<uint32_t>(pbuf_.size());
    const double dir = ratio_ > 1 ? 1.0 : -1.0;
    auto at = [&](double delay) {
        double pos = static_cast<double>(pw_) - std::floor(delay);
        while (pos < 0) pos += n;
        return pbuf_[static_cast<uint32_t>(pos) % n];
    };
    double best = -1e30;
    uint32_t best_j = (j_lo_ + j_hi_) / 2;
    for (uint32_t j = j_lo_; j <= j_hi_; j += 2) {
        const double c = d_ + dir * j;
        if (c - xf_len_ < 1 || c > n - 4) continue;
        double xy = 0, yy = 1e-9;
        for (uint32_t k = 0; k < xf_len_; k += 2) {
            const double x = at(d_ - k), y = at(c - k);
            xy += x * y;
            yy += y * y;
        }
        const double score = xy / std::sqrt(yy);
        if (score > best) {
            best = score;
            best_j = j;
        }
    }
    d_old_ = d_;
    d_ = d_ + dir * best_j;
    xf_ = xf_len_;
}

float VoiceFx::Run(float in) {
    if (!p_.on) return in;
    double v = in;

    if (pitch_on_) {
        const auto n = static_cast<uint32_t>(pbuf_.size());
        pbuf_[pw_] = static_cast<float>(v);
        if (xf_ == 0 && (ratio_ > 1 ? d_ < d_min_ : d_ > d_max_)) PitchJump();
        const double cur = Read(pbuf_, pw_, d_);
        if (xf_ > 0) {
            // Equal-gain crossfade: the two heads were aligned to match.
            const double t = 1.0 - static_cast<double>(xf_) / xf_len_;
            v = Read(pbuf_, pw_, d_old_) * (1 - t) + cur * t;
            d_old_ += 1.0 - ratio_;
            --xf_;
        } else {
            v = cur;
        }
        d_ += 1.0 - ratio_;
        pw_ = (pw_ + 1) % n;
    }

    if (p_.ring_hz > 0) {
        ring_phase_ += ring_step_;
        ring_phase_ -= std::floor(ring_phase_);
        const double m = std::sin(2 * kPi * ring_phase_);
        v = v * (1 - p_.ring_mix) + v * m * p_.ring_mix;
    }

    if (p_.wobble > 0) {
        const auto n = static_cast<uint32_t>(wbuf_.size());
        wbuf_[ww_] = static_cast<float>(v);
        wob_phase_ += wob_step_;
        wob_phase_ -= std::floor(wob_phase_);
        const double ms = 6 + 4 * p_.wobble * std::sin(2 * kPi * wob_phase_);
        v = Read(wbuf_, ww_, ms * 0.001 * rate_);
        ww_ = (ww_ + 1) % n;
    }

    if (p_.crush > 0) {
        if (crush_count_++ % crush_every_ == 0) {
            crush_hold_ = static_cast<float>(std::round(v / crush_step_) * crush_step_);
        }
        v = crush_hold_;
    }

    for (auto &b : band_) {
        if (b.on) v = b.Run(v);
    }

    if (p_.drive > 0) v = std::tanh(drive_k_ * v) * drive_out_;

    if (edelay_ > 0) {
        const auto n = static_cast<uint32_t>(ebuf_.size());
        const double d = Read(ebuf_, ew_, edelay_);
        ebuf_[ew_] = static_cast<float>(v + d * p_.echo_fb);
        ew_ = (ew_ + 1) % n;
        v += d * p_.echo_mix;
    }

    if (p_.reverb > 0) {
        double acc = 0;
        for (auto &c : comb_) {
            const float out = c.buf[c.pos];
            c.store = out * 0.8f + c.store * 0.2f;  // damping
            c.buf[c.pos] = static_cast<float>(v * 0.25 + c.store * 0.84);
            c.pos = (c.pos + 1) % c.buf.size();
            acc += out;
        }
        for (auto &a : ap_) {
            const float b = a.buf[a.pos];
            const double out = -acc + b;
            a.buf[a.pos] = static_cast<float>(acc + b * 0.5);
            a.pos = (a.pos + 1) % a.buf.size();
            acc = out;
        }
        v = v * (1 - 0.5 * p_.reverb) + acc * p_.reverb;
    }

    v = v + in * p_.dry;
    v *= gain_;
    if (!std::isfinite(v)) {
        Reset();
        v = 0;
    }
    return static_cast<float>(v);
}
