/*
 * LuneOS devices, reached through adb.
 *
 * LuneOS (https://www.webos-ports.org) is the community's webOS for phones and tablets that
 * shipped with Android. It runs its own adbd, with a root shell on the device's own system, but
 * no novacomd: nothing on the device speaks novacom. So for a LuneOS device, novacomd plays the
 * device's part itself. Each client connection to a LuneOS device's port gets the answer a
 * device's novacomd gives a channel (one command line, then `ok 0` and packets, as in Lunacy's
 * NovacomProtocol.kt and src/novacom/commands_device.c), and each command is carried out with
 * adb's shell protocol (v2), which keeps stdout, stderr and the exit code apart:
 *
 * - `run file://<path> <args>`: the command, its arguments quoted for the device's sh.
 * - `get file://<path>`, `put file://<path>`: `cat` from or into the file.
 * - `open tty://0` (novaterm): a login shell on a pseudo-terminal.
 *
 * Nothing is installed on the device. What LuneOS hasn't got of a webOS device is made up here,
 * so the tools need no change beyond knowing LuneOS's name:
 *
 * - `/proc/nduid` is the device's webOS Community Account device id, found when the device was
 *   found (luneos_probe_script).
 * - `/etc/palm-build-info`, where there is none, says `PRODUCT_VERSION_STRING=LuneOS <VERSION_ID>`
 *   from /etc/os-release.
 * - `/var/log/messages`, where there is none, is the journal, in webOS's syslog format, with
 *   each web app's console messages as LunaSysMgr logged them, which is what `palm-log` reads.
 * - `com.palm.applicationManager`'s listApps (which palm-launch and palm-log ask before anything
 *   else), running and close are asked of LuneOS's SAM (`com.webos.applicationManager`):
 *   LuneOS's LunaAppManager hasn't got listApps, and doesn't know which apps are running.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <poll.h>
#include <sys/types.h>
#include <sys/socket.h>

#include "debug.h"
#include "log.h"
#include "platform.h"
#include "novacom.h"
#include "../novacomd_p.h"
#include "adb_relay.h"
#include "luneos.h"

#define PACKET_MAGIC   0xdecafbad
#define HEADER_SIZE    16
#define OOB_SIZE       20
#define TYPE_DATA      0
#define TYPE_ERR       1
#define TYPE_OOB       2
#define OOB_EOF        0
#define OOB_SIGNAL     1
#define OOB_RETURN     2
#define OOB_RESIZE     3
#define MAX_LINE       16384
#define MAX_PACKET     (1024 * 1024)
#define CHUNK          16384      /* the most a device sends in one packet: webos-tools.jar's
                                   * reader holds 32 KiB, and adb's shell sends more than that */
#define MAX_TOKENS     256

/* adb's shell protocol: a one-byte id and a 32-bit little-endian length, then the data. */
#define SHELL_STDIN       0
#define SHELL_STDOUT      1
#define SHELL_STDERR      2
#define SHELL_EXIT        3
#define SHELL_CLOSE_STDIN 4
#define SHELL_WINSIZE     5

/* What the device's sh prints once a command has passed its checks, before any output. */
#define MARKER            'K'

/* Exit codes the checks use, and novacomd's answers for them. */
#define EXIT_NOT_FOUND    120
#define EXIT_NOT_EXEC     121
#define EXIT_OPEN_FAILED  122

/* The journal, as webOS's syslogd wrote /var/log/messages. A web app's console message
 * (webapp-mgr.sh's `[pid:tid:LEVEL:CONSOLE:line] <appid> "<message>", source: <url> (<line>)`)
 * becomes LunaSysMgr's `{LunaSysMgrJS}: <appid>: <message>, <url>:<line>` at the TouchPad's
 * priorities (notice, warning, crit), as Lunacy's SysLog.kt writes it; everything else becomes
 * `user.info <process>: <message>`. No single quotes: it goes inside them. */
