#!/usr/bin/env bash
#
# Stages an allowlisted copy of the given top-level folders as a Vercel Build Output API v3
# directory, for deploy-static.yml. `vercel deploy --prebuilt` uploads only that directory, so a
# file outside the listed folders can never be published, whatever else the repository holds.
#
# Usage:
#   stage-static-output.sh [--keep-readmes] [--allow-empty] <repo-root> <out-dir> <folder>...
#
# <out-dir> must resolve to a directory inside <repo-root> (not the root itself, an ancestor of
# it or anywhere outside it), because it is replaced. Writes config.json ({"version":3}) and
# static/<path relative to repo-root> for every file it publishes into a temporary directory next
# to <out-dir>, then swaps it in for <out-dir>.
#
# The rules, in the order they apply:
#   1. Each <folder> is a plain top-level folder name: letters, digits, `.`, `_` and `-`, not
#      starting with `.` or `-`. No `/`, so no `..`, no absolute path and no nested path. A listed name
#      that is not a real directory (missing, a file or a symlink) is an error, so a renamed or
#      mistyped folder fails the deploy instead of publishing a site without it.
#   2. Only regular files under those folders are published, at any depth. Anything else that is
#      not a folder (a FIFO, a socket, a device) is left out and listed as `special`.
#   3. A file or folder whose name starts with `.` is left out, at any depth, and a dot-folder is
#      not descended into (.DS_Store, .gitkeep, .drafts/).
#   4. Symlinks are left out and never followed: they are the one way an allowlist can still
#      reach files outside it.
#   5. Unless --keep-readmes, each folder's own README.md (directly inside it, any case) is left
#      out: it documents the repository for the team and is not published content. A README.md
#      deeper down belongs to the content next to it and is published.
#   6. At least one file must be published. An empty output would replace the live site with
#      nothing on a production deploy, so zero files is an error, not an empty deploy. With
#      --allow-empty, zero files instead stages a valid but empty output (config.json and an
#      empty static/) and exits 0, and the caller decides what to do with it: deploy-static.yml
#      uses it to skip a project that has never been deployed, and never uploads it.
#   7. No path, published or excluded, may contain a control character (a byte 0x01-0x1f or
#      0x7f: a newline, a tab, an escape...). Such a name would break the one-path-per-line
#      listing below and could forge lines in the log, so it fails the run before any path is
#      printed. Other names, accented or any other non-ASCII ones included, are published; every
#      path that is not plain printable ASCII is printed quoted with printf %q, never raw.
#
# Prints each published path on stdout, then each excluded path with its reason, then a count.
# Exit codes: 0 staged at least one file (or, with --allow-empty, zero files); 1 a listed folder is not a real directory, a folder
# could not be read in full, a path has a control character, nothing to publish, or staging failed (a mkdir or cp error); 2 usage
# error, an invalid folder name or an <out-dir> outside the repository. <out-dir> is left
# untouched on every non-zero exit.

set -euo pipefail

usage() {
  echo "usage: $0 [--keep-readmes] [--allow-empty] <repo-root> <out-dir> <folder>..." >&2
  exit 2
}

KEEP_READMES=0
ALLOW_EMPTY=0
while :; do
  case "${1:-}" in
    --keep-readmes) KEEP_READMES=1 ;;
    --allow-empty) ALLOW_EMPTY=1 ;;
    *) break ;;
  esac
  shift
