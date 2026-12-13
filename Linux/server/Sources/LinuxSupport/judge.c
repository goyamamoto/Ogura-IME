#include "LinuxSupport.h"
#include <onnxruntime_c_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <fcntl.h>
#include <pthread.h>
#include <unistd.h>
#endif

struct ogura_judge {
    const OrtApi *api;
    OrtEnv *env;
    OrtSessionOptions *options;
    OrtSession *session;
    OrtMemoryInfo *memory;
};

// Whether the call worked; a failure's message is dropped (it says nothing of what was typed, but has no reader either)
static bool worked(const OrtApi *api, OrtStatus *status) {
    if (status == NULL) {
        return true;
    }
    api->ReleaseStatus(status);
    return false;
}

#ifdef _WIN32
// ONNX Runtime takes the path in UTF-16 here. Microsoft's build does not write Ubuntu's lines of schema errors (it writes
// two lines of its processor detection when it loads on a processor it does not know, which this does not hide)
static OrtStatus *create_session(const OrtApi *api, OrtEnv *env, const char *path, OrtSessionOptions *options, OrtSession **session) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    wchar_t *wide = count > 0 ? malloc((size_t)count * sizeof(wchar_t)) : NULL;
    if (wide == NULL || MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, count) != count) {
        free(wide);
        return api->CreateStatus(ORT_INVALID_ARGUMENT, "the path cannot be read as UTF-8");
    }
    OrtStatus *status = api->CreateSession(env, wide, options, session);
    free(wide);
    return status;
}
#else
// Ubuntu's ONNX Runtime registers ONNX's operators once more with the first session of a process (its libonnx did when it
// was loaded), and ONNX writes a line to the standard error for each: 629 lines of "Schema error: ... already registered",
// at any logging level, with any program. For that one call the standard error goes nowhere; what another thread writes
// there meanwhile is lost with it
static OrtStatus *create_session(const OrtApi *api, OrtEnv *env, const char *path, OrtSessionOptions *options, OrtSession **session) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static bool had_first = false;
    pthread_mutex_lock(&lock);
    int kept = -1;
    if (!had_first) {
        had_first = true;
        int nowhere = open("/dev/null", O_WRONLY | O_CLOEXEC);
        if (nowhere >= 0) {
            fflush(stderr);
            kept = fcntl(STDERR_FILENO, F_DUPFD_CLOEXEC, 3);
            if (kept >= 0) {
                dup2(nowhere, STDERR_FILENO);
            }
            close(nowhere);
        }
    }
    OrtStatus *status = api->CreateSession(env, path, options, session);
    if (kept >= 0) {
        fflush(stderr);
        dup2(kept, STDERR_FILENO);
        close(kept);
    }
    pthread_mutex_unlock(&lock);
    return status;
}
#endif

ogura_judge *ogura_judge_open(const char *path, int threads) {
    const OrtApi *api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (api == NULL) {
        return NULL;
    }
    ogura_judge *judge = calloc(1, sizeof(*judge));
    if (judge == NULL) {
        return NULL;
    }
    judge->api = api;
    if (worked(api, api->CreateEnv(ORT_LOGGING_LEVEL_FATAL, "ogura", &judge->env))
        && worked(api, api->DisableTelemetryEvents(judge->env))
        && worked(api, api->CreateSessionOptions(&judge->options))
        && worked(api, api->SetIntraOpNumThreads(judge->options, threads))
        // Its threads sleep between scores: spinning, they would take the processor from the conversion
        && worked(api, api->AddSessionConfigEntry(judge->options, "session.intra_op.allow_spinning", "0"))
        && worked(api, api->SetSessionGraphOptimizationLevel(judge->options, ORT_ENABLE_ALL))
        && worked(api, create_session(api, judge->env, path, judge->options, &judge->session))
        && worked(api, api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &judge->memory))) {
        return judge;
    }
    ogura_judge_close(judge);
    return NULL;
}

bool ogura_judge_score(ogura_judge *judge, const int64_t *ids, size_t count, const char *output_name, float *score) {
    const OrtApi *api = judge->api;
    const int64_t shape[2] = {1, (int64_t)count};
    int64_t *mask = malloc(count * sizeof(int64_t));
    if (mask == NULL) {
        return false;
    }
    for (size_t index = 0; index < count; index++) {
        mask[index] = 1;
    }
    OrtValue *inputs[2] = {NULL, NULL};
    OrtValue *output = NULL;
    const char *input_names[2] = {"input_ids", "attention_mask"};
    const char *output_names[1] = {output_name};
    float *values = NULL;
    bool done = worked(api, api->CreateTensorWithDataAsOrtValue(judge->memory, (void *)ids, count * sizeof(int64_t), shape, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &inputs[0]))
        && worked(api, api->CreateTensorWithDataAsOrtValue(judge->memory, mask, count * sizeof(int64_t), shape, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &inputs[1]))
        && worked(api, api->Run(judge->session, NULL, input_names, (const OrtValue *const *)inputs, 2, output_names, 1, &output))
        && worked(api, api->GetTensorMutableData(output, (void **)&values));
    if (done) {
        *score = values[0];
    }
    for (int index = 0; index < 2; index++) {
        if (inputs[index] != NULL) {
            api->ReleaseValue(inputs[index]);
        }
    }
    if (output != NULL) {
        api->ReleaseValue(output);
    }
    free(mask);
    return done;
}

bool ogura_judge_has_output(ogura_judge *judge, const char *output) {
    const OrtApi *api = judge->api;
    size_t count = 0;
    OrtAllocator *allocator = NULL;
    if (!worked(api, api->SessionGetOutputCount(judge->session, &count))
        || !worked(api, api->GetAllocatorWithDefaultOptions(&allocator))) {
        return false;
    }
    bool found = false;
    for (size_t index = 0; index < count && !found; index++) {
        char *name = NULL;
        if (worked(api, api->SessionGetOutputName(judge->session, index, allocator, &name)) && name != NULL) {
            found = strcmp(name, output) == 0;
            api->AllocatorFree(allocator, name);
        }
    }
    return found;
}

void ogura_judge_close(ogura_judge *judge) {
    if (judge == NULL) {
        return;
    }
    const OrtApi *api = judge->api;
    if (judge->memory != NULL) {
        api->ReleaseMemoryInfo(judge->memory);
    }
    if (judge->session != NULL) {
        api->ReleaseSession(judge->session);
    }
    if (judge->options != NULL) {
        api->ReleaseSessionOptions(judge->options);
    }
    if (judge->env != NULL) {
        api->ReleaseEnv(judge->env);
    }
    free(judge);
}
