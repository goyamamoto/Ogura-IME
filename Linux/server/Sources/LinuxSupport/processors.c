// Linux: the processors as the kernel tells them (Windows: processors_windows.c)
#ifndef _WIN32
#define _GNU_SOURCE
#include "LinuxSupport.h"
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>

// What the kernel says of a processor, as a number. `missing` when it says nothing
static long number(int processor, const char *name, long missing) {
    char path[256];
    snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/%s", processor, name);
    FILE *file = fopen(path, "r");
    if (file == NULL) {
        return missing;
    }
    long value = missing;
    if (fscanf(file, "%ld", &value) != 1) {
        value = missing;
    }
    fclose(file);
    return value;
}

struct processor {
    int index;
    /// 0 for the first of the threads of a core, then 1, …
    int thread;
    long package;
    long core;
    long speed;
};

static int better(const void *left, const void *right) {
    const struct processor *a = left, *b = right;
    if (a->thread != b->thread) {
        return a->thread - b->thread;
    }
    if (a->speed != b->speed) {
        return a->speed > b->speed ? -1 : 1;
    }
    return a->index - b->index;
}

int ogura_choose_threads(int most) {
    cpu_set_t allowed;
    if (sched_getaffinity(0, sizeof(allowed), &allowed) != 0) {
        return -1;
    }
    struct processor processors[CPU_SETSIZE];
    int found = 0;
    for (int index = 0; index < CPU_SETSIZE; index++) {
        if (!CPU_ISSET(index, &allowed)) {
            continue;
        }
        struct processor one = {index, 0, number(index, "topology/physical_package_id", 0), number(index, "topology/core_id", index), 0};
        // The fast cores of a processor with cores of several kinds
        one.speed = number(index, "cpu_capacity", number(index, "cpufreq/cpuinfo_max_freq", 0));
        for (int other = 0; other < found; other++) {
            if (processors[other].package == one.package && processors[other].core == one.core) {
                one.thread++;
            }
        }
        processors[found++] = one;
    }
    if (found == 0) {
        return -1;
    }
    qsort(processors, (size_t)found, sizeof(processors[0]), better);
    int cores = 0;
    while (cores < found && processors[cores].thread == 0 && processors[cores].speed >= processors[0].speed * 4 / 5) {
        cores++;
    }
    // One core is left to the rest, when there are more than two: a thread that has to wait for its processor holds up
    // all the others
    int threads = cores > 2 ? cores - 1 : cores;
    if (threads > most) {
        threads = most;
    }
    cpu_set_t chosen;
    CPU_ZERO(&chosen);
    for (int index = 0; index < found && index <= threads; index++) {
        CPU_SET(processors[index].index, &chosen);
    }
    sched_setaffinity(0, sizeof(chosen), &chosen);
    char limit[16];
    snprintf(limit, sizeof(limit), "%d", threads);
    setenv("OMP_THREAD_LIMIT", limit, 0);
    return threads;
}
#endif