done
[ $# -ge 2 ] || usage
REPO_ROOT=$1
OUT_DIR=$2
shift 2

if [ $# -eq 0 ]; then
  echo "error: no folders to publish. List at least one top-level folder, e.g. 'wireframes artifacts'." >&2
  exit 2
fi
if [ -z "$OUT_DIR" ]; then
  echo "error: <out-dir> is empty." >&2
  exit 2
fi
if [ ! -d "$REPO_ROOT" ]; then
  echo "error: $REPO_ROOT: no such directory." >&2
  exit 2
fi

# Rule 1. Validated before anything is replaced or written.
FOLDERS=()
for folder in "$@"; do
  if ! [[ "$folder" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]]; then
    echo "error: '$folder' is not a plain top-level folder name. Use names like 'wireframes': letters, digits, '.', '_' and '-', not starting with '.' or '-', no '/'." >&2
    exit 2
  fi
  # A folder listed twice is published once.
  seen=0
  for f in ${FOLDERS[@]+"${FOLDERS[@]}"}; do [ "$f" = "$folder" ] && seen=1; done
  [ "$seen" -eq 1 ] || FOLDERS+=("$folder")
done

# Resolved before the cd below, so a relative <out-dir> means what the caller meant.
case "$OUT_DIR" in
  /*) ;;
  *) OUT_DIR="$PWD/$OUT_DIR" ;;
esac
cd "$REPO_ROOT"

# <out-dir> is replaced below, so it must resolve to a directory strictly inside the repository:
# never the root, an ancestor of it, or anything outside it. `..` is refused outright. The
# deepest part that exists is resolved with `pwd -P` (symlinks included), and the parts that
# do not exist yet are appended as they are.
resolve_out_dir() {
  local path=$1 rest="" base
  case "/$path/" in */../*) return 1 ;; esac
  while [ ! -d "$path" ]; do
    base=$(basename "$path")
    [ "$base" = "." ] || rest="/$base$rest"
    path=$(dirname "$path")
  done
  printf '%s%s\n' "$(cd "$path" && pwd -P)" "$rest"
}
REPO_REAL=$(pwd -P)
OUT_REAL=$(resolve_out_dir "$OUT_DIR") || OUT_REAL=""
case "$OUT_REAL" in
  "$REPO_REAL"/?*) ;;
  *)
    echo "error: <out-dir> must be a directory inside the repository, not its root, an ancestor of it or outside it (got: $OUT_DIR)." >&2
    exit 2
    ;;
esac

# Scratch space for the walks, and the staging directory once it exists. Both are removed on
# every exit, so a failed run leaves nothing behind in the repository.
WORK=$(mktemp -d)
STAGE=""
OLD=""
cleanup() {
  rm -rf "$WORK"
  [ -z "$STAGE" ] || rm -rf "$STAGE"
  # Empty unless a failed swap could not put the previous output back: then it is kept.
  [ -z "$OLD" ] || rmdir "$OLD" 2>/dev/null || true
}
trap cleanup EXIT

# Runs find with the given arguments into <out-file>, sorted. Not a `< <(find ...)` process
# substitution: its exit status is never checked, so an unreadable subfolder would just shorten
# the list and publish an incomplete site. A find that fails here fails the run before anything
# is staged.
walk() { # <out-file> <find args>...
  local out=$1
  shift
  if ! find "$@" >"$out"; then
    echo "::error::Could not read everything under '$folder' (see the find error above). Publishing what was readable would deploy an incomplete site, so nothing was staged." >&2
    exit 1
  fi
  sort -z "$out" -o "$out"
}

INCLUDED=()
EXCLUDED=()  # "<reason> <path>"
n_dotfile=0 n_symlink=0 n_readme=0 n_special=0
NOT_FOLDERS=0
BAD_NAMES=0

# Rule 7. Both functions compare bytes in the C locale, whatever the runner's locale is: there
# [[:cntrl:]] is exactly 0x01-0x1f and 0x7f, and every byte of a UTF-8 letter (accents
# included) is outside it.
# Called on every path the walks return, before anything prints one.
check_name() { # <path>
  local LC_ALL=C
  if [[ "$1" == *[[:cntrl:]]* ]]; then
    echo "::error::A path contains a control character (newline, tab...): $(show "$1"). Rename it: such names cannot be listed or published safely." >&2
    BAD_NAMES=$((BAD_NAMES + 1))
  fi
}
# A path as it is printed: raw when it is plain printable ASCII, else quoted with printf %q
# ($'caf\303\251.html'), so no byte of a name reaches the log uninterpreted.
show() { # <path>
  local LC_ALL=C
  if [[ "$1" == *[!\ -~]* ]]; then printf '%q' "$1"; else printf '%s' "$1"; fi
}

# Case-insensitive match for rule 5: the Linux runner treats README.md and readme.md as two files.
shopt -s nocasematch

for folder in "${FOLDERS[@]}"; do
  # Rule 1: every listed name must be a real folder. All of them are reported before failing.
  if [ -L "$folder" ]; then
    echo "::error::'$folder' is a symlink, not a folder. Symlinks are never followed: list a real top-level folder." >&2
    NOT_FOLDERS=$((NOT_FOLDERS + 1))
    continue
  fi
  if [ ! -d "$folder" ]; then
    echo "::error::'$folder' is not a folder in this repository. Was it renamed or mistyped? Fix 'folders' in the caller workflow." >&2
    NOT_FOLDERS=$((NOT_FOLDERS + 1))
    continue
  fi

  # find -P (the default) never follows a symlink. Each walk prunes dot-entries first, so
  # nothing inside a dot-folder is seen at all.
  walk "$WORK/dotfiles" "$folder" -mindepth 1 -name '.*' -prune -print0  # rule 3
  while IFS= read -r -d '' path; do
    check_name "$path"
    EXCLUDED+=("dotfile $path")
    n_dotfile=$((n_dotfile + 1))
  done <"$WORK/dotfiles"

  walk "$WORK/symlinks" "$folder" -mindepth 1 -name '.*' -prune -o -type l -print0  # rule 4
  while IFS= read -r -d '' path; do
    check_name "$path"
    EXCLUDED+=("symlink $path")
    n_symlink=$((n_symlink + 1))
  done <"$WORK/symlinks"

  # Rule 2: anything that is not a file, a folder or a symlink (FIFO, socket, device).
  walk "$WORK/special" "$folder" -mindepth 1 -name '.*' -prune -o ! -type f ! -type d ! -type l -print0
  while IFS= read -r -d '' path; do
    check_name "$path"
    EXCLUDED+=("special $path")
    n_special=$((n_special + 1))
  done <"$WORK/special"

  walk "$WORK/files" "$folder" -mindepth 1 -name '.*' -prune -o -type f -print0  # rules 2 and 5
  while IFS= read -r -d '' path; do
    check_name "$path"
    if [ "$KEEP_READMES" -eq 0 ] && [[ "$path" == "$folder/readme.md" ]]; then
      EXCLUDED+=("readme $path")
      n_readme=$((n_readme + 1))
    else
      INCLUDED+=("$path")
    fi
  done <"$WORK/files"
done

shopt -u nocasematch

if [ "$BAD_NAMES" -gt 0 ]; then
  echo "error: $BAD_NAMES path(s) contain a control character. Nothing was staged." >&2
  exit 1
fi

# Rules 1 and 6, checked before anything is staged. `vercel deploy --prebuilt --prod` with an
# empty output would take the live site down, so neither case may reach the deploy.
if [ "$NOT_FOLDERS" -gt 0 ]; then
  echo "error: $NOT_FOLDERS listed folder(s) are not folders in this repository. Nothing was staged." >&2
  exit 1
fi
if [ "${#INCLUDED[@]}" -eq 0 ] && [ "$ALLOW_EMPTY" -eq 0 ]; then
  for entry in ${EXCLUDED[@]+"${EXCLUDED[@]}"}; do
    echo "excluded (${entry%% *}): $(show "${entry#* }")"
  done
  echo "::error::No files to publish in: ${FOLDERS[*]}. Every file there is excluded (dotfiles, symlinks, folder READMEs, special files) or the folders are empty. Deploying an empty output would replace the site with nothing, so nothing was staged." >&2
  exit 1
fi

# With --allow-empty and zero files, the same steps stage config.json and an empty static/.
# Staged into a fresh directory next to <out-dir> (same filesystem, so the moves below are
# renames), then swapped in. A failed mkdir or cp leaves <out-dir> as it was. The resolved path
# is used from here on, so every write lands inside the repository. <out-dir> is replaced, not
# merged into: a file deleted or renamed in the repository must disappear on the next deploy.
PARENT=$(dirname "$OUT_REAL")
mkdir -p "$PARENT"
STAGE=$(mktemp -d "$PARENT/.stage-static-output.XXXXXX")
mkdir "$STAGE/static"
printf '{"version":3}\n' >"$STAGE/config.json"

for path in ${INCLUDED[@]+"${INCLUDED[@]}"}; do
  mkdir -p "$STAGE/static/$(dirname "$path")"
  cp "$path" "$STAGE/static/$path"
done

if [ -e "$OUT_REAL" ] || [ -L "$OUT_REAL" ]; then
  OLD=$(mktemp -d "$PARENT/.stage-static-output.old.XXXXXX")
  mv "$OUT_REAL" "$OLD/out"
fi
if ! mv "$STAGE" "$OUT_REAL"; then
  [ -z "$OLD" ] || mv "$OLD/out" "$OUT_REAL"
  echo "::error::Could not move the staged output into $OUT_DIR. It was left as it was." >&2
  exit 1
fi
STAGE=""
[ -z "$OLD" ] || rm -rf "$OLD"
OLD=""

for path in ${INCLUDED[@]+"${INCLUDED[@]}"}; do
  echo "published: $(show "$path")"
done
for entry in ${EXCLUDED[@]+"${EXCLUDED[@]}"}; do
  echo "excluded (${entry%% *}): $(show "${entry#* }")"
done

echo "Staged ${#INCLUDED[@]} file(s) from: ${FOLDERS[*]}. Excluded $((n_dotfile + n_symlink + n_readme + n_special)): $n_dotfile dotfile(s), $n_symlink symlink(s), $n_readme folder README(s), $n_special special file(s)."
