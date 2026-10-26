#define _GNU_SOURCE
#include "LinuxSupport.h"
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <seccomp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>

// llama.cpp is not linked here (the converter links it, when it has Zenzai): its functions are looked up in the process
static void *symbol(const char *name) {
    return dlsym(RTLD_DEFAULT, name);
}

typedef int (*score_function)(void);
typedef void *(*load_function)(const char *);

// The processor's library that fits this processor best: each tells how well (0: not at all)
static void load_processor(const char *directory) {
    load_function load = (load_function)symbol("ggml_backend_load");
    if (load == NULL) {
        return;
    }
    char best[4096] = "";
    int best_score = 0;
    DIR *entries = opendir(directory);
    if (entries == NULL) {
        return;
    }
    for (struct dirent *entry = readdir(entries); entry != NULL; entry = readdir(entries)) {
        if (strncmp(entry->d_name, "libggml-cpu", 11) != 0 || strstr(entry->d_name, ".so") == NULL) {
            continue;
        }
        char path[4096];
        snprintf(path, sizeof(path), "%s/%s", directory, entry->d_name);
        void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (library == NULL) {
            continue;
        }
        // A library for every processor of its kind has no score
        score_function score = (score_function)dlsym(library, "ggml_backend_score");
        int value = score != NULL ? score() : 1;
        dlclose(library);
        if (value > best_score) {
            best_score = value;
            snprintf(best, sizeof(best), "%s", path);
        }
    }
    closedir(entries);
    if (best[0] != '\0') {
        load(best);
    }
}

int ogura_load_backends(const char *directory, bool gpu) {
    void (*load_all)(const char *) = (void (*)(const char *))symbol("ggml_backend_load_all_from_path");
    size_t (*device_count)(void) = (size_t (*)(void))symbol("ggml_backend_dev_count");
    if (device_count == NULL) {
        return -1;
    }
    if (device_count() == 0 && directory != NULL) {
        // llama.cpp puts the names of its libraries right after the folder's
        char path[4096];
        if (gpu && load_all != NULL) {
            // Vulkan's products in half precision overflow with genmai: long texts come out as no numbers at all
            setenv("GGML_VK_DISABLE_F16", "1", 1);
            snprintf(path, sizeof(path), "%s/", directory);
            load_all(path);
        } else {
            load_processor(directory);
        }
    }
    return (int)device_count();
}

const char *ogura_backend_device_name(int index) {
    size_t (*device_count)(void) = (size_t (*)(void))symbol("ggml_backend_dev_count");
    void *(*device)(size_t) = (void *(*)(size_t))symbol("ggml_backend_dev_get");
    const char *(*name)(void *) = (const char *(*)(void *))symbol("ggml_backend_dev_description");
    if (device_count == NULL || device == NULL || name == NULL || index < 0 || (size_t)index >= device_count()) {
        return NULL;
    }
    return name(device((size_t)index));
}

static void say_nothing(int level, const char *text, void *data) {
    (void)level;
    (void)text;
    (void)data;
}

void ogura_silence_llama(void) {
    void (*set_log)(void (*)(int, const char *, void *), void *) = (void (*)(void (*)(int, const char *, void *), void *))symbol("llama_log_set");
    if (set_log != NULL) {
        set_log(say_nothing, NULL);
    }
}

bool ogura_forbid_network(void) {
    scmp_filter_ctx filter = seccomp_init(SCMP_ACT_ALLOW);
    if (filter == NULL) {
        return false;
    }
    // For the threads there are already, too
    bool done = seccomp_attr_set(filter, SCMP_FLTATR_CTL_TSYNC, 1) == 0
        && seccomp_rule_add(filter, SCMP_ACT_ERRNO(EACCES), SCMP_SYS(socket), 1, SCMP_A0(SCMP_CMP_NE, AF_UNIX)) == 0
        && seccomp_rule_add(filter, SCMP_ACT_ERRNO(EACCES), SCMP_SYS(socketpair), 1, SCMP_A0(SCMP_CMP_NE, AF_UNIX)) == 0
        && seccomp_rule_add(filter, SCMP_ACT_ERRNO(ENOSYS), SCMP_SYS(io_uring_setup), 0) == 0
        && seccomp_load(filter) == 0;
    seccomp_release(filter);
    return done;
}

int64_t ogura_peer_user(int socket) {
    struct ucred credentials;
    socklen_t length = sizeof(credentials);
    if (getsockopt(socket, SOL_SOCKET, SO_PEERCRED, &credentials, &length) != 0) {
        return -1;
    }
    return (int64_t)credentials.uid;
}
