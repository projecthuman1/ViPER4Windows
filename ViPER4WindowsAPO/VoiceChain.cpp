#include "VoiceChain.h"

#include <algorithm>
#include <cmath>

#include "third_party/rnnoise/include/rnnoise.h"

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr uint32_t kRnFrame = 480;  // RNNoise frame at 48 kHz

inline double DbToLin(double db) { return std::pow(10.0, db / 20.0); }
inline double LinToDb(double v) { return 20.0 * std::log10(v > 1e-9 ? v : 1e-9); }
inline double Coef(double ms, uint32_t rate) {
    return std::exp(-1.0 / (0.001 * ms * rate));
}
}  // namespace

VoiceChain::~VoiceChain() { Release(); }

void VoiceChain::Release() {
    if (dn_) rnnoise_destroy(dn_);
    dn_ = nullptr;
}

void VoiceChain::Prepare(uint32_t rate) {
    Release();
    rate_ = rate ? rate : 48000;
    if (rate_ % 100 == 0 && rate_ >= 8000 && rate_ <= 192000) {
        block_ = rate_ / 100;
        dn_ = rnnoise_create(nullptr);
    } else {
        block_ = 0;
    }
    const size_t b = block_ ? block_ : 1;
    in_.assign(b, 0.f);
    out_.assign(b, 0.f);
    dry_.assign(b, 0.f);
    up_.assign(kRnFrame, 0.f);
    den_.assign(kRnFrame, 0.f);
    iso_ring_.assign(b * kIsoSlots, 0.f);
    fx_.Prepare(rate_);
    ResetState();
    SetParams(p_);
}

void VoiceChain::ResetState() {
    fill_ = 0;
    std::fill(in_.begin(), in_.end(), 0.f);
    std::fill(out_.begin(), out_.end(), 0.f);
    std::fill(dry_.begin(), dry_.end(), 0.f);
    prev_in_ = prev_den_ = 0;
    vad_ = 0;
    iso_was_on_ = false;
    iso_next_vad_ = 0;
    for (Biquad *q : {&lowcut_, &bass_, &presence_, &air_}) q->z1 = q->z2 = 0;
    gate_env_ = 0;
    gate_gain_ = 1;
    gate_hold_ = 0;
    comp_env_db_ = -120;
    comp_gr_ = 0;
    talk_hold_ = 0;
    talk_env_ = 0;
}

void VoiceChain::SetParams(const VoiceParams &p) {
    p_ = p;
    const double fs = rate_;
    // RBJ cookbook filters.
    auto hp = [&](Biquad &q, double f) {
        q.on = f > 0 && f < fs * 0.45;
        if (!q.on) return;
        const double w = 2 * kPi * f / fs, c = std::cos(w), s = std::sin(w);
        const double al = s / (2 * 0.7071), a0 = 1 + al;
        q.b0 = (1 + c) / 2 / a0;
        q.b1 = -(1 + c) / a0;
        q.b2 = (1 + c) / 2 / a0;
        q.a1 = -2 * c / a0;
        q.a2 = (1 - al) / a0;
    };
    auto shelf = [&](Biquad &q, double f, double db, bool high) {
        q.on = std::fabs(db) > 0.05 && f < fs * 0.45;
        if (!q.on) return;
        const double A = std::pow(10.0, db / 40), w = 2 * kPi * f / fs;
        const double c = std::cos(w), s = std::sin(w);
        const double al = s / 2 * std::sqrt(2.0);  // slope 1
        const double sa = 2 * std::sqrt(A) * al;
        double b0, b1, b2, a0, a1, a2;
        if (!high) {
            b0 = A * ((A + 1) - (A - 1) * c + sa);
            b1 = 2 * A * ((A - 1) - (A + 1) * c);
            b2 = A * ((A + 1) - (A - 1) * c - sa);
            a0 = (A + 1) + (A - 1) * c + sa;
            a1 = -2 * ((A - 1) + (A + 1) * c);
            a2 = (A + 1) + (A - 1) * c - sa;
        } else {
            b0 = A * ((A + 1) + (A - 1) * c + sa);
            b1 = -2 * A * ((A - 1) + (A + 1) * c);
            b2 = A * ((A + 1) + (A - 1) * c - sa);
            a0 = (A + 1) - (A - 1) * c + sa;
            a1 = 2 * ((A - 1) - (A + 1) * c);
            a2 = (A + 1) - (A - 1) * c - sa;
        }
        q.b0 = b0 / a0;
        q.b1 = b1 / a0;
        q.b2 = b2 / a0;
        q.a1 = a1 / a0;
        q.a2 = a2 / a0;
    };
    auto peak = [&](Biquad &q, double f, double db, double Q) {
        q.on = std::fabs(db) > 0.05 && f < fs * 0.45;
        if (!q.on) return;
        const double A = std::pow(10.0, db / 40), w = 2 * kPi * f / fs;
        const double c = std::cos(w), al = std::sin(w) / (2 * Q);
        const double a0 = 1 + al / A;
        q.b0 = (1 + al * A) / a0;
        q.b1 = -2 * c / a0;
        q.b2 = (1 - al * A) / a0;
        q.a1 = -2 * c / a0;
        q.a2 = (1 - al / A) / a0;
    };
    hp(lowcut_, p.eq ? p.eq_lowcut_hz : 0);
    shelf(bass_, 150, p.eq ? p.eq_bass_db : 0, false);
    peak(presence_, 3500, p.eq ? p.eq_presence_db : 0, 1.0);
    shelf(air_, 10000, p.eq ? p.eq_air_db : 0, true);
}

