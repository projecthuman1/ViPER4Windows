#pragma once

#include <flutter/binary_messenger.h>

// Channel "v4w/notes": the sounds of the Zaagify editor's keyboard, started
// and stopped by key with as little delay as Windows allows (note_core.h).
void RegisterNoteEngineChannel(flutter::BinaryMessenger *messenger);

// Stops the notes' stream (the window is closing).
void ShutdownNoteEngine();
