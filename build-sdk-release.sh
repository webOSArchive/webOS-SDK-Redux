#!/bin/bash
#
# Prepares a release of the SDK: everything this machine can do, then a checklist for the rest.
# Runs on macOS and on Debian-based Linux (Debian, Ubuntu).
#
#   ./build-sdk-release.sh [--dry-run] [--version X.Y[.Z]] [--notarize] [--yes]
#                          [--lunacy <path>] [--touchpad <path>] [--enyo2 <path>]
#
# On a branch release-<version>, it:
#   1. renames the SDK folder to the new version, repoints Current, and updates the lines in
#      CLAUDE.md, README.md and SDK-VERSION-DETECTION.md that name the current version;
#   2. rebuilds the frameworks (update-frameworks.sh from Lunacy, update-enyo2.sh from the forks);
#   3. if novacomd's sources changed since windows/novacomd.exe was built, cross-compiles it
#      again (windows/cross-build-novacomd.sh) and updates its table in WINDOWS.md;
#   4. if novacomd or novacom changed since the last release, bumps PKG_VERSION and, on a Mac,
#      builds its driver .pkg and checks what it carries;
# committing each step, and then writes release-out/<version>/CHECKLIST.md: the Macs' .pkgs
# still to build, the Windows wizard, Luna DE, the README's notes, testing on devices, and publishing.
# It never merges, tags, pushes or publishes: those wait for the maintainer.
#
# --dry-run checks and shows the plan without changing anything; --yes answers yes to every
# question. The paths default to ../Lunacy, Lunacy's Workbench/vendor/touchpad, and the enyo2
# forks' clones in .. when they are there (else GitHub). On Linux it needs git, python3,
# binutils and patch, and podman or docker to rebuild the Windows novacomd.
#
set -e
cd "$(dirname "$0")"
REPO=$(pwd)

DRY=0 YES=0 NOTARIZE="" NEW="" LUNACY="" TP="" ENYO2=""
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=1 ;;
        --yes) YES=1 ;;
        --notarize) NOTARIZE=--notarize ;;
        --version) NEW=$2; shift ;;
        --lunacy) LUNACY=$2; shift ;;
        --touchpad) TP=$2; shift ;;
        --enyo2) ENYO2=$2; shift ;;
        -h|--help) sed -n '2,/^set -e/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0 ;;
        *) echo "build-sdk-release: unknown option $1 (see --help)" >&2; exit 1 ;;
    esac
    shift
done

say()  { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
note() { printf '   %s\n' "$*"; }
warn() { printf '\033[1;33m   ! %s\033[0m\n' "$*"; WARNINGS="$WARNINGS
   - $*"; }
die()  { printf '\033[1;31mbuild-sdk-release: %s\033[0m\n' "$*" >&2; exit 1; }
ask()  { # ask "question" default(y|n): true for yes
    [ $YES = 1 ] && return 0
    printf '   %s [%s] ' "$1" "$([ "$2" = y ] && echo Y/n || echo y/N)"
    read -r a || true; a=${a:-$2}; case "$a" in [Yy]*) return 0 ;; *) return 1 ;; esac
}
run()  { if [ $DRY = 1 ]; then note "would run: $*"; else "$@"; fi; }
WARNINGS=""

# ---------------------------------------------------------------- checks
say "Checks"
# A Mac, or Linux (Debian, Ubuntu and kin). Only a Mac builds the macOS driver package; on
# Linux both Macs' packages go to the checklist.
case "$(uname)" in
    Darwin) MAC=1 ;;
    Linux) MAC=0 ;;
    *) die "run this on macOS or Linux" ;;
esac
ARCH=$(uname -m)
for t in git python3 strings patch; do
    command -v $t >/dev/null || die "needs $t$([ $MAC = 0 ] && echo " (sudo apt install git python3 binutils patch)")"
done
# sed -i that GNU and BSD sed both take: -i.bak, then the backup removed.
sedi() { f=$1; shift; sed -i.bak "$@" "$f" && rm -f "$f.bak"; }
OLD=$(basename "$(readlink Current)")
[ -d "$OLD/share/jars" ] || die "Current points at '$OLD', which is not an SDK folder"
[ -z "$(git status --porcelain --untracked-files=no)" ] || die "the working tree has uncommitted changes"
BRANCH=$(git branch --show-current)
git fetch -q origin || warn "couldn't fetch origin: checks against origin/main may be out of date"
[ "$BRANCH" = main ] || warn "on branch $BRANCH, not main; the release branch starts from here"
BEHIND=$(git rev-list --count HEAD..origin/main)
[ "$BEHIND" = 0 ] || warn "origin/main has $BEHIND commit(s) this branch doesn't"
LAST_TAG=$(git describe --tags --abbrev=0 --match '*-Release' 2>/dev/null || true)
note "SDK $OLD, last release ${LAST_TAG:-none}, building on $ARCH"