#define JOURNAL "journalctl --no-pager -q --utc -o short-iso-precise"
#define SYSLOG_SED \
	"sed -n -E '" \
	"s/^([0-9T:.-]+)\\+00:00 ([^ ]+) [^ ]+\\[[0-9]+\\]: \\[[0-9]+:[0-9]+:([A-Z0-9]+):CONSOLE[^]]*\\] ([^ ]+) \"(.*)\", source: (.*) \\(([0-9]+)\\)$/\\1Z [0] \\2 user.\\3 LunaSysMgr: {LunaSysMgrJS}: \\4: \\5, \\6:\\7/\n" \
	"t js\n" \
	"s/^([0-9T:.-]+)\\+00:00 ([^ ]+) ([^ []+)(\\[[0-9]+\\])?: (.*)$/\\1Z [0] \\2 user.info \\3: \\5/p\n" \
	"d\n" \
	":js\n" \
	"s/ user\\.WARNING / user.warning /\n" \
	"s/ user\\.(ERROR|FATAL) / user.crit /\n" \
	"s/ user\\.[A-Z0-9]+ / user.notice /\n" \
	"p'"

/* Whether a device is LuneOS (exit 3 if not), and its nduid on stdout. The nduid is the id the
 * device's webOS Community Account knows it by, so that the SDK and the account name a device
 * alike: com.palm.deviceprofile/getDeviceProfile's nduId (org.webosports.service.communityaccount),
 * a keyed hash of the platform nduid that the device keeps until its next data wipe. The service
 * starts on that call where it isn't running, and answers "" where the device has no nduid.
 * Where there is no such service or id: the platform nduid as nyx reports it (SHA-1 of the
 * bootloader's serial number on Halium devices, a random one made once on mainline ones), then
 * /proc/nduid, then a SHA-1 of the bootloader's serial number, then of the machine id. Only an
 * answer of 40 hex digits counts at each step. */
const char luneos_probe_script[] =
	"grep -q '^ID=luneos' /etc/os-release 2>/dev/null || exit 3; "
	"hex40() { printf %s \"$1\" | grep -qE '^[0-9a-fA-F]{40}$'; }; "
	"N=$(luna-send -n 1 -w 8000 luna://com.palm.deviceprofile/getDeviceProfile '{}' 2>/dev/null"
	" | sed -n 's/.*\"nduId\":\"\\([0-9a-fA-F]*\\)\".*/\\1/p'); "
	"if hex40 \"$N\"; then echo \"$N\"; exit 0; fi; "
	"N=$(nyx-cmd DeviceInfo query nduid 2>/dev/null | head -n 1 | tr -d ' \\t\\r'); "
	"if hex40 \"$N\"; then echo \"$N\"; exit 0; fi; "
	"N=$(tr -d ' \\t\\r\\n' 2>/dev/null < /proc/nduid); "
	"if hex40 \"$N\"; then echo \"$N\"; exit 0; fi; "
	"S=$(sed -n 's/^androidboot\\.serialno = \"\\(.*\\)\"$/\\1/p' /proc/bootconfig 2>/dev/null); "
	"if [ -n \"$S\" ]; then printf %s \"$S\" | sha1sum; else sha1sum < /etc/machine-id; fi";

/* ---- a growing string ---- */

typedef struct {
	char *s;
	size_t len, cap;
	int failed;
} str_t;

static void str_add(str_t *b, const char *s, size_t n)
{
	if (b->failed) return;
	if (b->len + n + 1 > b->cap) {
		size_t cap = b->cap ? b->cap : 256;
		char *p;
		while (b->len + n + 1 > cap) cap *= 2;
		p = platform_calloc(cap);
		if (!p) { b->failed = 1; return; }
		if (b->s) {
			memcpy(p, b->s, b->len);
			platform_free(b->s);
		}
		b->s = p;
		b->cap = cap;
	}
	memcpy(b->s + b->len, s, n);
	b->len += n;
	b->s[b->len] = 0;
}

