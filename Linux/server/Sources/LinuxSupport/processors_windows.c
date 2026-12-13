// Windows: the processors as GetLogicalProcessorInformationEx tells them (Linux: processors.c)
#ifdef _WIN32
#include "LinuxSupport.h"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

int ogura_choose_threads(int most) {
    DWORD length = 0;
    if (GetLogicalProcessorInformationEx(RelationProcessorCore, NULL, &length) || GetLastError() != ERROR_INSUFFICIENT_BUFFER) {
        return -1;
    }
    char *buffer = malloc(length);
    if (buffer == NULL) {
        return -1;
    }
    if (!GetLogicalProcessorInformationEx(RelationProcessorCore, (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)buffer, &length)) {
        free(buffer);
        return -1;
    }
    // The cores of the fastest kind: the higher a core's efficiency class, the faster it is (all 0 when they are alike)
    int cores = 0;
    BYTE fastest = 0;
    for (DWORD offset = 0; offset < length;) {
        PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX core = (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)(buffer + offset);
        if (core->Size == 0) {
            break;
        }
        if (core->Relationship == RelationProcessorCore) {
            BYTE kind = core->Processor.EfficiencyClass;
            if (cores == 0 || kind > fastest) {
                fastest = kind;
                cores = 1;
            } else if (kind == fastest) {
                cores++;
            }
        }
        offset += core->Size;
    }
    free(buffer);
    if (cores == 0) {
        return -1;
    }
    // One core is left to the rest, when there are more than two, as on Linux: a thread that has to wait for its processor
    // holds up all the others
    int threads = cores > 2 ? cores - 1 : cores;
    if (threads > most) {
        threads = most;
    }
    // _putenv_s, not SetEnvironmentVariableW: getenv reads the C runtime's own copy
    if (getenv("OMP_THREAD_LIMIT") == NULL) {
        char limit[16];
        snprintf(limit, sizeof(limit), "%d", threads);
        _putenv_s("OMP_THREAD_LIMIT", limit);
    }
    return threads;
}
#endif
