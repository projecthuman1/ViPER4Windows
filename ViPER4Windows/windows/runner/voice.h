#pragma once

#include <flutter/binary_messenger.h>

// Registers the "v4w/voice" MethodChannel.
//
// Creates the Voice shared memory (VIPER_VOICE_SHM_NAME) that the Mic Mix APO
// reads its microphone effect settings from, reports the APO's levels and
// voice activity, and plays the processed voice ("mic monitoring") to an
// output device.
void RegisterVoiceChannel(flutter::BinaryMessenger *messenger);