static void str_cat(str_t *b, const char *s)
{
	str_add(b, s, strlen(s));
}

/* A word for the device's sh: single-quoted, with each ' as '\''. */
static void str_quote(str_t *b, const char *s)
{
	str_cat(b, "'");
	for (; *s; s++) {
		if (*s == '\'') str_cat(b, "'\\''");
		else str_add(b, s, 1);
	}
	str_cat(b, "'");
}

/* ---- the client's side: novacom packets ---- */

static void put32(unsigned char *b, uint32_t v)
{
	b[0] = v & 0xff; b[1] = (v >> 8) & 0xff; b[2] = (v >> 16) & 0xff; b[3] = (v >> 24) & 0xff;
}

static uint32_t get32(const unsigned char *b)
{
	return b[0] | (b[1] << 8) | (b[2] << 16) | ((uint32_t)b[3] << 24);
}

/* One packet, header and payload in one write: the novacom client reads a payload straight
 * after its header. */
static int send_packet(int fd, uint32_t type, const void *data, size_t len)
{
	unsigned char stackbuf[HEADER_SIZE + 4096];
	unsigned char *p = len <= 4096 ? stackbuf : platform_calloc(HEADER_SIZE + len);
	int rc;
	if (!p) return -1;
	put32(p, PACKET_MAGIC);
	put32(p + 4, 1);
	put32(p + 8, (uint32_t)len);
	put32(p + 12, type);
	if (len) memcpy(p + HEADER_SIZE, data, len);
	rc = adb_write_all(fd, p, HEADER_SIZE + len);
	if (p != stackbuf) platform_free(p);
	return rc;
}

/* Data of any length, in packets no bigger than a device's. */
static int send_data(int fd, uint32_t type, const unsigned char *data, size_t len)
{
	while (len > 0) {
		size_t n = len > CHUNK ? CHUNK : len;
		if (send_packet(fd, type, data, n) < 0) return -1;
		data += n;
		len -= n;
	}
	return 0;
}

static int send_oob(int fd, uint32_t message, uint32_t value)
{
	unsigned char m[OOB_SIZE];
	memset(m, 0, sizeof(m));
	put32(m, message);
	put32(m + 4, value);
	return send_packet(fd, TYPE_OOB, m, sizeof(m));
}

/* novacomd's answer for a command it won't or can't carry out: a line and a NUL. */
static void send_refusal(int fd, const char *line)
{
	adb_write_all(fd, line, strlen(line) + 1);
}

static int send_ok(int fd)
{
	return adb_write_all(fd, "ok 0\n", 5);
}

/* One packet from the client; *data is platform_calloc'd. 0, or -1 when the client has gone. */
static int read_packet(int fd, uint32_t *type, unsigned char **data, uint32_t *len)
{
	unsigned char h[HEADER_SIZE];
	*data = NULL;
	if (adb_read_all(fd, h, sizeof(h)) < 0 || get32(h) != PACKET_MAGIC)
		return -1;
	*len = get32(h + 8);
	*type = get32(h + 12);
	if (*len > MAX_PACKET) return -1;
	*data = platform_calloc(*len ? *len : 1);
	if (!*data) return -1;
	if (*len && adb_read_all(fd, *data, *len) < 0) {
		platform_free(*data);
		*data = NULL;
		return -1;
	}
	return 0;
}

/* ---- the device's side: adb's shell protocol ---- */

static int shell_send(int fd, int id, const void *data, uint32_t len)
{
	unsigned char stackbuf[5 + 4096];
	unsigned char *p = len <= 4096 ? stackbuf : platform_calloc(5 + len);
	int rc;
	if (!p) return -1;
	p[0] = (unsigned char)id;
	put32(p + 1, len);
	if (len) memcpy(p + 5, data, len);
	rc = adb_write_all(fd, p, 5 + len);
	if (p != stackbuf) platform_free(p);
	return rc;
}

