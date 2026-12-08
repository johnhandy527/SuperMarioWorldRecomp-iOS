#include "coop_storage.h"
#include "common_rtl.h"

#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct StorageImage {
    struct StorageImage *next;
    char path[128];
    size_t size;
    bool success;
    uint8_t bytes[];
} StorageImage;

static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static pthread_t worker;
static bool worker_started;
static bool stopping;
static StorageImage *first, *last, *pending;

static void *storage_worker(void *unused) {
    (void)unused;
    pthread_mutex_lock(&mutex);
    for (;;) {
        while (!pending && !stopping)
            pthread_cond_wait(&condition, &mutex);
        if (!pending) break;
        StorageImage *image = pending;
        pending = image->next;
        pthread_mutex_unlock(&mutex);
        /* The worker receives only an owned byte copy and a stable path. */
        image->success = RtlWriteSramImage(image->path, image->bytes,
                                           image->size) != 0;
        pthread_mutex_lock(&mutex);
    }
    pthread_mutex_unlock(&mutex);
    return NULL;
}

static bool start_worker(void) {
    if (worker_started) return true;
    stopping = false;
    if (pthread_create(&worker, NULL, storage_worker, NULL) != 0)
        return false;
    worker_started = true;
    return true;
}

static void wait_worker(void) {
    if (!worker_started) return;
    pthread_mutex_lock(&mutex);
    stopping = true;
    pthread_cond_signal(&condition);
    pthread_mutex_unlock(&mutex);
    pthread_join(worker, NULL);
    worker_started = false;
}

static void release_images(void) {
    while (first) {
        StorageImage *next = first->next;
        free(first);
        first = next;
    }
    last = pending = NULL;
    stopping = false;
}

bool SmwCoopQueueStorage(void) {
    if (!g_sram || g_sram_size <= 0) return true;
    size_t size = (size_t)g_sram_size;
    if (size > SIZE_MAX - sizeof(StorageImage)) return false;
    StorageImage *image = calloc(1, sizeof(*image) + size);
    if (!image) return false;
    image->size = size;
    memcpy(image->bytes, g_sram, size);
    RtlEnsureSaveDir();
    RtlSramFilePath(image->path, sizeof(image->path));
    if (!start_worker()) {
        free(image);
        return false;
    }
    pthread_mutex_lock(&mutex);
    if (last) last->next = image;
    else first = image;
    last = image;
    if (!pending) pending = image;
    pthread_cond_signal(&condition);
    pthread_mutex_unlock(&mutex);
    return true;
}

bool SmwCoopReadQueuedStorage(void) {
    char path[128];
    RtlSramFilePath(path, sizeof(path));
    StorageImage *latest = NULL;
    for (StorageImage *image = first; image; image = image->next)
        if (!strcmp(image->path, path)) latest = image;
    if (!latest) return false;
    if (!g_sram || g_sram_size < 0 || latest->size != (size_t)g_sram_size)
        Die("Co-op pending SRAM does not match the current cartridge size");
    memcpy(g_sram, latest->bytes, latest->size);
    return true;
}

bool SmwCoopFinishStorage(void) {
    wait_worker();
    bool ok = true;
    for (StorageImage *image = first; image; image = image->next) {
        bool superseded = false;
        for (StorageImage *later = image->next; later; later = later->next)
            if (!strcmp(image->path, later->path)) {
                superseded = true;
                break;
            }
        if (superseded || image->success) continue;
        image->success = RtlWriteSramImage(image->path, image->bytes,
                                           image->size) != 0;
        if (!image->success) ok = false;
    }
    if (ok) release_images();
    return ok;
}

void SmwCoopStorageShutdown(bool capture_current) {
    for (;;) {
        bool queued = !capture_current || SmwCoopQueueStorage();
        if (queued) capture_current = false;
        if (queued && SmwCoopFinishStorage()) return;
        /* The UIKit host must surface save failures through its native alert
         * path before teardown. Never silently discard queued progress. */
        Die("Could not save co-op SRAM; refusing to discard pending progress");
    }
}
