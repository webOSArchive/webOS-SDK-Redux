# LuneOS devices

[LuneOS](https://www.webos-ports.org) is the community's webOS for phones and tablets that
shipped with Android (Halium). This SDK's tools work with a LuneOS device as they work with a
TouchPad, a Pre or [Lunacy](LUNACY.md): `novacom`, `novaterm`, `palm-install`, `palm-launch`,
`palm-run` and `palm-log`.

```
$ novacom -l
44079 c37f7a3418b2688e6d933844b48ba803061b4fac usb topaz-linux
53167 8160c5a0ff02abbdbdda41d4ec42385c58bbf874 adb luneos

$ palm-install -d luneos com.example.app_1.0.0_all.ipk
$ palm-launch -d luneos com.example.app
$ palm-log -d luneos -f com.example.app
```

## What you need

- **A LuneOS device with adb**, attached and authorised (`adb devices` lists it as `device`).
  LuneOS runs its own adbd, with a root shell, when developer mode and USB debugging are on
  (`/var/luna/dev-mode-enabled` and `/var/usb-debugging-enabled`).
- **adb** on the host, with its server running (any `adb` command starts it).
- **This SDK's novacomd**, built from this repo, and **its `webos-tools.jar`**, which recognises
  LuneOS by name (below). An installed SDK's jar can be brought up to date in place with
  `patch-webos-tools-version.py <path to the jar>`.

Nothing is installed on the device, and there is nothing to configure. novacomd asks the adb
server you already run which devices are attached, as it does for Lunacy, and lists each one
whose `/etc/os-release` says `ID=luneos`. It asks each device that once, while it stays
attached. `novacomd -A` (`--no-adb`) turns the search off, for Lunacy and LuneOS alike.

## Choosing the device

LuneOS devices are listed after USB and TCP devices, with the connection type `adb` and the
device type `luneos`, so the default device is still a TouchPad if one is attached:

| | |
|---|---|
| `-d luneos` | the first LuneOS device |
| `-d adb` | the first adb device (Lunacy or LuneOS) |
| `-d <nduid>` or `-d <port>` | one device among several |

## How it works

A webOS device runs novacomd's device side, and Lunacy serves it on a socket. LuneOS has
neither, so for a LuneOS device the host's novacomd plays the device's part itself
(`novacomd/src/host/luneos.c`). Each client connection to a LuneOS device's port gets the
answer a device's novacomd gives a channel (a command line, then `ok 0` and the packet
stream), and novacomd carries each command out through adb's shell protocol (v2), which keeps
stdout, stderr, the exit code and the closing of stdin apart:

| novacom | on the device, through adb |
|---|---|
| `run file://<path> <args>` | the command, its arguments quoted for `sh`, without a terminal |
| `get file://<path>` | `cat <path>` |
| `put file://<path>` | `cat > <path>` |
| `open tty://0` (novaterm) | a login shell on a pseudo-terminal (`TERM=xterm`), with the terminal's size |

Before it answers `ok 0`, each command checks what novacomd would, and gives novacomd's own
answers: `file does not exist`, `not an executable file`, `file open failed`. Nothing is added
to the novacom protocol, and nothing in the tools changes except the device check below.

Commands run as root on the device's own system, so `run`'s paths are the device's, as on a
TouchPad. Interrupting a command (`palm-log -f`, say) closes its adb stream, and adbd hangs
up on it.

## What LuneOS hasn't got, made up

LuneOS is webOS's descendant, not webOS 3.0.5, and a few things the tools rely on are missing
or different. novacomd fills them in, and only where the device hasn't got its own:

- **`/etc/palm-build-info`.** Read by every tool first. Where there is none, `get` answers
  from `/etc/os-release`:

  ```
  PRODUCT_VERSION_STRING=LuneOS 1.0
  BUILDNAME=LuneOS
  BUILDNUMBER=20180309123456
  LUNEOS_RELEASE=Rockhopper release 1.0-wrynose-unofficial (luneos-Espressino)
  ```

  `webos-tools.jar` recognises `LuneOS` by name, as it does `Lunacy`, and treats it as webOS
  1.5 or later; see [SDK-VERSION-DETECTION.md](SDK-VERSION-DETECTION.md). Only `get` makes it
  up: `novacom run file:///bin/cat -- /etc/palm-build-info` reads the device's own file, if any.
