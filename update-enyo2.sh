#!/bin/sh
#
# Copies Enyo 2 into the SDK, at share/framework/enyo/2.5, from webOSArchive's maintained forks:
# enyo2, enyo2-onyx and enyo2-layout, branch 2.5-webosarchive. See FRAMEWORKS.md.
#
#   ./update-enyo2.sh [path/to/folder-with-clones] [ref]
#
# Unlike Enyo 1 and Mojo, nothing is patched here: the forks are where Enyo 2 is maintained,
# and the apps that use it take them as git submodules. This is a copy of the three trees as
# they are at one commit, laid out as an app lays them out (enyo/ beside lib/onyx and
# lib/layout, since Enyo finds $lib at $enyo/../lib), with each commit recorded in NOTICE.
#
# With a folder, the clones are read from <folder>/enyo2, <folder>/enyo2-onyx and
# <folder>/enyo2-layout (for example ..), and must have the ref (default 2.5-webosarchive)
# committed and pushed: the SDK records only commits anyone can fetch. Without one, the
# branch is cloned from GitHub into a temporary folder.
#
# Symlinks are left out: the trees' only ones are npm's node_modules/.bin shims, which Enyo's
# tools don't use, and a link in git is a text file on Windows, where the SDK is installed too.
#
set -e
cd "$(dirname "$0")"
HERE=$(pwd)
SRC="$1"
REF="${2:-2.5-webosarchive}"
F="$HERE/$(readlink Current || echo Current)/share/framework"
F=$(cd "$F" && pwd)
OUT="$F/enyo/2.5"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# repo dest: export repo's tree at $REF into $OUT/dest, and print its commit
export_tree() {
    repo=$1 dest=$2
    if [ -n "$SRC" ]; then
        g="$SRC/$repo"
        [ -d "$g/.git" ] || { echo "update-enyo2: $g is not a clone of $repo" >&2; exit 1; }
        git -C "$g" fetch -q origin
        rev=$(git -C "$g" rev-parse --verify -q "$REF^{commit}") ||
            { echo "update-enyo2: $repo has no $REF" >&2; exit 1; }
        [ -n "$(git -C "$g" branch -r --contains "$rev" 2>/dev/null)" ] ||
            { echo "update-enyo2: $repo's $REF ($rev) is not pushed; push it first" >&2; exit 1; }
    else
        g="$TMP/$repo"
        git clone -q --depth 1 -b "$REF" "https://github.com/webOSArchive/$repo.git" "$g"
        rev=$(git -C "$g" rev-parse HEAD)
    fi
    mkdir -p "$OUT/$dest"
    git -C "$g" archive "$rev" | tar -x -C "$OUT/$dest"
    find "$OUT/$dest" -type l -exec rm -f {} +
    echo "$repo at $(git -C "$g" rev-parse --short=8 "$rev")"
}

rm -rf "$OUT"
ENYO=$(export_tree enyo2 enyo)
ONYX=$(export_tree enyo2-onyx lib/onyx)
LAYOUT=$(export_tree enyo2-layout lib/layout)

cat > "$OUT/NOTICE" <<NOTICE
Enyo 2.5.1.1 with Onyx and Layout, from webOSArchive's maintained forks, branch $REF:

  enyo/        github.com/webOSArchive/${ENYO}
  lib/onyx/    github.com/webOSArchive/${ONYX}
  lib/layout/  github.com/webOSArchive/${LAYOUT}

Copied by update-enyo2.sh, without the node_modules/.bin links. This is a copy for reference
and for apps that build from the SDK: fix Enyo 2 in the forks, which the Enyo 2 apps take as
git submodules, then re-run the script. Enyo, Onyx and Layout are Apache 2.0, copyright LG
Electronics (github.com/enyojs).
NOTICE

echo "enyo 2.5 updated: $ENYO, $ONYX, $LAYOUT"
