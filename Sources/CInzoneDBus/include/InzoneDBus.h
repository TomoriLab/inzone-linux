#ifndef INZONE_DBUS_H
#define INZONE_DBUS_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define INZONE_DBUS_NAME "dev.zeroday0619"
#define INZONE_DBUS_PATH "/dev/zeroday0619"
#define INZONE_DBUS_INTERFACE "dev.zeroday0619.Control1"

/* Input descriptors are borrowed for the callback. The server frees all returned
 * strings and closes the returned descriptor after sending the reply. */
typedef struct {
    char *json;
    char *state;
    char *error;
    int fd;
} inzone_dbus_result;

typedef int32_t (*inzone_dbus_handler)(const char *method, const char *first,
                                      const char *second, int32_t value, int fd1, int fd2,
                                      inzone_dbus_result *reply, void *context);

/* Separate connections allow concurrent GUI workers without sharing bus state. */
int inzone_dbus_call(const char *method, const char *first, const char *second,
                    int32_t value, char **response, char **error_message);
/* Returns the D-Bus error name separately when the bus supplies one. */
int inzone_dbus_call_named(const char *method, const char *first, const char *second,
                          int32_t value, char **response, char **error_name, char **error_message);
/* The caller owns the received descriptor and all returned strings. */
int inzone_dbus_call_full(const char *method, const char *first, const char *second,
                         int32_t value, int fd1, int fd2, char **response, int *output_fd,
                         char **error_name, char **error_message);
/* Read a regular file without consuming the caller's shared offset. Free with free(). */
int inzone_dbus_copy_file(int fd, size_t limit, void **bytes, size_t *length);
int inzone_dbus_data_file(const void *bytes, size_t length);
int inzone_dbus_serve(inzone_dbus_handler handler, void *context, char **error_message);
typedef char *(*inzone_dbus_pending_state)(void *context);
int inzone_dbus_serve_observing(inzone_dbus_handler handler, inzone_dbus_pending_state pending,
                               void *context, char **error_message);
/* Use each subscription on one serial queue. Poll returns 1 on change, 0 when idle,
 * and a negative errno on disconnect. Close a failed subscription before reopening. */
void *inzone_dbus_subscribe(void);
int inzone_dbus_poll_changes(void *subscription);
void inzone_dbus_unsubscribe(void *subscription);
void inzone_dbus_free(char *value);

#ifdef __cplusplus
}
#endif

#endif