// One 10 ms block: resample to 480 @ 48 kHz, RNNoise, back to block_.
// RNNoise's output lags its input by one frame, so the dry signal used for
// "amount" < 1 is the previous block.
void VoiceChain::DenoiseBlock() {
    const uint32_t n = block_;
    for (uint32_t j = 0; j < kRnFrame; ++j) {
        const double pos = (j + 1) * static_cast<double>(n) / kRnFrame - 1.0;
        const int i0 = static_cast<int>(std::floor(pos));
        const double t = pos - i0;
        const float a = i0 < 0 ? prev_in_ : in_[i0];
        const float b = in_[std::min<int>(i0 + 1, n - 1)];
        up_[j] = static_cast<float>((a + (b - a) * t) * 32768.0);
    }
    prev_in_ = in_[n - 1];
    vad_ = rnnoise_process_frame(dn_, den_.data(), up_.data());
    const float amt = std::clamp(p_.ns_amount, 0.f, 1.f);
    for (uint32_t i = 0; i < n; ++i) {
        const double pos = (i + 1) * static_cast<double>(kRnFrame) / n - 1.0;
        const int j0 = static_cast<int>(std::floor(pos));
        const double t = pos - j0;
        const float a = j0 < 0 ? prev_den_ : den_[j0];
        const float b = den_[std::min<int>(j0 + 1, kRnFrame - 1)];
        const float wet = static_cast<float>((a + (b - a) * t) / 32768.0);
        out_[i] = wet * amt + dry_[i] * (1 - amt);
    }
    prev_den_ = den_[kRnFrame - 1];
    // Before dry_ moves on: it is the input frame whose denoised audio is in
    // out_ now.
    if (p_.ns_isolate) {
        IsolateBlock();
    } else {
        iso_was_on_ = false;
    }
    std::copy(in_.begin(), in_.end(), dry_.begin());
}

