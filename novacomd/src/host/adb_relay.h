#ifndef __ADB_RELAY_H
#define __ADB_RELAY_H

#include "platform.h"

/* Search adb for Lunacy and LuneOS devices (adb_relay.c). On unless -A / --no-adb. */
extern int g_adb_relay;

void adb_relay_start(void);
/* Appends the Lunacy and LuneOS devices to a device list, in dump_device_list's format. */
void adb_relay_dump(SOCKET socket);

/* For luneos.c: a stream to a service on an adb device ("shell,v2,raw:..."); -1 if the server
 * or device couldn't be reached, -2 if the device refused the service. */
int adb_open_service(const char *serial, const char *service, int timeout_ms);
int adb_write_all(int fd, const void *buf, size_t len);
int adb_read_all(int fd, void *buf, size_t len);

#endif
