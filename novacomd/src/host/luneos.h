#ifndef __LUNEOS_H
#define __LUNEOS_H

#include <stddef.h>

/* LuneOS devices, reached through adb (luneos.c): novacomd plays the device's part. */

/* A shell script: exit 3 if the device isn't LuneOS, else its nduid on stdout. */
extern const char luneos_probe_script[];

/* Runs a script on a device: its stdout into out, and its exit code; -1 if the device couldn't
 * be asked, -2 if its adbd hasn't the shell protocol. */
int luneos_shell_capture(const char *serial, const char *script, char *out, size_t size, int timeout_ms);

/* Answers one client connection to a LuneOS device as a device's novacomd answers a channel. */
void luneos_serve(int client, const char *serial, const char *nduid);

#endif
