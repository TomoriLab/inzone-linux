#ifndef INZONE_COMMAND_SYSTEM_H
#define INZONE_COMMAND_SYSTEM_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <spawn.h>

/* Swift requires a fixed signature for variadic libc entry points. */
int inzone_command_open(const char *path, int flags, mode_t mode) __asm__("open");
int *inzone_command_errno(void) __asm__("__errno_location");

#endif
