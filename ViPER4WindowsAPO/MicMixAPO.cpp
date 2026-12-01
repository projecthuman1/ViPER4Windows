#include "MicMixAPO.h"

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

CViPER4WindowsMicMix::CViPER4WindowsMicMix() : CBaseAudioProcessingObject(RegProperties) {}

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
    ViPERLog("[MicMix] LockForProcess ch=%u rate=%u shm=%p\n", channels_, rate_, base_);
    return S_OK;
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
