#include "MicMixAPO.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#include "ViPERLog.h"

const CRegAPOProperties<1> CViPER4WindowsMicMix::RegProperties(
    CLSID_ViPER4WindowsMicMix,
    L"ViPER4Windows Mic Mix",
    L"Copyright ViPER4Windows",
    1,
    0,
    __uuidof(IAudioProcessingObject),
    static_cast<APO_FLAG>(
        APO_FLAG_SAMPLESPERFRAME_MUST_MATCH | APO_FLAG_FRAMESPERSECOND_MUST_MATCH
        | APO_FLAG_BITSPERSAMPLE_MUST_MATCH | APO_FLAG_INPLACE
    )
);

namespace {
// Target distance between the app's write position and our read position.
// The app writes in ~5 ms bursts; 40 ms keeps it glitch-free.
constexpr double kTargetLatencyFrames = kMicMixRate * 0.040;
constexpr double kMaxLatencyFrames = kMicMixRate * 0.150;
}  // namespace

namespace {
volatile LONG g_next_voice_id = 0;
}

CViPER4WindowsMicMix::CViPER4WindowsMicMix()
    : CBaseAudioProcessingObject(RegProperties),
      voice_id_(static_cast<uint32_t>(InterlockedIncrement(&g_next_voice_id)) |
                (GetCurrentProcessId() << 16)) {}

CViPER4WindowsMicMix::~CViPER4WindowsMicMix() {
    Close();
}

STDMETHODIMP CViPER4WindowsMicMix::GetLatency(HNSTIME *pTime) {
    if (!pTime) return E_POINTER;
    *pTime = 0;
    return S_OK;
}

STDMETHODIMP CViPER4WindowsMicMix::Initialize(UINT32 cbDataSize, BYTE *pbyData) {
    if (cbDataSize == 0 && pbyData == nullptr) {
        return CBaseAudioProcessingObject::Initialize(cbDataSize, pbyData);
    }
    if (pbyData == nullptr) return E_POINTER;
    if (cbDataSize >= sizeof(APOInitSystemEffects)) {
        auto *p = reinterpret_cast<APOInitSystemEffects *>(pbyData);
        return CBaseAudioProcessingObject::Initialize(
            sizeof(APOInitBaseStruct), reinterpret_cast<BYTE *>(&p->APOInit)
        );
    }
    return CBaseAudioProcessingObject::Initialize(cbDataSize, pbyData);
}

STDMETHODIMP CViPER4WindowsMicMix::LockForProcess(
    UINT32 u32NumInputConnections,
    APO_CONNECTION_DESCRIPTOR **ppInputConnections,
    UINT32 u32NumOutputConnections,
    APO_CONNECTION_DESCRIPTOR **ppOutputConnections
) {
    HRESULT hr = CBaseAudioProcessingObject::LockForProcess(
        u32NumInputConnections, ppInputConnections, u32NumOutputConnections,
        ppOutputConnections
    );
    if (FAILED(hr)) return hr;
    UNCOMPRESSEDAUDIOFORMAT fmt;
    if (SUCCEEDED(ppInputConnections[0]->pFormat->GetUncompressedAudioFormat(&fmt))) {
        channels_ = fmt.dwSamplesPerFrame ? fmt.dwSamplesPerFrame : 1;
        rate_ = fmt.fFramesPerSecond > 0 ? static_cast<UINT32>(fmt.fFramesPerSecond) : 48000;
    }
    read_pos_ = -1.0;
    last_open_attempt_ = 0;
    TryOpen();
    // Voice effects: allocate everything now, never in APOProcess.
    UINT32 max_frames = ppInputConnections[0]->u32MaxFrameCount;
    if (max_frames == 0 || max_frames > 192000) max_frames = 192000;
    mono_.assign(max_frames, 0.f);
    voice_.Prepare(rate_);
    voice_seq_ = 0xFFFFFFFFu;
    last_voice_open_ = 0;
    TryOpenVoice();
    ViPERLog("[MicMix] LockForProcess ch=%u rate=%u shm=%p voice=%p ns=%d\n", channels_, rate_,
             base_, vbase_, voice_.NsSupported() ? 1 : 0);
    return S_OK;
}