/* One packet from the device; *data is platform_calloc'd. 0, or -1 when the stream has ended. */
static int shell_read(int fd, int *id, unsigned char **data, uint32_t *len)
{
	unsigned char h[5];
	*data = NULL;
	if (adb_read_all(fd, h, sizeof(h)) < 0) return -1;
	*id = h[0];
	*len = get32(h + 1);
	if (*len > MAX_PACKET) return -1;
	*data = platform_calloc(*len ? *len : 1);
	if (!*data) return -1;
	if (*len && adb_read_all(fd, *data, *len) < 0) {
		platform_free(*data);
		*data = NULL;
		return -1;
	}
	return 0;
}

/* A shell on the device running script, or -1. */
static int shell_open(const char *serial, const char *mode, const char *script, int timeout_ms)
{
	str_t req = {0};
	int fd;
	str_cat(&req, "shell,v2,");
	str_cat(&req, mode);
	str_cat(&req, ":");
	str_cat(&req, script);
	fd = req.failed ? -1 : adb_open_service(serial, req.s, timeout_ms);
	platform_free(req.s);
	return fd;
}

/* Runs script to the end: its stdout into out (up to size - 1 bytes), and its exit code; -1 if
 * the device couldn't be asked, -2 if its adbd hasn't adb's shell protocol. */
int luneos_shell_capture(const char *serial, const char *script, char *out, size_t size, int timeout_ms)
{
	size_t got = 0;
	int code = -1;
	int fd = shell_open(serial, "raw", script, timeout_ms);
	if (fd < 0) return fd;      /* -2: no shell protocol */
	for (;;) {
		int id;
		unsigned char *d;
		uint32_t n;
		if (shell_read(fd, &id, &d, &n) < 0) break;
		if (id == SHELL_STDOUT && got + n < size) {
			memcpy(out + got, d, n);
			got += n;
		} else if (id == SHELL_EXIT && n >= 1) {
			code = d[0];
		}
		platform_free(d);
		if (id == SHELL_EXIT) break;
	}
	if (size) out[got < size ? got : size - 1] = 0;
	platform_closesocket(fd);
	return code;
}

/* ---- commands ---- */

typedef struct {
	char *tokens[MAX_TOKENS];
	int count;
	const char *verb, *scheme, *path;
	char **args;
	int nargs;
} command_t;

/* Splits a command line as novacomd's tokenizer does: white space, with \ escaping. */
static int split_command(char *line, command_t *c)
{
	char *in = line, *out = line;
	int at = -1, i;
	memset(c, 0, sizeof(*c));
	while (*in && c->count < MAX_TOKENS) {
		while (*in == ' ' || *in == '\t' || *in == '\r') in++;
		if (!*in) break;
		c->tokens[c->count++] = out;
		while (*in && *in != ' ' && *in != '\t' && *in != '\r') {
			if (*in == '\\' && in[1]) in++;
			*out++ = *in++;
		}
		if (*in) in++;
		*out++ = 0;
	}
	/* Verb options (novacom's `run -t`) come before the url, and are ignored. */
	for (i = 1; i < c->count; i++)
		if (strstr(c->tokens[i], "://")) { at = i; break; }
	if (c->count == 0 || at < 0) return -1;
	c->verb = c->tokens[0];
	c->scheme = c->tokens[at];
	{
		char *sep = strstr(c->tokens[at], "://");
		*sep = 0;
		c->path = sep + 3;
	}
	c->args = &c->tokens[at + 1];
	c->nargs = c->count - at - 1;
	return 0;
}

/* novacomd ran from /, so `run file://bin/cat` named /bin/cat. */
static void add_path(str_t *b, const char *path)
{
	if (path[0] == '/') {
		str_quote(b, path);
	} else {
		str_t p = {0};
		str_cat(&p, "/");
		str_cat(&p, path);
		str_quote(b, p.failed ? path : p.s);
		platform_free(p.s);
	}
}

