#pragma once

#include <flutter/binary_messenger.h>

#include <string>

// Registers the "v4w/stream" MethodChannel.
//
// The stream engine builds Sonar-style "stream mixes": for every configured
// output device (normally a virtual cable that OBS captures) it captures the
// audio of the given processes with per-process loopback capture
// (Windows 10 2004+), applies a gain per source, mixes them and plays the mix
// into that device. Apps keep playing on their normal (monitor) device.
void RegisterStreamEngineChannel(flutter::BinaryMessenger *messenger);

// The seconds of the clip with this tag that have been heard at this moment;
// false when that is unknown (not playing, or not to a device).
bool ClipHeardSeconds(const std::string &tag, double *seconds);
