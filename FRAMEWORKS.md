# The SDK's Enyo and Mojo

This covers Enyo 1.0 and Mojo, webOS's own frameworks. Enyo 2, which apps bundle rather than
take from the OS, and which the SDK holds as a copy of webOSArchive's forks, is at the end:
[Enyo 2.5](#enyo-25).

The frameworks under `Current/share/framework/` are what the SDK's samples and templates load
when you open them in a desktop browser. An app on a device doesn't use them: a TouchPad, a Pre
or [Lunacy](https://github.com/webOSArchive/Lunacy) gives an app the framework the OS carries.

They also ship in apps. There is one modernized SDK for every project, and no project keeps a
copy of its own (codepoet, 2026-12-10): an app that runs off webOS bundles the SDK's Enyo at
build time rather than carrying its own `enyo/` folder.
[Papyrus](https://github.com/webOSArchive/webos-papyrus-ereader), the webOS Archive ePub reader,
was the first; the [enyo1-bootplate](https://github.com/webOSArchive/enyo1-bootplate), which new
Enyo 1 apps start from, does the same (its `build.sh` takes `share/framework/enyo/1.0/framework`
from the SDK's `origin/main` into a git-ignored `enyo-app/enyo/`). So a change here reaches
shipped apps, not just a preview: treat it with a release's care, and check it in a current
mobile engine as well as on the desktop.

A fix any project makes to the frameworks comes back here, as a patch in `lunacy-pending/`
(below), and from here into Lunacy's series, which Lunacy checks for at each `fetch-assets.sh`.
Fixes flow both ways; nothing stays in one project.

Since 0.4 both are built from the reference TouchPad's own frameworks (webOS CE 3.1.0,
`/usr/palm/frameworks`), plus Lunacy's patches: the fixes that make webOS's frameworks behave
as they did on the TouchPad in a modern engine. Lunacy serves exactly the same Enyo to the apps
it runs, so a desktop preview, Lunacy and a TouchPad all start from one tree.

`update-frameworks.sh` rebuilds both:

```bash
./update-frameworks.sh [path/to/Lunacy] [path/to/touchpad-frameworks]
```

It needs GNU patch, as Lunacy's `fetch-assets.sh` does (on a Mac, `brew install gpatch`; the
script finds it as `gpatch`). A Mac's own `patch` passes the script's already-applied check on a
file the patch isn't in, which silently left Mojo's 0003 out. Lunacy defaults to `../Lunacy`. The TouchPad's frameworks (`enyo-0.10`, `mojo`, `mojocommon`,
copied off a device) default to Lunacy's `Workbench/vendor/touchpad`, which is not in Lunacy's
repository; pass your own copy if it lives elsewhere. Each framework's `NOTICE` records the
Lunacy revision its patches came from. Re-run it when Lunacy's patch series changes, and commit
the result.

## Enyo 1.0

The device's tree with Lunacy's series (`LunaRuntimes/enyo-1.0/patches`, documented in its
[CHANGES.md](https://github.com/webOSArchive/Lunacy/blob/main/LunaRuntimes/enyo-1.0/CHANGES.md))
applied with no fuzz; a patch that no longer applies stops the script.

A patch made here for Lunacy's series, before Lunacy has it, goes in `lunacy-pending/enyo-1.0/`
under the name it will have there. The script applies it after Lunacy's series and names it in
the `NOTICE`; once Lunacy carries a patch of that name, the script applies Lunacy's copy, skips
this one and says to delete it. This is how a fix any project makes to the frameworks reaches
the rest: one SDK, no splinters (codepoet, 2026-12-10); Lunacy's `fetch-assets.sh` lists what is
waiting here. Pending now: nothing. 0018 (LuneOS) and 0019 and 0020 (Papyrus) came this way and
are in Lunacy's series (0019 and 0020 since Lunacy 4eb8cb6b, 2026-12-10).

0.3 shipped the copy from HP's 3.0.5 SDK. Its built `enyo-build.js` is byte-identical to the
TouchPad's, but it lacked the device's localized `resources/` folders and some of its
libraries (`lib/networkproxy`, newer `accounts` files). Measured against 0.3 by rendering every
Enyo example and template in headless Chromium: all draw the same except the Key Manager
sample, whose algorithm picker read "AE" and now reads "AES" (the flex-box fixes, patches 0003 and 0004).

What the patches do in a desktop browser:

| Patch | Effect here |
|---|---|
| 0001 screen orientation | none (only Luna calls `Mojo.screenOrientationChanged`) |
| 0002 `enyo.WebView` over an iframe | the control shows a page instead of an `<object>` that throws |
| 0003, 0004 flex shares | boxes split and size as on the TouchPad's WebKit |
| 0005 native web view | none (it only takes over inside Lunacy) |

**0018, PasswordInput's Show/Hide control** (from LuneOS,
[webOS-ports/enyo-1.0@4efd9b9](https://github.com/webOS-ports/enyo-1.0/commit/4efd9b9332a7cd00319b23ddf5adbc427d07c417)).
`{kind: "PasswordInput", revealable: true}` puts a Show/Hide control at the right end of the
field; a tap switches the `<input>` between `password` and `text` on the node, leaving the
focus and the text where they were. It goes back to masked when the value is set to `""`, when
the field is hidden and when `revealable` is switched off, and a disabled field can be masked
but not revealed. A PasswordInput now holds autocorrect, spell checking and word completion off
and capitals lowercase whatever the app asks for, and sets `autocomplete="off"` while revealed.
It is off by default, and an older Enyo ignores the property, so an app that asks for it still
runs on a TouchPad, masked. The libraries' sign-in fields ask for it: Wi-Fi's join password,
Accounts' credentials, authlib's set-device-password dialog and the captive portal. The SDK adds
what LuneOS's commit left out: "Show" and "Hide" in the framework's string tables (de, es, fr,
it), in `source/resources`; on the device `build/resources` is a link to it, and
`update-frameworks.sh`, whose `cp -L` makes the link a copy, refreshes that copy after patching. Checked in headless Chromium, from
`build/enyo-build.js` and from `source/` (`?debug=1`): 29 checks each, covering the type, the
caption, the keyboard attributes, the kept node and text, re-masking, a disabled field, a
converted `inputType: "password"` field, one in a RowGroup and `setRevealable` at run time.

**Not on the TouchPad yet.** webOS CE 3.2.0's Enyo doesn't have it, so a desktop preview and
Lunacy show the control where a TouchPad shows a plain masked field (codepoet's call: a future
webOS release takes it). The check page is Lunacy's
[LunaRuntimes/enyo-1.0/checks/0018-check.html](https://github.com/webOSArchive/Lunacy/blob/main/LunaRuntimes/enyo-1.0/checks/0018-check.html).

**0019, one tap is one tap again** (from Papyrus, the webOS Archive ePub reader). Off a webOS
device, Enyo turns touches into mouse events itself (`compatibility/webkitGesture.js`) and
listens with `document.ontouchstart`. Current engines (Chrome 56 and later, iOS Safari 15.4 and
later) make that listener passive, so its `preventDefault()` no longer stops the browser sending
its own mousedown, mouseup and click after the tap. Enyo got every tap twice. A popup opened
and closed at once, and a ToggleButton flipped on and straight back off. The patch stamps the
time at the end of each synthesized tap, once its mouseup and click have been handled (so a
handler that takes a while, rendering a Popup, does not use up the window), and drops a trusted
mousedown, mouseup or click that comes within 500 ms of it, as the dispatcher's first feature,
before any control sees it. The clock is `performance.now()` where there is one, so a wall clock
set back cannot hold the window open. dblclick is let through: nothing synthesizes one, so the
browser's is the only one Enyo gets, and SizeableImage (ImageView) zooms on it. A mouse never
synthesizes a tap, so clicks are untouched. Plain DOM listeners still get the browser's click. On a device and in Lunacy `window.PalmSystem` is set and this code never
runs. Checked in headless Chrome with real touch input through the DevTools protocol: before,
three taps on a ToggleButton fired six changes and a Menu opened from a Button was closed again
by the same tap; after, three changes and the Menu stays open. Mouse clicks 150 ms apart behave
the same in both. Papyrus has shipped the same filter on Android since 1.7.1.

**0020, border images draw in a current engine** (Lunacy's `AppServer.borderImageNeedsStyle`,
made once in the files). 2011 WebKit drew `-webkit-border-image` whatever the `border-style`;
a current engine computes the border width to 0 when the style is `none`, so the image is not
drawn. Onyx draws its buttons, toggles, radio groups, row groups and popups with border images,
and in a desktop preview they came out as flat boxes or not at all. Every rule that sets
`-webkit-border-image` to an image also gets `border-style: solid; border-color: transparent`:
559 rules in 77 stylesheets (`build/`, `source/` and `lib/`). Lunacy already does exactly this to
every stylesheet it serves, so it changes nothing there, and in Chrome a page drawn from the
patched files matches one drawn through Lunacy's rewrite pixel for pixel. Checked in headless
Chrome, Safari and Firefox. Chrome and Safari now draw every Onyx control as the TouchPad does.
Firefox improves but still needs the unprefixed `border-image` with `fill` (not done here). The
patch was made by script, with Lunacy's own two regular expressions. An app's own stylesheets
are not covered; Lunacy still rewrites those, and a desktop preview of an app that styles with
border images needs the same two declarations.

## Mojo (submission 506)

The SDK's own packaging stays: a desktop page loads `javascripts/`, which a device doesn't
have, where the device's browser had the framework compiled in. What changed:

- **The files a device links into `mojocommon` are there.** On a TouchPad much of submission 506
  (stylesheets, images, templates, localized resources) is symlinks into
  `/usr/palm/frameworks/mojocommon`. 0.3 shipped 483 of those links and no `mojocommon`, so
  every one pointed nowhere and a Mojo page had no stylesheets. Each is now the real file from
  the device, 489 in all.
- **Lunacy's patch 0003** (`scene-fills-its-scroller`): a scene is at least as tall as its
  card, which a modern engine needs because it has no `-webkit-palm-overflow`. Lunacy's 0001
  and 0002 change the compiled-in builtins, which a desktop page never loads, so they aren't
  applied.
- **The desktop forms of Lunacy's other Mojo patches** (`LunaRuntimes/mojo/sdk-patches` there):
  a fix Lunacy makes to the builtins, made again in `javascripts/`. The first is 0004
  (`whole-pixel-dimensions`, in `javascripts/view.js`): `Mojo.View.getDimensions` is
  `offsetWidth`, which a modern engine rounds up from fractional layout, and a TextField fixed
  at the rounded width drops below its label, so a labelled field comes out double height. A
  size that rounded up by under a pixel now comes back as the element's whole pixels, as the
  TouchPad's integer layout gave it. These files aren't refreshed from the device, so
  `update-frameworks.sh` leaves a patch that is already in place alone.
- **Widgets are cleaned up again** (`compat-mutation-events`, at the top of
  `javascripts/framework.js`). Mojo cleans a widget up when its element gets
  `DOMNodeRemovedFromDocument`, and a current browser fires no DOM mutation events, so no widget
  was ever cleaned up: every closed dialog left the focus guard it puts on its scene, which
  blurs any field taking focus. Where the browser lacks them, a `MutationObserver` sends
  `DOMNodeRemovedFromDocument` and `DOMNodeInsertedIntoDocument` as webOS's WebKit did. In
  Lunacy the same code is in its compat layer, which a desktop preview doesn't have.

Every Enyo or Mojo patch Lunacy makes comes here too: Lunacy's rule 4 says so, and each Mojo
entry in its [CHANGES.md](https://github.com/webOSArchive/Lunacy/blob/main/LunaRuntimes/mojo/CHANGES.md)
says how it reaches the SDK.

**Not done:** Mojo samples still don't open in a current desktop browser, in 0.3 or 0.4. They
close their `mojo.js` script tag XHTML-style (`<script … />`), which an HTML parser reads as an
unclosed tag that swallows the rest of the head, and they load the framework from the device
path `/usr/palm/frameworks/mojo/mojo.js`. Lunacy handles both with serve-time transforms; a
preview server for the SDK would have to do the same.

## Enyo 2.5

`share/framework/enyo/2.5/` is Enyo 2.5.1.1 with Onyx and Layout. Unlike Enyo 1.0, it isn't
taken from the OS: an app bundles it, and webOSArchive's Enyo 2 apps (Check Mate, FeedSpider 2,
Claude Chat, and the [enyo2-bootplate](https://github.com/webOSArchive/enyo2-bootplate) new ones
start from) run it on legacy webOS, LuneOS, Android and the web. It is in the SDK so the SDK
holds every framework webOS apps are written in, for reading as much as for building: its
source, its samples (`enyo/samples`, `lib/onyx/samples`, each Layout kind's `samples/`) and its
build tools.

**It is maintained elsewhere, and flows one way.** Enyo 1.0's source of truth is the TouchPad
plus Lunacy's series, and fixes from any project come back here first. Enyo 2's is
webOSArchive's forks: [enyo2](https://github.com/webOSArchive/enyo2),
[enyo2-onyx](https://github.com/webOSArchive/enyo2-onyx) and
[enyo2-layout](https://github.com/webOSArchive/enyo2-layout), branch `2.5-webosarchive` (each
fork's default). The apps take those as git submodules, and the SDK takes a copy:

```bash
./update-enyo2.sh                # clone the branch from GitHub
./update-enyo2.sh .. [ref]       # or use clones at ../enyo2, ../enyo2-onyx, ../enyo2-layout
```

It copies the three trees as they are at one commit, with nothing patched, and records the
commits in `NOTICE`. Given local clones, it refuses a commit that isn't pushed. So a fix to Enyo
2 goes on the fork's branch, the apps move their submodules (`git submodule update --remote`),
and then this script is re-run and the result committed. Never edit the copy here.

The layout is an app's: `enyo/` beside `lib/onyx` and `lib/layout`, because Enyo finds `$lib` at
`$enyo/../lib`. So the samples open as they are (checked served from a local web server), and an
app can build from this copy by putting the same three folders in place of its own. Copied that
way, Check Mate's build is byte-identical to its build from the submodules. The copy is whole,
build tools and their `node_modules` included (about 15 MB), except npm's `node_modules/.bin`
links, which the tools don't use and which git on Windows would turn into text files. Enyo's own
`.bat` files stay as upstream committed them, with LF line endings, unlike the SDK's CRLF
launchers.

What the forks add to upstream's `2.5.1-release`, each made once and taken from an app that had
carried it in its own copy:

| Fork commit | Change | From |
|---|---|---|
| enyo2 `65e145db` | Build tools: uglify-js 2.2.5 → 2.8.29 (an older one could minify code into different logic), shelljs 0.2.6 → 0.8.5, grunt and the other test-only devDependencies gone | Check Mate |
| enyo2 `1b200a02` | The minifier's `walker.js` moved out of `node_modules`, where an app ignoring `node_modules/` lost it and its builds failed | FeedSpider 2 |
| enyo2 `d11af0a1` | `enyo.xhr` honours `mozSystem`/`mozAnon` given in `xhrFields`, the only way `enyo.Ajax` can pass them, so cross-origin requests work on Firefox OS | FeedSpider 2 |

Each fork's `master` is upstream's later 2.6/2.7 line, which these apps don't use.
[enyo-webos](https://github.com/webOSArchive/enyo-webos) (enyojs's Enyo 2 library of
webOS-specific kinds and APIs, last changed upstream in 2016) is not included: no app uses it,
and it is kept only as an archive.