// out_ holds the newest denoised block, whose voice probability is the vad
// RNNoise returned for the previous frame (its output lags by one frame); vad_
// is already the next frame's. Replaces out_ with the block kIsoLook blocks
// older, gated.
void VoiceChain::IsolateBlock() {
    const uint32_t n = block_;
    if (!iso_was_on_) {
        std::fill(iso_ring_.begin(), iso_ring_.end(), 0.f);
        std::fill(std::begin(iso_vad_), std::end(iso_vad_), 0.f);
        std::fill(std::begin(iso_rms_), std::end(iso_rms_), 0.f);
        iso_gain_ = 0;
        iso_hold_ = 0;
        iso_was_on_ = true;
    }
    constexpr double kFloor = 0.001;          // -60 dB
    constexpr float kVoice = 0.5f, kNoVoice = 0.2f;
    constexpr uint32_t kHoldBlocks = 10;      // 100 ms: word endings

    // Store the newest block.
    iso_w_ = (iso_w_ + 1) % kIsoSlots;
    float *slot = iso_ring_.data() + static_cast<size_t>(iso_w_) * n;
    double e = 0;
    for (uint32_t i = 0; i < n; ++i) {
        slot[i] = out_[i];
        e += static_cast<double>(out_[i]) * out_[i];
    }
    iso_rms_[iso_w_] = static_cast<float>(std::sqrt(e / n));
    iso_vad_[iso_w_] = iso_next_vad_;
    iso_next_vad_ = vad_;

    // Emit the oldest one.
    const uint32_t o = (iso_w_ + 1) % kIsoSlots;
    const uint32_t o2 = (o + 1) % kIsoSlots;  // the block after it
    // Voice frames from this block on (this one, the lookahead ones and the
    // frame RNNoise just analysed). A word gives several in a row; a clap or
    // a knock that half-fools RNNoise gives one short blip.
    // Words start quietly, so RNNoise is unsure for a frame or two: count
    // frames that are probably voice (>= 0.3) and want one that clearly is.
    int likely = vad_ >= 0.3f ? 1 : 0;
    float vmax = vad_;
    for (uint32_t k = 0; k < kIsoSlots; ++k) {
        const float v = iso_vad_[(o + k) % kIsoSlots];
        likely += v >= 0.3f;
        vmax = std::max(vmax, v);
    }
    const int voice_frames = vmax >= 0.6f ? likely : 0;
    const float v0 = iso_vad_[o];
    const double rms0 = iso_rms_[o];
    const bool open_now = iso_gain_ > 0.5;

    if (v0 >= 0.8f && rms0 > 1e-4) iso_speech_rms_ += 0.03 * (rms0 - iso_speech_rms_);

    double target = kFloor;
    bool hard = false;
    if (voice_frames >= 2 || (v0 >= kVoice && open_now)) {
        target = 1;
        iso_hold_ = kHoldBlocks;
        // A loud non-voice sound right before a word (a clap, then talking)
        // still gets muted.
        if (v0 < kNoVoice && rms0 > iso_speech_rms_ * 1.5) {
            target = kFloor;
            hard = true;
        }
    } else if (iso_hold_ > 0) {
        --iso_hold_;
        target = 1;
        // Between words: anything that is not clearly voice and louder than
        // a fading word ending is a clap / knock / key.
        const bool loud0 = v0 < kVoice && rms0 > iso_speech_rms_ * 0.5;
        const bool loud1 = iso_vad_[o2] < kVoice && iso_rms_[o2] > iso_speech_rms_ * 0.5;
        if (loud0 || loud1) {
            target = kFloor;
            hard = true;
            iso_hold_ = 0;
        }
    }

    const double g0 = iso_gain_;
    double g1 = target;
    uint32_t ramp = n;
    if (target < g0) {
        if (hard) {
            ramp = std::min<uint32_t>(n, rate_ / 1000 + 1);  // ~1 ms
        } else {
            g1 = std::max(target, g0 * 0.5);  // release: -6 dB per 10 ms
        }
    } else {
        ramp = std::min<uint32_t>(n, rate_ / 200 + 1);  // open in ~5 ms
    }
    const float *src = iso_ring_.data() + static_cast<size_t>(o) * n;
    for (uint32_t i = 0; i < n; ++i) {
        const double g = i < ramp ? g0 + (g1 - g0) * (i + 1) / ramp : g1;
        out_[i] = static_cast<float>(src[i] * g);
    }
    iso_gain_ = g1;
}

// Sample in, sample out, delayed by one block.
inline float VoiceChain::Denoise(float x) {
    const float y = out_[fill_];
    in_[fill_] = x;
    if (++fill_ == block_) {
        fill_ = 0;
        DenoiseBlock();
    }
    return y;
}

