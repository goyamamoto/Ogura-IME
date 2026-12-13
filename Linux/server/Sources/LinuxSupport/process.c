#ifdef _WIN32
#include "LinuxSupport.h"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <sddl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

// llama.cpp is not linked here (the converter links it, when it has Zenzai): its functions are looked up in its libraries,
// which the program loaded with itself. Without them (no Zenzai) there are none
static void *symbol(const char *name) {
    static const wchar_t *const libraries[] = {L"llama.dll", L"ggml.dll", L"ggml-base.dll"};
    for (size_t index = 0; index < sizeof(libraries) / sizeof(libraries[0]); index++) {
        HMODULE library = GetModuleHandleW(libraries[index]);
        FARPROC found = library != NULL ? GetProcAddress(library, name) : NULL;
        if (found != NULL) {
            return (void *)(uintptr_t)found;
        }
    }
    return NULL;
}

// `text` in UTF-8 as UTF-16, in a buffer to free. NULL when it is not UTF-8
static wchar_t *wide(const char *text) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    wchar_t *result = count > 0 ? malloc((size_t)count * sizeof(wchar_t)) : NULL;
    if (result != NULL && MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, result, count) != count) {
        free(result);
        result = NULL;
    }
    return result;
}

// `text` in UTF-16 as UTF-8, into `buffer` of `size` bytes. False when it does not fit
static bool narrow(const wchar_t *text, char *buffer, size_t size) {
    return WideCharToMultiByte(CP_UTF8, 0, text, -1, buffer, (int)size, NULL, NULL) > 0;
}
#else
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
#endif

typedef int (*score_function)(void);
typedef void *(*load_function)(const char *);

#ifdef _WIN32
// The processor's library that fits this processor best: each tells how well (0: not at all)
static void load_processor(const char *directory) {
    load_function load = (load_function)symbol("ggml_backend_load");
    wchar_t *folder = wide(directory);
    if (load == NULL || folder == NULL) {
        free(folder);
        return;
    }
    // LoadLibraryExW takes backslashes only
    for (wchar_t *character = folder; *character != L'\0'; character++) {
        if (*character == L'/') {
            *character = L'\\';
        }
    }
    wchar_t pattern[MAX_PATH];
    if (swprintf(pattern, MAX_PATH, L"%ls\\ggml-cpu*.dll", folder) < 0) {
        free(folder);
        return;
    }
    char best[4 * MAX_PATH] = "";
    int best_score = 0;
    WIN32_FIND_DATAW entry;
    HANDLE entries = FindFirstFileW(pattern, &entry);
    if (entries == INVALID_HANDLE_VALUE) {
        free(folder);
        return;
    }
    do {
        wchar_t path[MAX_PATH];
        if (swprintf(path, MAX_PATH, L"%ls\\%ls", folder, entry.cFileName) < 0) {
            continue;
        }
        // What it needs is looked for next to it, then where Windows keeps its own
        HMODULE library = LoadLibraryExW(path, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
        if (library == NULL) {
            continue;
        }
        // A library for every processor of its kind has no score
        score_function score = (score_function)(uintptr_t)GetProcAddress(library, "ggml_backend_score");
        int value = score != NULL ? score() : 1;
        FreeLibrary(library);
        if (value > best_score && narrow(path, best, sizeof(best))) {
            best_score = value;
        }
    } while (FindNextFileW(entries, &entry));
    FindClose(entries);
    free(folder);
    if (best[0] != '\0') {
        load(best);
    }
}
#else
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
#endif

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
            // Vulkan computes in single precision (genmai's values pass half precision's range): our llama.cpp is built
            // so (Tools/patches/llama-cpp-vulkan-fp32.patch), with no variable of the environment
#ifdef _WIN32
            snprintf(path, sizeof(path), "%s\\", directory);
#else
            snprintf(path, sizeof(path), "%s/", directory);
#endif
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

#ifdef _WIN32
bool ogura_forbid_network(void) {
    // Windows has no filter of a process's own calls: the install blocks every connection of the installed server with
    // firewall rules instead (Windows/installer/install.ps1, "Ogura conversion server")
    return false;
}

// The user of a process's token, as a copy to free. NULL when it cannot be told
static PSID token_user(HANDLE process) {
    HANDLE token = NULL;
    if (!OpenProcessToken(process, TOKEN_QUERY, &token)) {
        return NULL;
    }
    DWORD needed = 0;
    GetTokenInformation(token, TokenUser, NULL, 0, &needed);
    PSID sid = NULL;
    TOKEN_USER *user = needed > 0 ? malloc(needed) : NULL;
    if (user != NULL && GetTokenInformation(token, TokenUser, user, needed, &needed) && IsValidSid(user->User.Sid)) {
        DWORD length = GetLengthSid(user->User.Sid);
        sid = malloc(length);
        if (sid != NULL && !CopySid(length, sid, user->User.Sid)) {
            free(sid);
            sid = NULL;
        }
    }
    free(user);
    CloseHandle(token);
    return sid;
}

bool ogura_pipe_client_is_same_user(void *pipe) {
    ULONG id = 0;
    if (!GetNamedPipeClientProcessId((HANDLE)pipe, &id)) {
        return false;
    }
    HANDLE client = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, id);
    if (client == NULL) {
        return false;
    }
    PSID theirs = token_user(client);
    CloseHandle(client);
    PSID ours = token_user(GetCurrentProcess());
    bool same = theirs != NULL && ours != NULL && EqualSid(theirs, ours);
    free(theirs);
    free(ours);
    return same;
}

bool ogura_user_sid(char *text, size_t size) {
    PSID sid = token_user(GetCurrentProcess());
    LPWSTR string = NULL;
    bool done = sid != NULL && ConvertSidToStringSidW(sid, &string) && narrow(string, text, size);
    if (string != NULL) {
        LocalFree(string);
    }
    free(sid);
    return done;
}
#else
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
#endif