- **`/proc/nduid`.** LuneOS has no `/proc/nduid` file. novacomd lists the device by the id its
  webOS Community Account knows it by, so the SDK and the account's device list name a device
  alike: `com.palm.deviceprofile/getDeviceProfile`'s `nduId`, from
  org.webosports.service.communityaccount. That is a keyed hash of the platform nduid, made
  with a key the device keeps on its data partition, so **it changes after a data wipe or
  reflash**, and the device is listed under a new nduid from then on. Where the device has no
  such service or id, novacomd takes the platform nduid as nyx reports it (`nyx-cmd DeviceInfo
  query nduid`: SHA-1 of the bootloader's serial number on Halium devices, a random one made
  once on mainline ones), then the device's `/proc/nduid`, then a SHA-1 of
  `androidboot.serialno` in `/proc/bootconfig`, then a SHA-1 of `/etc/machine-id`. Only an
  answer of 40 hex digits counts at each step. Asking the service may start it, so the check
  for a LuneOS device allows up to 10 seconds.
- **`/var/log/messages`.** LuneOS logs to the journal. Where the file doesn't exist, a command
  that reads it reads the journal instead, in webOS's syslog format, which is what `palm-log`
  parses: `tail [-n N] [-f] /var/log/messages` becomes `journalctl -n N [-f]`, and anything
  else (`palm-log`'s `grep <appid> /var/log/messages`) reads the whole journal on its stdin. A
  web app's console message, as LuneOS's WebAppMgr logs it,

  ```
  webapp-mgr.sh[16679]: [16679:16679:WARNING:CONSOLE:7] com.example.app "Hello", source: file:///…/index.html (7)
  ```

  becomes LunaSysMgr's line, as Lunacy writes it:

  ```
  2026-12-07T21:56:42.289671Z [0] luneos user.warning LunaSysMgr: {LunaSysMgrJS}: com.example.app: Hello, file:///…/index.html:7
  ```

  `console.log`, `info` and `debug` are `notice`, `warn` is `warning`, `error` is `crit`, as on
  the TouchPad. Every other journal line becomes `user.info <process>: <message>`.
- **The application manager.** LuneOS answers webOS's `com.palm.applicationManager`, but its
  `listApps` (which `palm-launch` and `palm-log` ask before anything else) doesn't exist, and its
  `running` list is always empty, so `palm-launch -c` would find nothing to close. novacomd asks
  LuneOS's own application manager (SAM, `com.webos.applicationManager`) instead: `listApps`
  as it is, since SAM's answer has the same shape; `running` with each instance's `instanceId`
  as its `processid`; and `close` with that instanceId. `launch`, and the installer's
  `installNoVerify` and `remove`, are LuneOS's own and work unchanged.

## What isn't there

- **Installing the same version again fails** with `FAILED_IPKG_INSTALL`: LuneOS's installer
  runs `opkg install` without `--force-reinstall`, and opkg refuses a package whose version is
  already installed, where HP's installer replaced it. That includes `palm-run` of an app
  that is already installed. Remove it first (`palm-install -d luneos -r <appid>`), or raise
  the version in `appinfo.json`. The fix belongs in LuneOS's installer.
- `connect tcp-port://` (port forwarding, used by the old debugger) answers `unrecognized
  command`, as on Lunacy. WebAppMgr's Chromium has its own remote debugging.
- `palm-log --system-log-level` sets a level on webOS's `com.palm.logctld`, which LuneOS
  hasn't got; it fails with the bus's own error.
- A console message with line breaks in it is only partly shown: the journal prints its later
  lines on their own, and they aren't LunaSysMgr lines.
- The novacom client itself joins `run`'s arguments with spaces, so `novacom run file:///bin/sh
  -- -c 'echo hi'` reaches the device as `sh -c echo hi`, as it would a TouchPad. The SDK's
  tools escape their arguments and aren't affected.
- novacomd has to ask adb's server for a shell for each command, so a command starts a little
  more slowly than on a USB TouchPad (tens of milliseconds).

## Tested

On macOS (Apple Silicon), 7 December 2026, against a Pixel 6a (bluejay) on LuneOS 1.0
(Rockhopper, unofficial build) over USB adb: `novacom -l`, `run` (stdout, stderr and the exit
code apart), `get` and `put` (a 300 KB binary file round trip, byte for byte), novacomd's
refusals, novaterm (login shell, terminal size), `palm-install` (and `-l`, `-r`),
`palm-launch` (and `-l`, `-c`), `palm-log` (and `-f`, which leaves nothing running on the
device when stopped) and `palm-run`.

Not yet tested: Wi-Fi adb, a Linux or Windows host (Windows needs `windows\novacomd.exe`
rebuilt from these sources; see [WINDOWS.md](WINDOWS.md)), and devices whose `adb shell`
lands in the Android container rather than on LuneOS's own system, which novacomd won't
recognise as LuneOS.
