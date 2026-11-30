/*
 * hev-bridge.c: hev-socks5-tunnel on iOS, as on Android (hev-jni.c) but
 * behind a plain C API the tunnel extension calls from Swift.
 */

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#include "hev-main.h"

#include "hev-bridge.h"

typedef struct
{
    char *path;
    int fd;
} ThreadData;

static atomic_int is_running;
static int thread_joinable;
static pthread_t work_thread;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;

static void *
thread_handler (void *data)
{
    ThreadData *t = data;

    hev_socks5_tunnel_main (t->path, t->fd);

    atomic_store_explicit (&is_running, 0, memory_order_release);

    free (t->path);
    free (t);

    return NULL;
}

int
hev_bridge_start (const char *config_path, int fd)
{
    ThreadData *t;
    int res;
    int result = -1;

    pthread_mutex_lock (&mutex);

    if (atomic_load_explicit (&is_running, memory_order_acquire))
        goto exit;

    if (thread_joinable) {
        pthread_join (work_thread, NULL);
        thread_joinable = 0;
    }

    t = malloc (sizeof (ThreadData));
    if (!t)
        goto exit;
    t->fd = fd;
    t->path = strdup (config_path);
    if (!t->path) {
        free (t);
        goto exit;
    }

    atomic_store_explicit (&is_running, 1, memory_order_release);
    res = pthread_create (&work_thread, NULL, thread_handler, t);
    if (res != 0) {
        atomic_store_explicit (&is_running, 0, memory_order_release);
        free (t->path);
        free (t);
        goto exit;
    }

    thread_joinable = 1;
    result = 0;
exit:
    pthread_mutex_unlock (&mutex);
    return result;
}

int
hev_bridge_stop (void)
{
    int res = -1;

    pthread_mutex_lock (&mutex);

    if (thread_joinable) {
        if (atomic_load_explicit (&is_running, memory_order_acquire))
            hev_socks5_tunnel_quit ();
        res = pthread_join (work_thread, NULL);

        thread_joinable = 0;
        atomic_store_explicit (&is_running, 0, memory_order_release);
    }

    pthread_mutex_unlock (&mutex);
    return res;
}

int
hev_bridge_running (void)
{
    return atomic_load_explicit (&is_running, memory_order_acquire);
}