static const char *base_name(const char *path)
{
	const char *slash = strrchr(path, '/');
	return slash ? slash + 1 : path;
}

/* Calls to webOS's application manager that LuneOS's LunaAppManager doesn't answer, made of
 * LuneOS's SAM instead (see the top). The tools call luna-send in a `sh -c` command line,
 * `exec /usr/bin/luna-send -n 1 palm://<service>/<method> '<json>' 2>/dev/null`, so the url is
 * found anywhere in an argument, and where a call needs more than its url changing, the rest
 * is done in that command line:
 *
 * - listApps: SAM's answer has the same shape.
 * - running: SAM lists every app (LunaAppManager's list is empty), each with an `instanceId`;
 *   each instance's `processid` becomes its instanceId, which is what close is then given.
 * - close: `{"processId": <that instanceId>}` becomes SAM's `{"instanceId": ...}`. */
#define LEGACY_APPMGR "com.palm.applicationManager/"
#define SAM           "luna://com.webos.applicationManager/"
#define RUNNING_SED \
	"sed -E 's/\"processid\":\"[^\"]*\",//g; s/,\"processid\":\"[^\"]*\"//g; " \
	"s/\"instanceId\":\"([^\"]*)\"/\"instanceId\":\"\\1\",\"processid\":\"\\1\"/g'"

static const struct {
	const char *method, *to;
	const char *rename_from, *rename_to;     /* in the call's parameters */
	const char *filter;                      /* for its answer */
} sam_calls[] = {
	{"listApps", SAM "listApps", NULL, NULL, NULL},
	{"running", SAM "running", NULL, NULL, RUNNING_SED},
	{"close", SAM "close", "\"processId\"", "\"instanceId\"", NULL},
};

static int method_char(char ch)
{
	return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '_';
}

/* A legacy application manager url at p, as palm:// or luna://: its sam_calls entry, or -1. */
static int sam_call_at(const char *p, size_t *len)
{
	size_t i, scheme;
	if (strncmp(p, "palm://" LEGACY_APPMGR, 7 + strlen(LEGACY_APPMGR)) == 0 ||
	    strncmp(p, "luna://" LEGACY_APPMGR, 7 + strlen(LEGACY_APPMGR)) == 0)
		scheme = 7 + strlen(LEGACY_APPMGR);
	else
		return -1;
	for (i = 0; i < sizeof(sam_calls) / sizeof(sam_calls[0]); i++) {
		size_t m = strlen(sam_calls[i].method);
		if (strncmp(p + scheme, sam_calls[i].method, m) == 0 && !method_char(p[scheme + m])) {
			*len = scheme + m;
			return (int)i;
		}
	}
	return -1;
}

/* s with every from replaced by to, into b. */
static void str_replace_all(str_t *b, const char *s, const char *from, const char *to)
{
	size_t n = strlen(from);
	const char *hit;
	while ((hit = strstr(s, from))) {
		str_add(b, s, hit - s);
		str_cat(b, to);
		s = hit + n;
	}
	str_cat(b, s);
}

/* An argument, quoted, with each call in sam_calls made of SAM. */
static void add_arg(str_t *b, const char *arg)
{
	str_t mapped = {0}, renamed = {0};
	const char *p = arg, *out;
	int call = -1;
	while (*p) {
		size_t len;
		int i = sam_call_at(p, &len);
		if (i >= 0) {
			str_cat(&mapped, sam_calls[i].to);
			call = i;
			p += len;
		} else {
			str_add(&mapped, p++, 1);
		}
	}
	if (call < 0 || mapped.failed || !mapped.s) {
		str_quote(b, arg);
		platform_free(mapped.s);
		return;
	}
	out = mapped.s;
	if (sam_calls[call].rename_from) {
		str_replace_all(&renamed, mapped.s, sam_calls[call].rename_from, sam_calls[call].rename_to);
		if (!renamed.failed && renamed.s) out = renamed.s;
	}
	/* The answer's filter goes on the end of luna-send's command line. */
	if (sam_calls[call].filter && strstr(out, "luna-send ")) {
		str_t piped = {0};
		str_cat(&piped, out);
		str_cat(&piped, " | ");
		str_cat(&piped, sam_calls[call].filter);
		str_quote(b, piped.failed || !piped.s ? out : piped.s);
		platform_free(piped.s);
	} else {
		str_quote(b, out);
	}
	platform_free(renamed.s);
	platform_free(mapped.s);
}

