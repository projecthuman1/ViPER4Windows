#pragma once

#include <BaseAudioProcessingObject.h>
#include <atlbase.h>
#include <atlcom.h>
#include <audioenginebaseapo.h>

#include <vector>

#include "SharedParams.h"
#include "VoiceChain.h"

// {6F1E4B2A-9C3D-4E5F-8A7B-0C1D2E3F4A5B}
DEFINE_GUID(
    CLSID_ViPER4WindowsMicMix,
    0x6f1e4b2a,
    0x9c3d,
    0x4e5f,
    0x8a,
    0x7b,
    0x0c,
    0x1d,
    0x2e,
    0x3f,
    0x4a,
    0x5b
);

// Capture-side APO for a microphone endpoint. It does not run any ViPER DSP:
// it only mixes the audio the ViPER4Windows app publishes in
// VIPER_MICMIX_SHM_NAME (apps from channels set to MIC) into the microphone
// signal, so voice chat / recording apps hear voice + music through the
// normal default microphone.
class __declspec(uuid("6F1E4B2A-9C3D-4E5F-8A7B-0C1D2E3F4A5B")) CViPER4WindowsMicMix
    : public CComObjectRootEx<CComMultiThreadModel>,
      public CComCoClass<CViPER4WindowsMicMix, &CLSID_ViPER4WindowsMicMix>,
      public CBaseAudioProcessingObject,
      public IAudioSystemEffects {
public:
    CViPER4WindowsMicMix();
    ~CViPER4WindowsMicMix();

    DECLARE_POLY_AGGREGATABLE(CViPER4WindowsMicMix)

    BEGIN_COM_MAP(CViPER4WindowsMicMix)
    COM_INTERFACE_ENTRY(IAudioSystemEffects)
    COM_INTERFACE_ENTRY(IAudioProcessingObjectRT)
    COM_INTERFACE_ENTRY(IAudioProcessingObject)
    COM_INTERFACE_ENTRY(IAudioProcessingObjectConfiguration)
    END_COM_MAP()

    DECLARE_PROTECT_FINAL_CONSTRUCT()
    DECLARE_NO_REGISTRY()

    STDMETHOD(GetLatency)(HNSTIME *pTime);
    STDMETHOD(Initialize)(UINT32 cbDataSize, BYTE *pbyData);
    STDMETHOD(LockForProcess)(
        UINT32 u32NumInputConnections,
        APO_CONNECTION_DESCRIPTOR **ppInputConnections,
        UINT32 u32NumOutputConnections,
        APO_CONNECTION_DESCRIPTOR **ppOutputConnections
    );
    STDMETHOD_(void, APOProcess)(
        UINT32 u32NumInputConnections,
        APO_CONNECTION_PROPERTY **ppInputConnections,
        UINT32 u32NumOutputConnections,
        APO_CONNECTION_PROPERTY **ppOutputConnections
    );

    static const CRegAPOProperties<1> RegProperties;

private:
    void TryOpen();
    void Close();
    void TryOpenVoice();
    void ProcessVoice(float *buf, UINT32 frames, UINT32 ch);

    HANDLE map_ = nullptr;
    uint8_t *base_ = nullptr;
    ULONGLONG last_open_attempt_ = 0;

    UINT32 channels_ = 1;
    UINT32 rate_ = 48000;
    double read_pos_ = -1.0;  // in ring frames (monotonic, fractional)

    // Voice effects (VIPER_VOICE_SHM_NAME)
    HANDLE vmap_ = nullptr;
    uint8_t *vbase_ = nullptr;
    ULONGLONG last_voice_open_ = 0;
    uint32_t voice_seq_ = 0xFFFFFFFFu;
    uint32_t voice_id_ = 1;  // nonzero, unique per instance
    VoiceChain voice_;
    VoiceStats vstats_;
    std::vector<float> mono_;
    float in_peak_hold_ = 0, out_peak_hold_ = 0;
};
