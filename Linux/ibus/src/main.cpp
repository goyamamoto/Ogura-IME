#include "engine.h"

#include <clocale>
#include <glib/gi18n.h>

// The engine's program. IBus starts it with --ibus when Ogura is chosen; without, it registers itself (for trying it).
int main(int argc, char **argv) {
    gboolean startedByIBus = FALSE;
    GOptionEntry entries[] = {{"ibus", 'i', 0, G_OPTION_ARG_NONE, &startedByIBus, "Started by IBus", nullptr}, {}};
    setlocale(LC_ALL, "");
    bindtextdomain(GETTEXT_PACKAGE, OGURA_LOCALEDIR);
    bind_textdomain_codeset(GETTEXT_PACKAGE, "UTF-8");
    textdomain(GETTEXT_PACKAGE);
    GOptionContext *options = g_option_context_new(nullptr);
    g_option_context_add_main_entries(options, entries, nullptr);
    GError *error = nullptr;
    if (!g_option_context_parse(options, &argc, &argv, &error)) {
        g_printerr("%s\n", error->message);
        return 1;
    }
    g_option_context_free(options);

    ibus_init();
    auto *bus = IBUS_BUS(g_object_ref_sink(ibus_bus_new()));
    if (!ibus_bus_is_connected(bus)) {
        g_printerr("IBus does not run\n");
        return 1;
    }
    g_signal_connect(bus, "disconnected", G_CALLBACK(+[](IBusBus *, gpointer) { ibus_quit(); }), nullptr);
    auto *factory = IBUS_FACTORY(g_object_ref_sink(ibus_factory_new(ibus_bus_get_connection(bus))));
    ibus_factory_add_engine(factory, "ogura", ogura_engine_get_type());
    if (startedByIBus) {
        ibus_bus_request_name(bus, "org.if0.inputmethod.Ogura", 0);
    } else {
        auto *component = ibus_component_new("org.if0.inputmethod.Ogura", "Ogura", OGURA_VERSION, "MIT", "Go Yamamoto", "", "", GETTEXT_PACKAGE);
        ibus_component_add_engine(component, ibus_engine_desc_new("ogura", "Ogura", "Japanese input", "ja", "MIT", "Go Yamamoto", "ogura", "default"));
        ibus_bus_register_component(bus, component);
    }
    ibus_main();
    g_object_unref(factory);
    g_object_unref(bus);
    return 0;
}