void CViPER4WindowsMicMix::TryOpenVoice() {
    if (vbase_) return;
    ULONGLONG now = GetTickCount64();
    if (last_voice_open_ != 0 && now - last_voice_open_ < 1000) return;
    last_voice_open_ = now;
    vmap_ = OpenFileMappingW(FILE_MAP_READ | FILE_MAP_WRITE, FALSE, VIPER_VOICE_SHM_NAME);
    if (!vmap_) return;
    vbase_ = static_cast<uint8_t *>(
        MapViewOfFile(vmap_, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, kVoiceShmSize)
    );
    if (!vbase_) {
        CloseHandle(vmap_);
        vmap_ = nullptr;
    }
}

// Runs the voice effects on the microphone signal (before Mic Mix adds any
// app audio) and publishes levels / voice activity / the monitor copy.
void CViPER4WindowsMicMix::ProcessVoice(float *buf, UINT32 frames, UINT32 ch) {
    if (!vbase_) TryOpenVoice();
    auto *vh = reinterpret_cast<V4WVoiceHeader *>(vbase_);
    if (!vh || vh->magic != VIPER_SHM_MAGIC || vh->version != kVoiceVersion) return;
    if (frames == 0 || frames > mono_.size() || ch == 0) return;

    if (vh->params_seq != voice_seq_) {
        voice_seq_ = vh->params_seq;
        VoiceParams p;
        p.enabled = vh->enabled != 0;
        p.ns = vh->ns_enabled != 0;
        p.ns_amount = vh->ns_amount;
        p.ns_isolate = vh->ns_isolate != 0;
        p.gate = vh->gate_enabled != 0;
        p.gate_threshold_db = vh->gate_threshold_db;
        p.comp = vh->comp_enabled != 0;
        p.comp_threshold_db = vh->comp_threshold_db;
        p.comp_ratio = vh->comp_ratio;
        p.comp_makeup_db = vh->comp_makeup_db;
        p.eq = vh->eq_enabled != 0;
        p.eq_lowcut_hz = vh->eq_lowcut_hz;
        p.eq_bass_db = vh->eq_bass_db;
        p.eq_presence_db = vh->eq_presence_db;
        p.eq_air_db = vh->eq_air_db;
        p.out_gain_db = vh->out_gain_db;
        voice_.SetParams(p);
        VoiceFxParams fx;
        fx.on = vh->fx_enabled != 0;
        fx.pitch = vh->fx_pitch;
        fx.ring_hz = vh->fx_ring_hz;
        fx.ring_mix = vh->fx_ring_mix;
        fx.wobble = vh->fx_wobble;
        fx.crush = vh->fx_crush;
        fx.band = static_cast<int>(vh->fx_band);
        fx.drive = vh->fx_drive;
        fx.echo_ms = vh->fx_echo_ms;
        fx.echo_fb = vh->fx_echo_fb;
        fx.echo_mix = vh->fx_echo_mix;
        fx.reverb = vh->fx_reverb;
        fx.dry = vh->fx_dry;
        fx.gain_db = vh->fx_gain_db;
        voice_.SetFx(fx);
    }
    const bool enabled = vh->enabled != 0;

    // Downmix to mono (array mics / stereo mics), process, write back.
    float *m = mono_.data();
    if (ch == 1) {
        memcpy(m, buf, frames * sizeof(float));
    } else {
        const float k = 1.0f / ch;
        for (UINT32 f = 0; f < frames; ++f) {
            float s = 0;
            for (UINT32 c = 0; c < ch; ++c) s += buf[static_cast<size_t>(f) * ch + c];
            m[f] = s * k;
        }
    }
    voice_.Process(m, frames, vstats_);
    if (enabled) {
        for (UINT32 f = 0; f < frames; ++f) {
            for (UINT32 c = 0; c < ch; ++c) buf[static_cast<size_t>(f) * ch + c] = m[f];
        }
    }

    // Peaks decay ~ -20 dB/s so the app's 50 ms polling sees every burst.
    const float decay = static_cast<float>(std::pow(0.1, static_cast<double>(frames) / rate_));
    in_peak_hold_ = (std::max)(vstats_.in_peak, in_peak_hold_ * decay);
    out_peak_hold_ = (std::max)(vstats_.out_peak, out_peak_hold_ * decay);

    // Each app recording the mic gets its own APO instance, all processing the
    // same voice. Only one (the owner) publishes, otherwise the monitor ring
    // would be written twice as fast and play back garbled. Ownership moves
    // on when the owner stops for 300 ms.
    const ULONGLONG now64 = GetTickCount64();
    const uint32_t now = static_cast<uint32_t>(now64);
    auto *owner = reinterpret_cast<volatile LONG *>(&vh->apo_owner);
    const LONG cur = *owner;
    bool mine = cur == static_cast<LONG>(voice_id_);
    if (!mine && (cur == 0 || now - vh->apo_owner_tick > 300)) {
        mine = InterlockedCompareExchange(owner, static_cast<LONG>(voice_id_), cur) == cur;
    }
    if (!mine) return;
    vh->apo_owner_tick = now;

    vh->apo_heartbeat = now64;
    vh->apo_rate = rate_;
    vh->apo_channels = ch;
    vh->in_peak = in_peak_hold_;
    vh->out_peak = out_peak_hold_;
    vh->vad = vstats_.vad;
    vh->gate_gain = vstats_.gate_gain;
    vh->comp_gr_db = vstats_.comp_gr_db;
    vh->ns_active = vstats_.ns_active ? 1 : 0;
    vh->talking = vstats_.talking ? 1 : 0;

    if (vh->monitor_enabled) {
        auto *ring = reinterpret_cast<float *>(vbase_ + kVoiceHeaderSize);
        const uint32_t cap = kVoiceMonitorCapacity;
        int64_t w = vh->mon_write_pos;
        if (vh->mon_rate != rate_) {
            vh->mon_capacity = cap;
            vh->mon_rate = rate_;
        }
        for (UINT32 f = 0; f < frames; ++f) ring[(w + f) % cap] = m[f];
        vh->mon_write_pos = w + frames;
    }
}

