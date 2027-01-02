#ifndef INZONE_SYSTEMD_H
#define INZONE_SYSTEMD_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <systemd/sd-bus.h>

/* The Swift importer requires a fixed signature for variadic libc entry points. */
int inzone_fcntl(int fd, int command, int value) __asm__("fcntl");
int *inzone_errno_location(void) __asm__("__errno_location");

#endif