void VoiceChain::Process(float *x, uint32_t n, VoiceStats &st) {
    float in_peak = 0, out_peak = 0;
    for (uint32_t i = 0; i < n; ++i) in_peak = std::max(in_peak, std::fabs(x[i]));
    st.in_peak = in_peak;

    const bool ns = p_.enabled && p_.ns && dn_;
    st.ns_active = ns;

    const double g_att = Coef(1, rate_), g_rel = Coef(120, rate_);
    const double gate_open_thr = DbToLin(p_.gate_threshold_db);
    const double gate_close_thr = gate_open_thr * 0.5;  // 6 dB hysteresis
    const double gg_att = Coef(2, rate_), gg_rel = Coef(80, rate_);
    const uint32_t gate_hold = rate_ / 6;  // ~170 ms
    const double c_att = Coef(5, rate_), c_rel = Coef(150, rate_);
    const double makeup = DbToLin(p_.comp_makeup_db);
    const double out_gain = DbToLin(p_.out_gain_db);
    const double ratio = std::max(1.0f, p_.comp_ratio);
    const double talk_thr = DbToLin(p_.gate ? p_.gate_threshold_db : -45.0);
    const uint32_t talk_hold = rate_ * 2 / 5;  // 400 ms
    float max_gr = 0;
    double min_gate = 1;

    for (uint32_t i = 0; i < n; ++i) {
        double v = x[i];
        if (p_.enabled) {
            if (ns) v = Denoise(static_cast<float>(v));
            if (lowcut_.on) v = lowcut_.Run(static_cast<float>(v));

            if (p_.gate) {
                const double a = std::fabs(v);
                gate_env_ = a > gate_env_ ? a + g_att * (gate_env_ - a)
                                          : a + g_rel * (gate_env_ - a);
                double target = gate_gain_ > 0.5 ? 1.0 : 0.0;
                if (gate_env_ >= gate_open_thr) {
                    target = 1.0;
                    gate_hold_ = gate_hold;
                } else if (gate_env_ < gate_close_thr) {
                    if (gate_hold_ > 0) {
                        --gate_hold_;
                        target = 1.0;
                    } else {
                        target = 0.0;
                    }
                }
                const double c = target > gate_gain_ ? gg_att : gg_rel;
                gate_gain_ = target + c * (gate_gain_ - target);
                v *= gate_gain_;
                min_gate = std::min(min_gate, gate_gain_);
            } else {
                gate_gain_ = 1;
            }

            if (bass_.on) v = bass_.Run(static_cast<float>(v));
            if (presence_.on) v = presence_.Run(static_cast<float>(v));
            if (air_.on) v = air_.Run(static_cast<float>(v));

            if (p_.comp) {
                const double lv = LinToDb(std::fabs(v));
                comp_env_db_ = lv > comp_env_db_ ? lv + c_att * (comp_env_db_ - lv)
                                                 : lv + c_rel * (comp_env_db_ - lv);
                const double over = comp_env_db_ - p_.comp_threshold_db;
                const double gr = over > 0 ? over * (1 - 1 / ratio) : 0;
                comp_gr_ = static_cast<float>(gr);
                max_gr = std::max(max_gr, comp_gr_);
                v *= DbToLin(-gr) * makeup;
            }
            if (fx_.On()) v = fx_.Run(static_cast<float>(v));
            v *= out_gain;
            // Soft safety limit (keeps peaks below 0 dBFS).
            if (v > 0.95) v = 0.95 + 0.05 * std::tanh((v - 0.95) / 0.05);
            else if (v < -0.95) v = -0.95 + 0.05 * std::tanh((v + 0.95) / 0.05);
            x[i] = static_cast<float>(v);
        }
        const double a = std::fabs(x[i]);
        out_peak = std::max(out_peak, static_cast<float>(a));
        talk_env_ = a > talk_env_ ? a : a + g_rel * (talk_env_ - a);
    }

    // Talking: RNNoise's voice probability when it runs, else the level.
    const bool voice = ns ? (vad_ > 0.6f && talk_env_ > talk_thr * 0.5) : talk_env_ > talk_thr;
    if (voice) {
        talk_hold_ = talk_hold;
    } else {
        talk_hold_ = talk_hold_ > n ? talk_hold_ - n : 0;
    }
    st.out_peak = out_peak;
    st.vad = ns ? vad_ : (voice ? 1.f : 0.f);
    st.gate_gain = p_.enabled && p_.gate ? static_cast<float>(min_gate) : 1.f;
    st.comp_gr_db = p_.enabled && p_.comp ? max_gr : 0.f;
    st.talking = talk_hold_ > 0;
}