void CViPER4WindowsMicMix::TryOpen() {
    if (base_) return;
    ULONGLONG now = GetTickCount64();
    if (last_open_attempt_ != 0 && now - last_open_attempt_ < 1000) return;
    last_open_attempt_ = now;
    map_ = OpenFileMappingW(FILE_MAP_READ | FILE_MAP_WRITE, FALSE, VIPER_MICMIX_SHM_NAME);
    if (!map_) return;
    base_ = static_cast<uint8_t *>(
        MapViewOfFile(map_, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, kMicMixShmSize)
    );
    if (!base_) {
        CloseHandle(map_);
        map_ = nullptr;
    }
}

void CViPER4WindowsMicMix::Close() {
    if (base_) UnmapViewOfFile(base_);
    if (map_) CloseHandle(map_);
    base_ = nullptr;
    map_ = nullptr;
    if (vbase_) UnmapViewOfFile(vbase_);
    if (vmap_) CloseHandle(vmap_);
    vbase_ = nullptr;
    vmap_ = nullptr;
    voice_.Release();
}

#pragma AVRT_CODE_BEGIN
STDMETHODIMP_(void)
CViPER4WindowsMicMix::APOProcess(
    UINT32 u32NumInputConnections,
    APO_CONNECTION_PROPERTY **ppInputConnections,
    UINT32 u32NumOutputConnections,
    APO_CONNECTION_PROPERTY **ppOutputConnections
) {
    if (u32NumInputConnections == 0 || u32NumOutputConnections == 0) return;
    APO_CONNECTION_PROPERTY *in = ppInputConnections[0];
    APO_CONNECTION_PROPERTY *out = ppOutputConnections[0];
    const UINT32 frames = in->u32ValidFrameCount;
    auto *pin = reinterpret_cast<float *>(in->pBuffer);
    auto *pout = reinterpret_cast<float *>(out->pBuffer);
    const UINT32 ch = channels_;

    if (in->u32BufferFlags == BUFFER_SILENT) {
        memset(pout, 0, static_cast<size_t>(frames) * ch * sizeof(float));
    } else if (pout != pin) {
        memcpy(pout, pin, static_cast<size_t>(frames) * ch * sizeof(float));
    }

    ProcessVoice(pout, frames, ch);

    if (!base_) TryOpen();
    auto *hdr = reinterpret_cast<V4WMicMixHeader *>(base_);
    bool mixed = false;
    if (hdr && hdr->magic == VIPER_SHM_MAGIC && hdr->version == VIPER_FORMAT_VERSION) {
        hdr->apo_heartbeat = GetTickCount64();
        hdr->apo_rate = rate_;
        hdr->apo_channels = ch;

        const float voice = hdr->voice_gain;
        if (voice != 1.0f) {
            for (size_t i = 0; i < static_cast<size_t>(frames) * ch; ++i) pout[i] *= voice;
        }

        if (hdr->enabled && frames > 0) {
            const int64_t write = hdr->write_pos;
            const double step = static_cast<double>(kMicMixRate) / rate_;
            const double need = frames * step + 2;
            double avail = static_cast<double>(write) - read_pos_;
            if (read_pos_ < 0 || avail < need || avail > kMaxLatencyFrames) {
                // (Re)start or drifted too far: jump to the target latency.
                read_pos_ = static_cast<double>(write) - kTargetLatencyFrames;
                if (read_pos_ < 0) read_pos_ = 0;
                avail = static_cast<double>(write) - read_pos_;
            }
            if (avail >= need) {
                const auto *ring = reinterpret_cast<const float *>(base_ + kMicMixHeaderSize);
                const uint32_t cap = hdr->capacity ? hdr->capacity : kMicMixCapacityFrames;
                const float g = hdr->music_gain;
                for (UINT32 f = 0; f < frames; ++f) {
                    const double pos = read_pos_ + f * step;
                    const int64_t i0 = static_cast<int64_t>(pos);
                    const float frac = static_cast<float>(pos - static_cast<double>(i0));
                    const float *a = ring + (i0 % cap) * kMicMixChannels;
                    const float *b = ring + ((i0 + 1) % cap) * kMicMixChannels;
                    const float l = (a[0] + (b[0] - a[0]) * frac) * g;
                    const float r = (a[1] + (b[1] - a[1]) * frac) * g;
                    float *o = pout + static_cast<size_t>(f) * ch;
                    if (ch == 1) {
                        o[0] += 0.5f * (l + r);
                    } else {
                        o[0] += l;
                        o[1] += r;
                    }
                }
                read_pos_ += frames * step;
                mixed = true;
            }
        } else {
            read_pos_ = -1.0;
        }
    }

    if (mixed) {
        for (size_t i = 0; i < static_cast<size_t>(frames) * ch; ++i) {
            float v = pout[i];
            pout[i] = v > 1.0f ? 1.0f : (v < -1.0f ? -1.0f : v);
        }
    }

    out->u32ValidFrameCount = frames;
    out->u32BufferFlags = (mixed || in->u32BufferFlags != BUFFER_SILENT) ? BUFFER_VALID
                                                                        : BUFFER_SILENT;
}
#pragma AVRT_CODE_END
