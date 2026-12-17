#ifndef RUNNER_AUTOSTART_H_
#define RUNNER_AUTOSTART_H_

#include <flutter/binary_messenger.h>

// Registers the "v4w/autostart" MethodChannel. "Start with Windows" is a
// Task Scheduler logon task for the current user (run with highest
// privileges, no UAC prompt), created through the Task Scheduler COM API.
void RegisterAutostartChannel(flutter::BinaryMessenger* messenger);

// A packaged (Store-style) app gives the programs it starts, and what those
// start, a private copy of %APPDATA%. Setup started from one brought
// ViPER4Windows back inside it: sounds and settings saved then were missing
// the next time it started normally. When %APPDATA% is such a copy, starts
// the app again outside of it and returns true: this one must quit.
bool RestartOutsideRedirectedAppData();

#endif  // RUNNER_AUTOSTART_H_