/* The command itself, quoted, with arg number skip (if >= 0) replaced by replacement. */
static void add_exec(str_t *b, const command_t *c, int skip, const char *replacement)
{
	int i;
	add_path(b, c->path);
	for (i = 0; i < c->nargs; i++) {
		str_cat(b, " ");
		if (i == skip) str_quote(b, replacement);
		else add_arg(b, c->args[i]);
	}
}

/* /var/log/messages, where the device has none: the journal in syslog's format. tail's -n and
 * -f become journalctl's (the TouchPad's tail gave 10 lines unless told); anything else reads
 * the whole journal on its stdin in place of the file. */
static void add_log_command(str_t *b, const command_t *c, int file_arg)
{
	str_cat(b, "if [ -e /var/log/messages ]; then exec ");
	add_exec(b, c, -1, NULL);
	str_cat(b, "; fi; ");
	if (strcmp(base_name(c->path), "tail") == 0) {
		const char *lines = "10";
		int follow = 0, i;
		for (i = 0; i < c->nargs; i++) {
			const char *a = c->args[i];
			if (strcmp(a, "-f") == 0 || strcmp(a, "-F") == 0) follow = 1;
			else if (strcmp(a, "-n") == 0 && i + 1 < c->nargs) lines = c->args[++i];
			else if (strncmp(a, "-n", 2) == 0 && a[2]) lines = a + 2;
		}
		/* journalctl takes a count, not tail's +N. */
		if (lines[0] == '+' || strspn(lines, "0123456789") != strlen(lines)) lines = "all";
		str_cat(b, JOURNAL " -n ");
		str_quote(b, lines);
		if (follow) str_cat(b, " -f");
		str_cat(b, " | " SYSLOG_SED);
	} else {
		str_cat(b, JOURNAL " | " SYSLOG_SED " | ");
		add_exec(b, c, file_arg, "-");
	}
}

/* What a run does on the device. The checks answer as novacomd would; after them, MARKER. */
static void build_run(str_t *b, const command_t *c)
{
	int i, log_arg = -1;
	str_cat(b, "P=");
	add_path(b, c->path);
	str_cat(b, "; [ -e \"$P\" ] || exit 120; [ -f \"$P\" ] && [ -x \"$P\" ] || exit 121; printf K; ");
	for (i = 0; i < c->nargs; i++)
		if (strcmp(c->args[i], "/var/log/messages") == 0) { log_arg = i; break; }
	if (log_arg >= 0) {
		add_log_command(b, c, log_arg);
	} else {
		str_cat(b, "exec ");
		add_exec(b, c, -1, NULL);
	}
}

static void build_get(str_t *b, const char *path)
{
	if (strcmp(path, "/etc/palm-build-info") == 0 || strcmp(path, "etc/palm-build-info") == 0) {
		/* Where there is none: LuneOS by name, which webos-tools.jar recognises. */
		str_cat(b,
			"printf K; P=/etc/palm-build-info; [ -e $P ] && exec cat $P; "
			". /etc/os-release; "
			"echo \"PRODUCT_VERSION_STRING=LuneOS ${VERSION_ID:-$VERSION}\"; "
			"echo BUILDNAME=LuneOS; "
			"[ -r /etc/version ] && echo \"BUILDNUMBER=$(cat /etc/version)\"; "
			"[ -r /etc/luneos-release ] && echo \"LUNEOS_RELEASE=$(cat /etc/luneos-release)\"; "
			"exit 0");
		return;
	}
	str_cat(b, "P=");
	add_path(b, path);
	str_cat(b, "; [ -f \"$P\" ] && [ -r \"$P\" ] || exit 122; printf K; exec cat \"$P\"");
}

