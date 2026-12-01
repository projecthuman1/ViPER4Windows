#pragma once

#include <flutter/binary_messenger.h>

// Registers the "v4w/mixer" MethodChannel: enumerates render devices and
// per-application audio sessions, sets per-app volume/mute and routes an
// application to a specific output device (per-app default endpoint, the same
// mechanism used by Windows "App volume and device preferences").
void RegisterAudioMixerChannel(flutter::BinaryMessenger *messenger);
