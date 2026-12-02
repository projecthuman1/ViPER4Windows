#ifndef RUNNER_AUTOSTART_H_
#define RUNNER_AUTOSTART_H_

#include <flutter/binary_messenger.h>

// Registers the "v4w/autostart" MethodChannel. "Start with Windows" is a
// Task Scheduler logon task for the current user (run with highest
// privileges, no UAC prompt), created through the Task Scheduler COM API.
void RegisterAutostartChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_AUTOSTART_H_