./patch-webos-tools-version.py --check "$OLD/share/jars/webos-tools.jar" >/dev/null 2>&1 ||
    die "$OLD/share/jars/webos-tools.jar is not patched for webOS CE: run ./patch-webos-tools-version.py"
note "webos-tools.jar: patched for webOS CE"

LUNACY=$(cd "${LUNACY:-../Lunacy}" 2>/dev/null && pwd) || die "no Lunacy checkout (pass --lunacy)"
TP=${TP:-$LUNACY/Workbench/vendor/touchpad}
[ -d "$TP/enyo-0.10" ] || die "no TouchPad frameworks at $TP (pass --touchpad)"
command -v gpatch >/dev/null || patch --version 2>/dev/null | grep -q GNU || die "needs GNU patch: brew install gpatch"
git -C "$LUNACY" fetch -q origin || warn "couldn't fetch Lunacy's origin"
[ -z "$(git -C "$LUNACY" status --porcelain --untracked-files=no)" ] || warn "Lunacy has uncommitted changes; the frameworks would be built from them"
[ "$(git -C "$LUNACY" rev-parse HEAD)" = "$(git -C "$LUNACY" rev-parse origin/main)" ] ||
    warn "Lunacy is at $(git -C "$LUNACY" rev-parse --short HEAD) ($(git -C "$LUNACY" branch --show-current)), not origin/main"
