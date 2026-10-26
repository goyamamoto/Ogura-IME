#ifndef OGURA_IBUS_ENGINE_H
#define OGURA_IBUS_ENGINE_H

#include <ibus.h>

/// Ogura in IBus. As in fcitx5 it decides nothing about the input: each key goes to ogura-server, which answers what to put
/// into the app and what to show, and sends what changes later (the conversion made in the background).
GType ogura_engine_get_type();

#endif