static void build_put(str_t *b, const char *path)
{
	str_cat(b, "P=");
	add_path(b, path);
	str_cat(b, "; ( : > \"$P\" ) 2>/dev/null || exit 122; printf K; exec cat > \"$P\"");
}

enum { KIND_GET, KIND_PUT, KIND_RUN, KIND_TTY };

/* Carries one command out, from the device's first answer to its exit code. */
static void serve_shell(int client, const char *serial, int kind, const char *mode, const char *script)
{
	int dev = shell_open(serial, mode, script, 0);
	int started = (kind == KIND_TTY), stdin_open = 1, code = -1;
	unsigned char *pending = NULL;          /* stderr before the marker */
	uint32_t pending_len = 0;

	if (dev < 0) {
		send_refusal(client, "device not responding\n");
		return;
	}
	if (started && send_ok(client) < 0) goto out;

	for (;;) {
		struct pollfd fds[2];
		int nfds = started ? 2 : 1;
		/* poll() leaves the client's revents alone until it is polled, and the device's answer
		 * can start the command part way through this pass: stack garbage there would have
		 * read_packet wait for a client that has nothing to say (a hang, on Windows' build). */
		memset(fds, 0, sizeof(fds));
		fds[0].fd = dev;
		fds[0].events = POLLIN;
		fds[1].fd = client;
		fds[1].events = POLLIN;
		if (poll(fds, nfds, -1) < 0) {
			if (errno == EINTR) continue;
			break;
		}

		if (fds[0].revents & (POLLIN | POLLHUP | POLLERR)) {
			int id;
			unsigned char *d, *p;
			uint32_t n;
			if (shell_read(dev, &id, &d, &n) < 0) break;   /* gone without an exit code */
			p = d;
			if (id == SHELL_EXIT) {
				code = n >= 1 ? d[0] : 255;
				platform_free(d);
				break;
			}
			if (!started && id == SHELL_STDOUT && n >= 1 && d[0] == MARKER) {
				started = 1;
				p++;
				n--;
				if (send_ok(client) < 0) { platform_free(d); goto out; }
				if (pending_len && send_data(client, TYPE_ERR, pending, pending_len) < 0) { platform_free(d); goto out; }
				platform_free(pending);
				pending = NULL;
				pending_len = 0;
			} else if (!started && id == SHELL_STDERR) {
				unsigned char *more = platform_calloc(pending_len + n + 1);
				if (more) {
					if (pending) memcpy(more, pending, pending_len);
					memcpy(more + pending_len, d, n);
					platform_free(pending);
					pending = more;
					pending_len += n;
				}
				n = 0;
			}
			if (started && n && (id == SHELL_STDOUT || id == SHELL_STDERR)) {
				if (send_data(client, id == SHELL_STDERR ? TYPE_ERR : TYPE_DATA, p, n) < 0) {
					platform_free(d);
					goto out;
				}
			}
			platform_free(d);
		}

		if (started && (fds[1].revents & (POLLIN | POLLHUP | POLLERR))) {
			uint32_t type, n;
			unsigned char *d;
			/* The client closing the connection ends the command, as the channel closing did:
			 * adbd hangs up on it when its stream closes. */
			if (read_packet(client, &type, &d, &n) < 0) goto out;
			if (type == TYPE_DATA) {
				if (stdin_open && n) shell_send(dev, SHELL_STDIN, d, n);
			} else if (type == TYPE_OOB && n >= 8) {
				uint32_t msg = get32(d), value = get32(d + 4);
				if (msg == OOB_EOF && value == 0 && stdin_open) {
					shell_send(dev, SHELL_CLOSE_STDIN, NULL, 0);
					stdin_open = 0;
				} else if (msg == OOB_RESIZE && n >= 12 && kind == KIND_TTY) {
					char size[64];
					snprintf(size, sizeof(size), "%ux%u,0x0", (unsigned)value, (unsigned)get32(d + 8));
					shell_send(dev, SHELL_WINSIZE, size, (uint32_t)strlen(size));
				} else if (msg == OOB_SIGNAL) {
					if (kind == KIND_TTY) {
						/* A terminal's signals are its keys. */
						char key = value == 2 ? 0x03 : value == 3 ? 0x1c : value == 20 ? 0x1a : 0;
						if (key) shell_send(dev, SHELL_STDIN, &key, 1);
					} else {
						/* adb has no signals; hanging up ends the command. */
						code = 128 + (int)value;
						platform_free(d);
						break;
					}
				}
			}
			platform_free(d);
		}
	}

	if (!started) {
		send_refusal(client,
			code == EXIT_NOT_FOUND ? "file does not exist\n" :
			code == EXIT_NOT_EXEC ? "not an executable file\n" :
			code == EXIT_OPEN_FAILED ? "file open failed\n" : "device not responding\n");
		goto out;
	}
	if (kind == KIND_PUT) {
		send_oob(client, OOB_EOF, 0);
	} else {
		send_oob(client, OOB_EOF, 1);
		if (kind != KIND_GET) send_oob(client, OOB_EOF, 2);
	}
	send_oob(client, OOB_RETURN, code < 0 ? 255 : (uint32_t)code);
out:
	platform_free(pending);
	platform_closesocket(dev);
}