PENDING=$(ls lunacy-pending/*/*.patch 2>/dev/null | sed 's#.*/##' | tr '\n' ' ')
[ -z "$PENDING" ] || warn "lunacy-pending holds $PENDING: Lunacy (and so Luna DE) doesn't have these yet"

if [ -z "$ENYO2" ] && [ -d ../enyo2/.git ] && [ -d ../enyo2-onyx/.git ] && [ -d ../enyo2-layout/.git ]; then ENYO2=..; fi
note "Lunacy $(git -C "$LUNACY" rev-parse --short HEAD); enyo2 from ${ENYO2:-GitHub}"

# Windows novacomd: built from the commit WINDOWS.md's table names; stale if the sources moved on.
WIN_BUILT=$(sed -n 's/^| Built from | commit `\([0-9a-f]*\)`.*/\1/p' WINDOWS.md)
WIN_STALE=0
if [ -z "$WIN_BUILT" ] || ! git cat-file -e "$WIN_BUILT^{commit}" 2>/dev/null; then
    warn "can't read the commit windows/novacomd.exe was built from in WINDOWS.md"; WIN_STALE=1
elif [ -n "$(git log --oneline "$WIN_BUILT"..HEAD -- novacomd/src novacomd/include)" ]; then
    WIN_STALE=1
    note "windows/novacomd.exe was built from $WIN_BUILT; novacomd's sources have $(git rev-list --count "$WIN_BUILT"..HEAD -- novacomd/src novacomd/include) commit(s) since"
else
    note "windows/novacomd.exe is current (built from $WIN_BUILT)"
fi
ENGINE=$(command -v podman || command -v docker || true)

# The macOS packages: due a rebuild (and a PKG_VERSION bump) if the drivers changed since the
# last release.
PKG_OLD=$(sed -n 's/^PKG_VERSION="\(.*\)"/\1/p' build-driver-installer-mac.sh)
DRIVERS_CHANGED=1
[ -n "$LAST_TAG" ] && [ -z "$(git log --oneline "$LAST_TAG"..HEAD -- novacomd/src novacomd/include novacomd/makefile novacom/src novacom/makefile 2>/dev/null)" ] && DRIVERS_CHANGED=0
if [ $DRIVERS_CHANGED = 1 ]; then
    note "novacomd or novacom changed since ${LAST_TAG:-the last release}: the .pkgs need rebuilding (PKG_VERSION is $PKG_OLD)"
else
    note "novacomd and novacom are unchanged since $LAST_TAG: the .pkgs can be re-attached as they are"
fi

# ---------------------------------------------------------------- the version
say "Version"
if [ -z "$NEW" ]; then
    SUGGEST=$(echo "$OLD" | awk -F. '{ if (NF<3) print $0".1"; else { $NF=$NF+1; OFS="."; print $1,$2,$3 } }')
    printf '   New SDK version (now %s) [%s]: ' "$OLD" "$SUGGEST"
    read -r NEW || true; NEW=${NEW:-$SUGGEST}
fi
echo "$NEW" | grep -Eq '^[0-9]+(\.[0-9]+){1,2}$' || die "'$NEW' is not a version like 0.6 or 0.5.3"
[ "$(printf '%s\n%s\n' "$OLD" "$NEW" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$NEW" ] && [ "$NEW" != "$OLD" ] ||
    die "$NEW is not later than $OLD"
[ ! -e "$NEW" ] || die "$NEW already exists in the repository"
git rev-parse -q --verify "refs/tags/$NEW-Release" >/dev/null && die "tag $NEW-Release already exists"
git ls-remote --exit-code --tags origin "$NEW-Release" >/dev/null 2>&1 && die "tag $NEW-Release already exists on GitHub"
REL=release-$NEW
git rev-parse -q --verify "refs/heads/$REL" >/dev/null && die "branch $REL already exists"
OUT="$REPO/release-out/$NEW"

PKG_NEW=$PKG_OLD
BUILD_PKG=0
if [ $DRIVERS_CHANGED = 1 ]; then
    PKG_SUGGEST=$(echo "$PKG_OLD" | awk -F. '{ $NF=$NF+1; OFS="."; print }' OFS=.)
    if [ $YES = 1 ]; then PKG_NEW=$PKG_SUGGEST; else
        printf '   PKG_VERSION for the driver packages (now %s) [%s]: ' "$PKG_OLD" "$PKG_SUGGEST"
        read -r PKG_NEW || true; PKG_NEW=${PKG_NEW:-$PKG_SUGGEST}
    fi
    [ "$PKG_NEW" != "$PKG_OLD" ] || die "the drivers changed, so PKG_VERSION must change too (CLAUDE.md)"
    BUILD_PKG=1
fi
if [ $MAC = 1 ] && [ -z "$NOTARIZE" ] && [ $BUILD_PKG = 1 ] && [ -f set-apple-vars.sh ] && ask "Sign and notarize this Mac's .pkg (set-apple-vars.sh is here)?" y; then
    NOTARIZE=--notarize
fi
[ $MAC = 1 ] && [ $BUILD_PKG = 1 ] && [ -z "$NOTARIZE" ] && warn "this Mac's .pkg will be unsigned: not for release"
[ $MAC = 0 ] && [ -n "$NOTARIZE" ] && die "--notarize needs a Mac"

BUILD_WIN=0
if [ $WIN_STALE = 1 ]; then
    if [ -n "$ENGINE" ]; then BUILD_WIN=1
    else warn "windows/novacomd.exe is stale and there is no podman or docker to rebuild it: the Windows wizard would ship old novacomd"; fi
fi

say "Plan for $NEW"
note "branch $REL from $BRANCH ($(git rev-parse --short HEAD))"
note "1. git mv $OLD $NEW, Current -> ./$NEW, version lines in the docs"
note "2. frameworks: update-frameworks.sh (Lunacy $(git -C "$LUNACY" rev-parse --short HEAD)), update-enyo2.sh (${ENYO2:-GitHub})"
[ $BUILD_WIN = 1 ] && note "3. windows/novacomd.exe cross-compiled with $(basename "$ENGINE"), stamp novacomd-redux-$NEW-<commit>" ||
    note "3. windows/novacomd.exe kept"
if [ $BUILD_PKG = 0 ]; then note "4. no .pkg build (drivers unchanged)"
elif [ $MAC = 1 ]; then note "4. PKG_VERSION $PKG_OLD -> $PKG_NEW; novacom-installer-$ARCH.pkg ${NOTARIZE:-(unsigned)}"
else note "4. PKG_VERSION $PKG_OLD -> $PKG_NEW; both Macs build their .pkg (checklist)"; fi
note "5. checklist in release-out/$NEW/CHECKLIST.md"
[ -n "$WARNINGS" ] && printf '\n   Warnings:%s\n' "$WARNINGS"
if [ $DRY = 1 ]; then say "Dry run: nothing changed"; exit 0; fi
ask "Go ahead?" n || die "stopped; nothing changed"

# ---------------------------------------------------------------- 1. version
say "1. Version folder and docs"
git checkout -q -b "$REL"
mkdir -p "$OUT"
git mv "$OLD" "$NEW"
ln -sfn "./$NEW" Current
git add Current
# Each pattern names the current version on purpose (history elsewhere in the docs keeps
# its numbers); every one must match, or the docs have changed and this list needs updating.
OLD="$OLD" NEW="$NEW" python3 - <<'PY'
import os, re, sys
old, new = os.environ["OLD"], os.environ["NEW"]
o = re.escape(old)
def pad(m):  # keep the comment column in the layout tree
    return m.group(1) + new + "/" + " " * max(1, len(m.group(2)) - (len(new) - len(old)))
edits = {
    "CLAUDE.md": [
        (r"\*\*PalmSDK %s \(Redux\)\*\*" % o, "**PalmSDK %s (Redux)**" % new),
        (r"^()%s/( +)(?=# The SDK itself)" % o, pad),
        (r"Current -> \./%s( *)" % o, lambda m: "Current -> ./%s%s" % (new, " " * max(1, len(m.group(1)) - (len(new) - len(old))))),
        (r"`%s` → …\)" % o, "`%s` → `%s` → …)" % (old, new)),
        (r"\$SDK_INSTALL_DIR/%s`" % o, "$SDK_INSTALL_DIR/%s`" % new),
        (r"^cd %s( +)&&" % o, lambda m: "cd %s%s&&" % (new, " " * max(1, len(m.group(1)) - (len(new) - len(old))))),
        (r"`%s/share/jars/webos-tools\.jar`" % o, "`%s/share/jars/webos-tools.jar`" % new),
        (r"holding `\./%s`" % o, "holding `./%s`" % new),
        (r"`%s-Release`\)\." % o, "`%s-Release`, `%s-Release`)." % (old, new)),
        (r"- PalmSDK Redux: %s$" % o, "- PalmSDK Redux: %s" % new),
    ],
    "README.md": [
        (r"^# PalmSDK %s Overview" % o, "# PalmSDK %s Overview" % new),
        (r"from the `%s` folder" % o, "from the `%s` folder" % new),
        (r"/opt/PalmSDK/%s`" % o, "/opt/PalmSDK/%s`" % new),
    ],
    "SDK-VERSION-DETECTION.md": [
        (r"→ `%s/share/jars/webos-tools\.jar`" % o, "→ `%s/share/jars/webos-tools.jar`" % new),
    ],
}
bad = []
for path, pairs in edits.items():
    s = open(path).read()
    for pat, rep in pairs:
        s, n = re.subn(pat, rep, s, flags=re.M)
        if n == 0: bad.append("%s: %s" % (path, pat))
    open(path, "w").write(s)
if bad:
    sys.exit("version lines not found (update build-sdk-release.sh's list):\n  " + "\n  ".join(bad))
PY
git add CLAUDE.md README.md SDK-VERSION-DETECTION.md
if [ $BUILD_PKG = 1 ]; then
    sedi build-driver-installer-mac.sh "s/^PKG_VERSION=\"$PKG_OLD\"/PKG_VERSION=\"$PKG_NEW\"/"
    sedi build-driver-installer-mac.sh "s/^# $PKG_OLD: /# $PKG_NEW: the $NEW rebuild.\\
# $PKG_OLD: /"
    grep -q "^PKG_VERSION=\"$PKG_NEW\"" build-driver-installer-mac.sh || die "couldn't set PKG_VERSION"
    git add build-driver-installer-mac.sh
fi
git commit -q -m "Release $NEW: version folder, Current and docs" \
    -m "git mv $OLD $NEW, Current -> ./$NEW, and the lines naming the current version.$([ $BUILD_PKG = 1 ] && echo " PKG_VERSION $PKG_OLD -> $PKG_NEW: novacomd or novacom changed since $LAST_TAG.")"
note "committed $(git rev-parse --short HEAD)"
LEFT=$(git grep -n -F "$OLD" -- CLAUDE.md README.md SDK-VERSION-DETECTION.md WINDOWS.md BUILD-DRIVER-INSTALLER-MAC.md | grep -v "What's new in $OLD" || true)
[ -n "$LEFT" ] && { note "lines still naming $OLD (history, most likely; check):"; echo "$LEFT" | sed 's/^/     /'; }

# ---------------------------------------------------------------- 2. frameworks
say "2. Frameworks"
./update-frameworks.sh "$LUNACY" "$TP" | tail -1
if [ -n "$ENYO2" ]; then ./update-enyo2.sh "$ENYO2"; else ./update-enyo2.sh; fi | tail -1
LUNACY_REV=$(sed -n 's/.*at Lunacy \([0-9a-f]*\),.*/\1/p' "$NEW/share/framework/enyo/1.0/NOTICE" | head -1)
git add -A "$NEW/share/framework"
if git diff --cached --quiet; then
    note "no change"
else
    git diff --cached --stat | tail -1 | sed 's/^/   /'
    git commit -q -m "Release $NEW: frameworks from Lunacy $LUNACY_REV and the enyo2 forks" \
        -m "Regenerated by update-frameworks.sh and update-enyo2.sh."
    note "committed $(git rev-parse --short HEAD)"
fi

# ---------------------------------------------------------------- 3. Windows novacomd
say "3. Windows novacomd"
if [ $BUILD_WIN = 1 ]; then
    SRC_REV=$(git rev-parse --short HEAD)
    RESULT=$(windows/cross-build-novacomd.sh windows/novacomd.exe "redux-$NEW-$SRC_REV")
    STAMP=$(echo "$RESULT" | sed -n 1p); SHA=$(echo "$RESULT" | sed -n 2p)
    STAMP="$STAMP" SHA="$SHA" REV="$SRC_REV" NEW="$NEW" python3 - <<'PY'
import os, re, sys
p = "WINDOWS.md"; s = open(p).read()
e = os.environ
for pat, rep in ((r"^\| Version \(`novacomd -V`\) \| `[^`]*` \|", "| Version (`novacomd -V`) | `%s` |" % e["STAMP"]),
                 (r"^\| Built from \| commit `[0-9a-f]*`[^|]*\|", "| Built from | commit `%s` (the %s release build) |" % (e["REV"], e["NEW"])),
                 (r"^\| SHA-256 \| `[0-9a-f]*` \|", "| SHA-256 | `%s` |" % e["SHA"])):
    s, n = re.subn(pat, rep, s, flags=re.M)
    if n != 1: sys.exit("WINDOWS.md: the novacomd table's row %r wasn't found once" % pat)
open(p, "w").write(s)
PY
    git add windows/novacomd.exe WINDOWS.md
    git commit -q -m "Release $NEW: rebuild windows/novacomd.exe ($STAMP)" \
        -m "Cross-compiled by windows/cross-build-novacomd.sh from $SRC_REV. SHA-256 $SHA."
    note "$STAMP, sha256 $SHA; committed $(git rev-parse --short HEAD)"
else
    note "kept"
fi

# ---------------------------------------------------------------- 4. macOS driver package
say "4. macOS driver package"
PKG_FILE=""
if [ $BUILD_PKG = 1 ] && [ $MAC = 0 ]; then
    note "not on a Mac: both Macs build their .pkg (checklist)"
elif [ $BUILD_PKG = 1 ]; then
    ./build-driver-installer-mac.sh $NOTARIZE
    PKG_FILE="$OUT/novacom-installer-$ARCH.pkg"
    mv "novacom-installer-$ARCH.pkg" "$PKG_FILE"
    X=$(mktemp -d); pkgutil --expand-full "$PKG_FILE" "$X/p" >/dev/null
    D=$(find "$X/p" -type f -name novacomd -perm -u+x | head -1)
    strings "$D" | grep -q "novacomd-$PKG_NEW" || die "the .pkg's novacomd isn't stamped novacomd-$PKG_NEW"
    for f in lunacy luneos; do strings "$D" | grep -qi "$f" || die "the .pkg's novacomd has no $f support"; done
    rm -rf "$X"
    note "$PKG_FILE: novacomd-$PKG_NEW, with Lunacy and LuneOS"
else
    note "skipped: re-attach ${LAST_TAG}'s packages"
fi

# ---------------------------------------------------------------- 5. checklist
say "5. Checklist"
if [ $MAC = 0 ]; then MACS="arm64 x86_64"
elif [ "$ARCH" = arm64 ]; then MACS=x86_64
else MACS=arm64; fi
NOTES_FROM=${LAST_TAG:-$(git rev-list --max-parents=0 HEAD | tail -1)}
git log --no-merges --format='- %s' "$NOTES_FROM"..HEAD -- . ':!release-out' > "$OUT/commits-since-$NOTES_FROM.txt"
DE_OK="no"
[ -n "$LUNACY_REV" ] && git -C "$LUNACY" merge-base --is-ancestor "$LUNACY_REV" origin/luna-de 2>/dev/null && DE_OK=yes
DE_VER=$(git -C "$LUNACY" show origin/luna-de:DesktopLuna/package.json 2>/dev/null | sed -n 's/.*"version": *"\(.*\)".*/\1/p')

# The drivers, in one line at the top: whether they need building, and which builds that means.
DRIVER_COMMITS=$(git rev-list --count "${LAST_TAG:-HEAD}"..HEAD -- novacomd/src novacomd/include novacomd/makefile novacom/src novacom/makefile 2>/dev/null || echo 0)
if [ $DRIVERS_CHANGED = 1 ]; then
    DRIVER_LINE="- [ ] **Build the drivers**: novacomd or novacom changed since ${LAST_TAG:-the last release} ($DRIVER_COMMITS commit(s)). Both Macs' \`.pkg\` (PKG_VERSION $PKG_NEW) and \`windows/novacomd.exe\`, then the Windows wizard that carries it (sections below)"
elif [ $WIN_STALE = 1 ]; then
    DRIVER_LINE="- [ ] **Build the Windows driver**: \`windows/novacomd.exe\` is older than novacomd's sources (below); the macOS \`.pkg\`s are current"
else
    DRIVER_LINE="- [x] Drivers: novacomd and novacom unchanged since $LAST_TAG; no driver build needed (re-attach its \`.pkg\`s)"
fi
WIN_STAMP=$(sed -n 's/^| Version (`novacomd -V`) | `\([^`]*\)`.*/\1/p' WINDOWS.md)
if [ $BUILD_PKG = 1 ]; then
    OTHER_PKG=""
    for a in $MACS; do
        who=$([ $a = arm64 ] && echo "an Apple Silicon Mac" || echo "an Intel Mac")
        OTHER_PKG="$OTHER_PKG
On $who:

    git fetch && git checkout $REL
    ./build-driver-installer-mac.sh --notarize
    pkgutil --expand-full novacom-installer-$a.pkg /tmp/p
    strings \$(find /tmp/p -name novacomd -type f) | grep -e novacomd-$PKG_NEW -e lunacy -e luneos

- [ ] \`novacom-installer-$a.pkg\` built, notarized and checked
"
    done
    if [ $MAC = 1 ]; then PKG_DONE="\`novacom-installer-$ARCH.pkg\` (PKG_VERSION $PKG_NEW${NOTARIZE:+, notarized}), in this folder"
    else PKG_DONE="PKG_VERSION $PKG_OLD -> $PKG_NEW (the .pkgs are built on the Macs, below)"; fi
else
    OTHER_PKG="- [ ] Nothing to build: re-attach $LAST_TAG's \`.pkg\`s"
    PKG_DONE="macOS .pkgs: drivers unchanged since $LAST_TAG; re-attach its packages"
fi
if [ $BUILD_WIN = 1 ]; then WIN_DONE="[x] \`windows/novacomd.exe\` rebuilt (\`$WIN_STAMP\`)"
elif [ $WIN_STALE = 1 ]; then WIN_DONE="[ ] **\`windows/novacomd.exe\` is stale** (\`$WIN_STAMP\`): rebuild it with \`windows/cross-build-novacomd.sh\` (podman or docker), update its table in WINDOWS.md and commit, before building the Windows wizard"
else WIN_DONE="[x] \`windows/novacomd.exe\` current (\`$WIN_STAMP\`)"; fi
DE_STATE=$([ "$DE_OK" = yes ] && echo "already contains it" || echo "**does not contain it yet**")
DE_PENDING=""; [ -z "$PENDING" ] || DE_PENDING=", and Lunacy has taken lunacy-pending's $PENDING"
WARN_BLOCK=""; [ -z "$WARNINGS" ] || WARN_BLOCK=$(printf '\n**Warnings from the build:**%s\n' "$WARNINGS")

cat > "$OUT/CHECKLIST.md" <<EOF
# Releasing $NEW

Prepared $(date +%Y-%m-%d) on $(hostname -s 2>/dev/null || hostname) ($(uname) $ARCH), branch \`$REL\` at \`$(git rev-parse --short HEAD)\`.
Nothing is merged, tagged, pushed or published yet.
$WARN_BLOCK

## Done on this machine

- [x] \`$OLD\` → \`$NEW\`, \`Current\`, version lines in the docs
- [x] Frameworks: Enyo 1.0 and Mojo from Lunacy \`$LUNACY_REV\`; Enyo 2.5 from the enyo2 forks
- $WIN_DONE
- [x] $PKG_DONE

## Drivers

$DRIVER_LINE

## Push the branch

    git push -u origin $REL

## The macOS driver packages

$OTHER_PKG

## The Windows setup wizard

On the Windows machine (git stays on the Mac when the VM shares its tree):

    powershell -ExecutionPolicy Bypass -File installer-windows\\build.ps1

- [ ] \`installer-windows\\Output\\webOS-SDK-Redux-$NEW-Setup.exe\` built; SHA-256 recorded for the notes
- [ ] Installed: \`sc qc NovacomD\` points at \`...\\PalmSDK\\novacomd\\novacomd.exe\`; \`netstat -ano | findstr 6968\` shows a listener; \`novacomd -V\` says \`$WIN_STAMP\`
- [ ] \`novacom -l\` and \`palm-install --device-list\` list the device (or an empty list, not an error)
- [ ] Uninstalled: \`sc qc NovacomD\` shows HP's path, **in quotes**

## Luna DE

Luna DE ships with the SDK and must carry the same frameworks. The SDK's Enyo and Mojo came from
Lunacy \`$LUNACY_REV\`; Lunacy's \`luna-de\` branch $DE_STATE (Luna DE is at $DE_VER there).

In Lunacy:

    git checkout luna-de && git merge main          # take Lunacy $LUNACY_REV and later
    # bump "version" in DesktopLuna/package.json (now $DE_VER)
    AndroidLuna/fetch-assets.sh --desktop            # refresh local-assets from the patches
    cd DesktopLuna && npm install
    npm run dist -- --release                        # on a Mac: mac arm64 and x64 dmg + zip
    npm run dist -- --win --release                  # Windows: installer, portable exe, zip
    # on Linux (x86_64, and an arm64 machine if wanted):
    npm run dist -- --release                        # AppImage + tar.gz

- [ ] \`luna-de\` contains Lunacy \`$LUNACY_REV\`$DE_PENDING
- [ ] Version bumped and tagged in Lunacy (\`luna-de-<version>\`)
- [ ] Packages built for every target: mac arm64, mac x64, Windows x64, Linux x86_64
- [ ] Lunacy's GPL sources tarball (\`AndroidLuna/tools/gather-gpl-sources.py\`)
- [ ] Each package opens: launcher, a card, Just Type; \`novacom -l\` lists it as \`local luna-de\`

## Release notes

- [ ] Write "What's new in $NEW" at the top of README.md (commits since $NOTES_FROM: \`commits-since-$NOTES_FROM.txt\` here), and commit it on \`$REL\`
- [ ] The notes give each asset's SHA-256

## Test on devices

- [ ] $( [ $DRIVERS_CHANGED = 1 ] && echo "novacomd changed: rebuild and install it here first (\`cd novacomd && ./build.sh\`, or this Mac's new \`.pkg\`), so the tests run the release's daemon" || echo "novacomd unchanged: the installed one is the release's")
- [ ] HP webOS 3.0.5 and webOS CE 3.1.0: \`novacom -l\`, \`palm-install\`, \`palm-launch\`, \`palm-log -f\`
- [ ] LuneOS (adb) and Lunacy on Android (adb), if at hand
- [ ] Luna DE on this machine: \`palm-install -d luna-de\`

## Publish (with the maintainer's go-ahead)

    git checkout main && git merge --ff-only $REL && git push origin main
    git tag $NEW-Release && git push origin $NEW-Release
    gh release create $NEW-Release --draft --title "PalmSDK $NEW" --notes-file <notes>
    gh release upload $NEW-Release novacom-installer-arm64.pkg novacom-installer-x86_64.pkg \\
        webOS-SDK-Redux-$NEW-Setup.exe luna-de-<version>-* Lunacy-<version>-gpl-sources.tar

- [ ] Draft checked, then published
EOF
note "$OUT/CHECKLIST.md"
[ -n "$WARNINGS" ] && printf '\n   Warnings:%s\n' "$WARNINGS"
say "Done: branch $REL is ready for the checklist"