static void serve_nduid(int client, const char *nduid)
{
	char line[NOVACOM_NDUID_STRLEN + 1];
	snprintf(line, sizeof(line), "%s\n", nduid);
	if (send_ok(client) < 0) return;
	send_packet(client, TYPE_DATA, line, strlen(line));
	send_oob(client, OOB_EOF, 1);
	send_oob(client, OOB_RETURN, 0);
}

void luneos_serve(int client, const char *serial, const char *nduid)
{
	char *line = platform_calloc(MAX_LINE);
	size_t len = 0;
	command_t c;
	str_t script = {0};
	char op[16];

	if (!line) return;
	for (;;) {
		char ch;
		if (len + 1 >= MAX_LINE || adb_read_all(client, &ch, 1) < 0) goto done;
		if (ch == '\n') break;
		line[len++] = ch;
	}
	line[len] = 0;

	if (!strstr(line, "file:///proc/nduid"))
		TRACEL(LOG_TRACE, "luneos %s: %s\n", serial, line);
	if (split_command(line, &c) < 0) {
		send_refusal(client, "unrecognized command\n");
		goto done;
	}
	snprintf(op, sizeof(op), "%s %s", c.verb, c.scheme);
	if (strcasecmp(op, "get file") == 0 && strcmp(c.path, "/proc/nduid") == 0) {
		serve_nduid(client, nduid);
	} else if (strcasecmp(op, "get file") == 0) {
		build_get(&script, c.path);
		if (!script.failed) serve_shell(client, serial, KIND_GET, "raw", script.s);
	} else if (strcasecmp(op, "put file") == 0) {
		build_put(&script, c.path);
		if (!script.failed) serve_shell(client, serial, KIND_PUT, "raw", script.s);
	} else if (strcasecmp(op, "run file") == 0) {
		build_run(&script, &c);
		if (!script.failed) serve_shell(client, serial, KIND_RUN, "raw", script.s);
	} else if (strcasecmp(op, "open tty") == 0) {
		serve_shell(client, serial, KIND_TTY, "TERM=xterm,pty", "");
	} else {
		send_refusal(client, "unrecognized command\n");
	}
done:
	platform_free(script.s);
	platform_free(line);
}
