#!/usr/bin/env bash
#
# Tests for deploy-static.yml: stage-static-output.sh, which decides what gets published, and the
# workflow steps that run around it. Steps are extracted with yq and run the way the runner does,
# with stubs standing in for the Vercel CLI, npm and the Vercel API (curl). Nothing here talks to
# the network.
#
# Usage:
#   ./.github/scripts/test-stage-static-output.sh                    # every case
#   ./.github/scripts/test-stage-static-output.sh symlinks dotfiles  # just these
#
# Needs bash, jq and yq (preinstalled on ubuntu-latest). Exit 0 all passed, 1 otherwise.

# The case_* functions are called by name from the runner at the bottom.
# shellcheck disable=SC2329
# Literal ${{ }} and $(...) in single quotes are what these cases look for, not shell to expand.
# shellcheck disable=SC2016

set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 2
ROOT=$(pwd)
SCRIPT="$ROOT/.github/scripts/stage-static-output.sh"
WF="$ROOT/.github/workflows/deploy-static.yml"

command -v yq >/dev/null 2>&1 || { echo "error: yq is not installed." >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "error: jq is not installed." >&2; exit 2; }

TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

# --- harness ---------------------------------------------------------------------------------

setup() {
  T=$(mktemp -d "$TMP_ROOT/case.XXXXXX")
  REPO="$T/repo"
  OUT="$REPO/.vercel/output"
  mkdir -p "$REPO"
  # Confidential content every case starts with: none of it may ever be staged.
  put "docs/adr/0001-use-webflow-cms.md" decision
  put "brand-strategy/positioning.md" strategy
  put "call-summaries/kickoff.md" call
  put "README.md" readme
  put "DESIGN.md" design
}
put() { mkdir -p "$(dirname "$REPO/$1")"; printf '%s' "$2" >"$REPO/$1"; }

# Runs the staging script. RC: exit code, ERR: stdout and stderr together.
stage() {
  (cd "$REPO" && bash "$SCRIPT" "$@") >"$T/err" 2>&1
  RC=$?
  ERR=$(cat "$T/err")
}

# Every file under $OUT/static, as sorted relative paths, one per line.
staged() { (cd "$OUT/static" 2>/dev/null && find . -type f -o -type l | sed 's|^\./||' | LC_ALL=C sort); }

check() { # description, status (0 = pass)
  if [ "$2" -ne 0 ]; then
    echo "    FAIL: $1"
    CASE_FAIL=1
  fi
}
expect_rc() { [ "$RC" -eq "$1" ]; check "exit $1 (rc=$RC, output: $ERR)" $?; }
says() { printf '%s' "$ERR" | grep -qF -- "$1"; check "output contains: $1 (got: $ERR)" $?; }
never_says() { ! printf '%s' "$ERR" | grep -qF -- "$1"; check "output does not contain: $1 (got: $ERR)" $?; }
expect_staged() { # expected files, one per argument
  local want got rc
  want=$(printf '%s\n' "$@" | sed '/^$/d' | LC_ALL=C sort)
  got=$(staged)
  [ "$want" = "$got" ]
  # Saved first: the command substitutions in check's message would reset $? before it is read.
  rc=$?
  check "staged exactly [$(echo "$want" | tr '\n' ' ')] (got: [$(echo "$got" | tr '\n' ' ')])" "$rc"
}
expect_valid_output() {
  [ "$(cat "$OUT/config.json" 2>/dev/null)" = '{"version":3}' ]
  check "config.json is {\"version\":3}" $?
  [ -d "$OUT/static" ]; check "static/ exists" $?
}
expect_untouched_output() { # a usage error must not wipe or write anything
  [ "$(cat "$OUT/sentinel" 2>/dev/null)" = keep ]; check "out dir left untouched" $?
}

# Extracts a step's `run:` from the workflow into $T/step.sh.
step_script() {
  yq ".jobs.deploy.steps[] | select(.name == \"$1\") | .run" "$WF" >"$T/step.sh"
  [ -s "$T/step.sh" ]; check "step '$1' has a run script" $?
}
# Runs $T/step.sh in $REPO the way the runner does. RC, ERR as above; OUTPUTS: $GITHUB_OUTPUT.
run_step() {
  export GITHUB_OUTPUT="$T/gh_out" GITHUB_STEP_SUMMARY="$T/summary"
  : >"$GITHUB_OUTPUT"
  (cd "$REPO" && PATH="$T/bin:$PATH" bash --noprofile --norc -eo pipefail "$T/step.sh") >"$T/err" 2>&1
  RC=$?
  ERR=$(cat "$T/err")
  OUTPUTS=$(cat "$GITHUB_OUTPUT")
}
# A stub Vercel CLI at $VERCEL_BIN, where the install step puts the real one: logs its arguments
# and prints $VERCEL_STDOUT, as `vercel deploy` prints the URL.
stub_vercel() {
  mkdir -p "$T/cli"
  cat >"$T/cli/vercel" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$VERCEL_LOG"
printf '%s\n' "$PWD" >>"$VERCEL_CWD_LOG"
echo "Vercel CLI progress goes to stderr" >&2
printf '%s\n' "$VERCEL_STDOUT"
EOF
  chmod +x "$T/cli/vercel"
  export VERCEL_BIN="$T/cli/vercel" VERCEL_LOG="$T/vercel.log" VERCEL_CWD_LOG="$T/vercel.cwd" VERCEL_STDOUT="$1"
  : >"$VERCEL_LOG"
  : >"$VERCEL_CWD_LOG"
}

# A stub `curl` for the Vercel API. Logs each URL to $CURL_LOG and the header it was given to
# $CURL_HEADERS, refuses a token on the command line, and answers by endpoint:
#   /v9/projects/     -> $PROJECT_CODE / $PROJECT_BODY (the project check)
#   /v7/deployments   -> $LIST_CODE    / $LIST_BODY    (the production pre-check, previews)
#   /v13/deployments/ -> $GET_CODE     / $GET_BODY     (the target read-back)
#   https://*.vercel.app/ -> $PROBE_CODE, redirect to $PROBE_LOCATION (the unauthenticated probe).
#                         PROBE_CODE may list one code per try ("503 503 401"); the last repeats.
# A code of `fail` makes curl itself fail, as on a network error. A request without -H is also
# logged to $CURL_NOAUTH_LOG, and -L (following redirects) to $CURL_HEADERS as `followed`.
stub_curl() {
  mkdir -p "$T/bin"
  cat >"$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
out='' fmt='' url='' auth=0
for a in "$@"; do [ "$a" = -H ] && auth=1; done
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift ;;
    -w) fmt=$2; shift ;;
    -H) case "$2" in @*) cat "${2#@}" >>"$CURL_HEADERS" ;; *) echo "header on argv: $2" >>"$CURL_HEADERS" ;; esac; shift ;;
    --retry|--max-time) shift ;;
    -L|--location) echo "followed redirects" >>"$CURL_HEADERS" ;;
    -*) ;;
    *) url=$1 ;;
  esac
  shift
done
printf '%s\n' "$url" >>"$CURL_LOG"
[ "$auth" -eq 1 ] || printf '%s\n' "$url" >>"$CURL_NOAUTH_LOG"
loc=''
case "$url" in
  https://*.vercel.app/)
    read -r -a codes <<<"$PROBE_CODE"
    n=$(grep -c '\.vercel\.app/$' "$CURL_LOG")
    [ "$n" -le "${#codes[@]}" ] || n=${#codes[@]}
    code=${codes[$((n - 1))]} body='' loc=$PROBE_LOCATION ;;
  */v9/projects/*) code=$PROJECT_CODE body=$PROJECT_BODY ;;
  */v7/deployments\?*) code=$LIST_CODE body=$LIST_BODY ;;
  */v13/deployments/*) code=$GET_CODE body=$GET_BODY ;;
  *) code=404 body='{}' ;;
esac
[ "$code" = fail ] && { echo "curl: (6) Could not resolve host" >&2; exit 6; }
printf '%s' "$body" >"$out"
case "$fmt" in
  '%{http_code}') printf '%s' "$code" ;;
  '%{http_code} %{redirect_url}') printf '%s %s' "$code" "$loc" ;;
esac
exit 0
EOF
  chmod +x "$T/bin/curl"
  # The probe sleeps between tries: record it instead of waiting.
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"$SLEEP_LOG"\n' >"$T/bin/sleep"
  chmod +x "$T/bin/sleep"
  export SLEEP_LOG="$T/sleep.log"
  : >"$SLEEP_LOG"
  export CURL_LOG="$T/curl.log" CURL_HEADERS="$T/curl.headers" CURL_NOAUTH_LOG="$T/curl.noauth"
  # A project this workflow may deploy to: Vercel Authentication on all deployments, no Git link.
  export PROJECT_CODE=200 PROJECT_BODY='{"id":"prj_123","name":"brand-brain","ssoProtection":{"deploymentType":"all"},"link":null}'
  export LIST_CODE=200 LIST_BODY='{"deployments":[{"uid":"dpl_1","target":"production"}]}'
  export GET_CODE=200 GET_BODY='{"uid":"dpl_2","target":null}'
  # What Vercel Authentication answers a visitor without a login (seen in the first live test).
  export PROBE_CODE=302 PROBE_LOCATION='https://vercel.com/sso-api?url=https%3A%2F%2Fbrand-brain-abc123.vercel.app%2F&nonce=abc'
  : >"$CURL_LOG"
  : >"$CURL_NOAUTH_LOG"
  : >"$CURL_HEADERS"
}
curl_calls() { grep -c . "$CURL_LOG" 2>/dev/null || true; }
expect_curl_calls() {
  local got
  got=$(curl_calls)
  [ "$got" -eq "$1" ]
  # Saved first: the command substitution in check's message would reset $? before it is read.
  local rc=$?
  check "$1 Vercel API call(s) (got $got: $(tr '\n' ' ' <"$CURL_LOG"))" "$rc"
}
token_kept_out_of_argv() {
  grep -qxF "Authorization: Bearer tok" "$CURL_HEADERS"; check "token sent as a header from a file" $?
  ! grep -q 'header on argv' "$CURL_HEADERS"; check "no header on the command line" $?
  ! grep -qF -- 'tok' "$CURL_LOG"; check "token not in the URL" $?
  ! printf '%s' "$ERR" | grep -qw -- 'tok'; check "token never printed" $?
}

# --- staging rules ---------------------------------------------------------------------------

# Rule 2: only the listed folders, at the same relative paths, byte for byte.
case_allowlist() {
  put "wireframes/home.html" '<img src="assets/hero.png">'
  put "artifacts/forms/tech-call.html" "<form></form>"
  printf '\x89PNG\x00\xff' >"$T/hero.png"
  mkdir -p "$REPO/wireframes/assets"
  cp "$T/hero.png" "$REPO/wireframes/assets/hero.png"
  stage . .vercel/output wireframes artifacts
  expect_rc 0
  expect_valid_output
  expect_staged artifacts/forms/tech-call.html wireframes/assets/hero.png wireframes/home.html
  cmp -s "$T/hero.png" "$OUT/static/wireframes/assets/hero.png"; check "binary copied byte for byte" $?
  says "published: wireframes/home.html"
  says "Staged 3 file(s) from: wireframes artifacts."
}

# The folder list is an argument, not a hardcoded pair.
case_any_folders() {
  put "wireframes/home.html" home
  put "site/index.html" index
  put "site/deep/nested/dir/page.html" page
  stage . .vercel/output site
  expect_rc 0
  expect_staged site/deep/nested/dir/page.html site/index.html
}

# Rule 3: dotfiles and dot-folders at any depth; a dot-folder is not descended into.
case_dotfiles() {
  put "wireframes/home.html" home
  put "wireframes/.DS_Store" junk
  put "wireframes/.gitkeep" ""
  put "wireframes/.drafts/old.html" draft
  put "wireframes/a/b/.env" secret
  put "wireframes/a/b/page.html" page
  stage . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/a/b/page.html wireframes/home.html
  says "excluded (dotfile): wireframes/.drafts"
  says "excluded (dotfile): wireframes/a/b/.env"
  never_says "wireframes/.drafts/old.html"
  says "4 dotfile(s)"  # .DS_Store, .gitkeep, .drafts, a/b/.env
}

# Rule 4: symlinks to files and folders, inside or outside the repo, are never followed.
case_symlinks() {
  put "wireframes/home.html" home
  put "artifacts/tool/index.html" tool
  printf 'outside' >"$T/outside.txt"
  ln -s "$REPO/brand-strategy/positioning.md" "$REPO/wireframes/strategy.md"
  ln -s "$REPO/docs/adr" "$REPO/artifacts/adr"
  ln -s "$T/outside.txt" "$REPO/artifacts/tool/outside.txt"
  ln -s ../../brand-strategy "$REPO/artifacts/tool/rel"
  stage . .vercel/output wireframes artifacts
  expect_rc 0
  expect_staged artifacts/tool/index.html wireframes/home.html
  says "excluded (symlink): wireframes/strategy.md"
  says "excluded (symlink): artifacts/adr"
  says "4 symlink(s)"
}

# Rule 4 for the listed folder itself: a symlinked folder is an error, even next to real content.
case_symlinked_folder() {
  ln -s "$REPO/brand-strategy" "$REPO/wireframes"
  put "artifacts/x.html" x
  put ".vercel/output/sentinel" keep
  stage . .vercel/output wireframes artifacts
  expect_rc 1
  says "::error::'wireframes' is a symlink"
  expect_untouched_output
  never_says "positioning.md"
}

# Rule 5: each folder's own README, whatever its case; a deeper README is content.
case_readmes() {
  put "wireframes/README.md" doc
  put "artifacts/Readme.MD" doc
  put "site/readme.md" doc
  put "artifacts/tool/README.md" "a tool's own readme"
  put "wireframes/home.html" home
  stage . .vercel/output wireframes artifacts site
  expect_rc 0
  expect_staged artifacts/tool/README.md wireframes/home.html
  says "3 folder README(s)"
}

case_keep_readmes() {
  put "wireframes/README.md" doc
  put "wireframes/home.html" home
  stage --keep-readmes . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/README.md wireframes/home.html
}

# Names with spaces and other shell-hostile characters survive intact.
case_spaces() {
  put "wireframes/my page.html" spaced
  put "wireframes/sub dir/it's \$here & *.html" odd
  put "wireframes/sub dir/.hidden file" hidden
  stage . .vercel/output wireframes
  expect_rc 0
  expect_staged "wireframes/my page.html" "wireframes/sub dir/it's \$here & *.html"
  [ "$(cat "$OUT/static/wireframes/sub dir/it's \$here & *.html")" = odd ]; check "odd name copied" $?
}

# Names that look like options are just files: they publish, and nothing treats them as flags.
case_option_like_names() {
  put "wireframes/-rf" a
  put "wireframes/--help" b
  put "wireframes/-n/page.html" c
  put "wireframes/home.html" home
  stage . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/--help wireframes/-n/page.html wireframes/-rf wireframes/home.html
  says "published: wireframes/--help"
  [ -f "$REPO/DESIGN.md" ] && [ -d "$REPO/brand-strategy" ]; check "nothing outside the folders touched" $?
}

# Every README variant: only the folder's own README.md (any case) is left out.
case_readme_variants() {
  put "wireframes/readme.md" a
  put "artifacts/README.MD" b
  put "site/README.txt" c
  put "site/Readme.html" d
  put "site/index.html" e
  put "site/docs/README.md" f
  put "wireframes/home.html" home
  put "artifacts/x.html" x
  stage . .vercel/output wireframes artifacts site
  expect_rc 0
  expect_staged artifacts/x.html site/README.txt site/Readme.html site/docs/README.md site/index.html wireframes/home.html
  says "excluded (readme): wireframes/readme.md"
  says "excluded (readme): artifacts/README.MD"
  says "2 folder README(s)"
}

# Accented and other non-ASCII names are content: they publish byte for byte, and the log shows
# them quoted with printf %q, never as raw bytes.
case_non_ascii_names() {
  local accented=$'wireframes/presentaci\xc3\xb3n-se\xc3\xb1al.html' upper=$'wireframes/\xc3\x81rea/p\xc3\xa1gina.html' emoji=$'artifacts/caf\xc3\xa9 \xe2\x98\x95.pdf'
  put "$accented" a
  put "$upper" b
  put "$emoji" c
  put "wireframes/home.html" home
  stage . .vercel/output wireframes artifacts
  expect_rc 0
  expect_staged "$accented" "$upper" "$emoji" wireframes/home.html
  [ "$(cat "$OUT/static/$upper")" = b ]; check "\xc3\x81 (a 0x81 byte) copied intact" $?
  never_says "control character"
  says "published: $(export LC_ALL=C; printf '%q' "$accented")"
  ! printf '%s' "$ERR" | LC_ALL=C grep -q $'\xc3'; check "no raw non-ASCII byte in the log" $?
}

# Rule 2: a FIFO or a socket is not published, and the log says so.
case_special_files() {
  put "wireframes/home.html" home
  mkfifo "$REPO/wireframes/pipe"
  local sock=0
  if command -v python3 >/dev/null 2>&1 &&
    python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "$REPO/wireframes/sock" 2>/dev/null; then
    sock=1
  fi
  stage . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/home.html
  says "excluded (special): wireframes/pipe"
  if [ "$sock" -eq 1 ]; then
    says "excluded (special): wireframes/sock"
    says "2 special file(s)"
  else
    echo "    skip: no unix socket (python3 missing)"
  fi
}

# Rule 7: a control character in any path, published or excluded, fails the run before any path
# is printed: a newline would split one path into two log lines (or forge one).
case_control_chars() {
  local name
  for name in $'page\nwith-newline.html' $'tab\there.html' $'sub\ndir/page.html' $'.hidden\nfile' $'esc\033[31m.html'; do
    rm -rf "$REPO/wireframes"
    put "wireframes/home.html" home
    put "wireframes/$name" x
    put ".vercel/output/sentinel" keep
    stage . .vercel/output wireframes
    expect_rc 1
    says "::error::A path contains a control character"
    says "$(printf '%q' "wireframes/$name")"
    says "1 path(s) contain a control character. Nothing was staged."
    never_says "published:"
    never_says "excluded ("
    # A substring test, not grep -F: a pattern with a newline is several patterns to grep.
    [[ "$ERR" != *"$name"* ]]; rc=$?; check "name not printed raw: $(printf '%q' "$name")" "$rc"
    expect_untouched_output
    no_leftovers
  done
  # A symlink with a newline in its name, too.
  rm -rf "$REPO/wireframes"
  put "wireframes/home.html" home
  ln -s "$REPO/DESIGN.md" "$REPO/wireframes/"$'link\nname'
  stage . .vercel/output wireframes
  expect_rc 1
  says "::error::A path contains a control character"
}

# Rule 1: anything but a plain top-level name is refused before anything is wiped.
case_invalid_folders() {
  local bad
  for bad in .. ../x /etc . .git a/b wire/../docs -rf "" "two words" '*'; do
    put ".vercel/output/sentinel" keep
    stage . .vercel/output wireframes "$bad"
    expect_rc 2
    says "is not a plain top-level folder name"
    expect_untouched_output
  done
}

case_no_folders() {
  put ".vercel/output/sentinel" keep
  stage . .vercel/output
  expect_rc 2
  says "no folders to publish"
  expect_untouched_output
}

# A missing folder (or a file with that name) is an error, even when another folder has content:
# a renamed folder must not silently drop out of the site. Every bad name is reported, and the
# previous output is left as it was.
case_missing_folder() {
  put "wireframes/home.html" home
  put "artifacts" "a file, not a folder"
  put ".vercel/output/sentinel" keep
  stage . .vercel/output wireframes artifacts typo
  expect_rc 1
  says "::error::'typo' is not a folder"
  says "::error::'artifacts' is not a folder"
  never_says "published:"
  expect_untouched_output
}

# Zero files to publish is an error: `vercel deploy --prebuilt --prod` with an empty output would
# replace the live site with nothing. Folders with only excluded files, or nothing at all.
case_empty_output() {
  put "wireframes/README.md" doc
  put "artifacts/.gitkeep" ""
  mkdir -p "$REPO/wireframes/empty"
  put ".vercel/output/sentinel" keep
  stage . .vercel/output wireframes artifacts
  expect_rc 1
  says "::error::No files to publish in: wireframes artifacts."
  says "excluded (readme): wireframes/README.md"
  says "excluded (dotfile): artifacts/.gitkeep"
  expect_untouched_output
  # Only symlinks: still nothing to publish.
  rm -rf "$REPO/wireframes" "$REPO/artifacts"
  mkdir -p "$REPO/wireframes"
  ln -s "$REPO/DESIGN.md" "$REPO/wireframes/design.md"
  stage . .vercel/output wireframes
  expect_rc 1
  says "::error::No files to publish in: wireframes."
  expect_untouched_output
  # --keep-readmes makes the README content, so the same folder deploys.
  put "wireframes/README.md" doc
  stage --keep-readmes . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/README.md
}

# --allow-empty: zero files stage a valid, empty output and exit 0, for the workflow to decide.
# Every other rule still fails the run, and content still publishes as without the flag.
case_allow_empty() {
  put "wireframes/README.md" doc
  put "artifacts/.gitkeep" ""
  put ".vercel/output/stale.html" stale
  stage --allow-empty . .vercel/output wireframes artifacts
  expect_rc 0
  expect_valid_output
  expect_staged
  says "excluded (readme): wireframes/README.md"
  says "Staged 0 file(s) from: wireframes artifacts."
  never_says "::error::"
  # Both flags, in either order.
  stage --keep-readmes --allow-empty . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/README.md
  stage --allow-empty --keep-readmes . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/README.md
  # A missing folder still fails, and leaves the output as it was.
  put ".vercel/output/sentinel" keep
  stage --allow-empty . .vercel/output wireframes artefacts
  expect_rc 1
  says "::error::'artefacts' is not a folder"
  expect_untouched_output
  # Without the flag, zero files is still an error (see case_empty_output).
  stage . .vercel/output artifacts
  expect_rc 1
  says "::error::No files to publish in: artifacts."
}

# Deleted or renamed files must disappear on the next deploy.
case_wipes_previous() {
  put "wireframes/new.html" new
  put ".vercel/output/static/wireframes/old.html" old
  put ".vercel/output/static/brand-strategy/positioning.md" leaked
  stage . .vercel/output wireframes
  expect_rc 0
  expect_staged wireframes/new.html
  no_leftovers
}

# No staging leftovers next to <out-dir>, after a successful run or a failed one.
no_leftovers() {
  [ -z "$(find "$REPO/.vercel" -maxdepth 1 -name '.stage-static-output.*' 2>/dev/null)" ]
  check "no staging directories left in .vercel/" $?
}

# Rule 2: a subfolder find cannot read fails the run. Publishing what was readable would deploy
# an incomplete site with exit 0. Root reads anything, so the case cannot be set up as root.
case_unreadable_folder() {
  if [ "$(id -u)" -eq 0 ]; then echo "    skip: running as root"; return; fi
  put "wireframes/home.html" home
  put "wireframes/locked/page.html" page
  put ".vercel/output/sentinel" keep
  chmod 000 "$REPO/wireframes/locked"
  stage . .vercel/output wireframes
  chmod 755 "$REPO/wireframes/locked"
  expect_rc 1
  says "::error::Could not read everything under 'wireframes'"
  never_says "published:"
  expect_untouched_output
  no_leftovers
}

# A copy that fails after validation leaves <out-dir> as it was: the output is staged next to it
# and only swapped in once complete.
case_copy_fails_keeps_output() {
  if [ "$(id -u)" -eq 0 ]; then echo "    skip: running as root"; return; fi
  put "wireframes/home.html" home
  put "wireframes/secret.html" unreadable
  put ".vercel/output/sentinel" keep
  chmod 000 "$REPO/wireframes/secret.html"
  stage . .vercel/output wireframes
  chmod 644 "$REPO/wireframes/secret.html"
  [ "$RC" -ne 0 ]; check "non-zero exit (rc=$RC, output: $ERR)" $?
  never_says "published:"
  expect_untouched_output
  no_leftovers
}

case_duplicate_folder() {
  put "wireframes/home.html" home
  stage . .vercel/output wireframes wireframes
  expect_rc 0
  expect_staged wireframes/home.html
  says "Staged 1 file(s) from: wireframes."
}

case_out_dir_is_root() {
  put "wireframes/home.html" home
  local bad
  for bad in . ./ "$REPO" "$REPO/." wireframes/..; do
    stage . "$bad" wireframes
    expect_rc 2
    says "must be a directory inside the repository"
    [ -f "$REPO/DESIGN.md" ]; check "repo not wiped (out-dir '$bad')" $?
  done
}

# An ancestor of the repository, or anywhere outside it, is refused before anything is wiped.
case_out_dir_outside_repo() {
  put "wireframes/home.html" home
  mkdir -p "$T/elsewhere"
  printf 'keep' >"$T/elsewhere/sentinel"
  ln -s "$T/elsewhere" "$REPO/link"
  local bad
  for bad in .. ../.. / "$T" "$T/elsewhere" ../elsewhere link link/out .vercel/../../elsewhere; do
    stage . "$bad" wireframes
    expect_rc 2
    says "must be a directory inside the repository"
    [ -f "$REPO/DESIGN.md" ]; check "repo not wiped (out-dir '$bad')" $?
    [ "$(cat "$T/elsewhere/sentinel" 2>/dev/null)" = keep ]; check "outside dir not wiped (out-dir '$bad')" $?
  done
  # A nested out-dir that does not exist yet, given as an absolute path, is fine.
  stage . "$REPO/.vercel/output" wireframes
  expect_rc 0
  expect_staged wireframes/home.html
}

case_usage() {
  stage
  expect_rc 2
  says "usage:"
}

# --- workflow --------------------------------------------------------------------------------

# Every ${{ }} reaches a script through env:, never pasted into the shell source.
case_no_inline_expressions() {
  local inline
  inline=$(yq '.jobs.deploy.steps[] | select(has("run")) | .run' "$WF" | grep -F '${{' || true)
  [ -z "$inline" ]; check "no \${{ }} inside run: (found: $inline)" $?
  inline=$(yq '.jobs.deploy.steps[] | select(has("with")) | .with.script // ""' "$WF" | grep -F '${{' || true)
  [ -z "$inline" ]; check "no \${{ }} inside github-script (found: $inline)" $?
}

# The checkout is never uploaded: one CLI call, `deploy --prebuilt`, nothing that builds or pulls.
case_only_prebuilt_deploy() {
  local runs
  runs=$(yq '.jobs.deploy.steps[] | .run // ""' "$WF")
  [ "$(printf '%s' "$runs" | grep -o '"\$VERCEL_BIN"' | wc -l | tr -d ' ')" -eq 1 ]; check "exactly one vercel invocation" $?
  printf '%s' "$runs" | grep -qE '"\$VERCEL_BIN" deploy --prebuilt '; check "it is deploy --prebuilt" $?
  ! printf '%s' "$runs" | grep -qE '(vercel|VERCEL_BIN)"? (build|pull)\b'; check "no vercel build/pull" $?
  # The CLI comes from the lockfile install, never from npx resolving a package on the day.
  ! printf '%s' "$runs" | grep -qE '\bnpx\b'; check "no npx" $?
  local stage deploy
  stage=$(yq '.jobs.deploy.steps | to_entries | .[] | select(.value.name == "Stage allowlisted folders") | .key' "$WF")
  deploy=$(yq '.jobs.deploy.steps | to_entries | .[] | select(.value.name == "Vercel deploy") | .key' "$WF")
  [ -n "$stage" ] && [ -n "$deploy" ] && [ "$stage" -lt "$deploy" ]; check "staging runs before the deploy" $?
}

case_contract() {
  local v
  for v in VERCEL_TOKEN VERCEL_ORG_ID VERCEL_PROJECT_ID; do
    [ "$(yq ".on.workflow_call.secrets.$v.required" "$WF")" = false ]; check "$v is required: false" $?
  done
  [ "$(yq '.on.workflow_call.secrets | keys | length' "$WF")" -eq 3 ]; check "exactly three secrets declared" $?
  [ "$(yq '[.on.workflow_call.inputs[] | select(.required != false)] | length' "$WF")" -eq 0 ]; check "every input is required: false" $?
  [ "$(yq '.on.workflow_call.inputs | has("vercel-version")' "$WF")" = false ]; check "no vercel-version input: the lockfile pins the CLI" $?
  # Still declared, so a caller passing it does not fail with "Invalid input"; ignored otherwise.
  [ "$(yq '.on.workflow_call.inputs.platform-ref.default' "$WF")" = "" ]; check "platform-ref defaults to ''" $?
  # Every reusable checks platform out at the commit the caller's `uses:` resolved to, without
  # persisting the token. The count catches a removed checkout; code-review has two (context
  # script and guard script).
  local entry name want_n file got co='[.jobs[].steps[] | select(.with.path == ".platform")]'
  for entry in "ci 1" "deploy 1" "release 1" "deploy-static 1" "code-review 2"; do
    read -r name want_n <<<"$entry"
    file="$ROOT/.github/workflows/$name.yml"
    got=$(yq "$co | length" "$file")
    [ "$got" = "$want_n" ]; check "$name.yml has $want_n .platform checkout(s) (got: $got)" $?
    got=$(yq "$co | .[].with.repository" "$file" | sort -u)
    [ "$got" = '${{ job.workflow_repository }}' ]; check "$name.yml .platform repository is job.workflow_repository (got: $got)" $?
    got=$(yq "$co | .[].with.ref" "$file" | sort -u)
    [ "$got" = '${{ job.workflow_sha }}' ]; check "$name.yml .platform ref is job.workflow_sha (got: $got)" $?
    got=$(yq "$co | .[].with.persist-credentials" "$file" | sort -u)
    [ "$got" = false ]; check "$name.yml .platform checkout does not persist credentials (got: $got)" $?
  done
  local others
  others=$(yq '.jobs.deploy.steps[] | select(.name != "Warn that platform-ref is ignored")' "$WF")
  ! grep -qF 'platform-ref' <<<"$others"; check "no step but the warning reads platform-ref" $?
  [ "$(yq '.on.workflow_call.inputs.exclude-readmes.default' "$WF")" = true ]; check "exclude-readmes defaults to true" $?
  [ "$(yq '.jobs.deploy | has("permissions")' "$WF")" = false ]; check "no job-level permissions block" $?
  [ "$(yq '.on.workflow_call.outputs.url.value' "$WF")" = '${{ jobs.deploy.outputs.url }}' ]; check "url output wired" $?
  # What is published must be the commit the deployment, the PR comment and the summary report.
  [ "$(yq '.jobs.deploy.steps[] | select(.name == "Checkout caller repo") | .with.ref' "$WF")" = '${{ github.event.pull_request.head.sha || github.sha }}' ]
  check "caller checkout is the PR head, not the merge commit" $?
  yq '.jobs.deploy.steps[] | select(.name == "Finish GitHub deployment") | .if' "$WF" | grep -qF 'always()'
  check "finish step runs under always()" $?
  [ "$(yq '.jobs.deploy.steps[-1].name' "$WF")" = "Finish GitHub deployment" ]; check "finish is the last step" $?
  yq '.jobs.deploy.steps[] | select(.name == "Comment deploy URL on PR") | .with.script' "$WF" |
    grep -qF "c.user.login === 'github-actions[bot]'"
  check "PR comment only edits the bot's own comment" $?
  yq '.jobs.deploy.steps[] | select(.name == "Comment deploy URL on PR") | .with.script' "$WF" |
    grep -qF ".startsWith(marker)"
  check "PR comment only edits a comment that starts with the marker" $?
  ! yq '.jobs.deploy.steps[] | select(.name == "Comment deploy URL on PR") | .with.script' "$WF" | grep -qF ".includes(marker)"
  check "PR comment does not match the marker anywhere in the body" $?
  # The comment names the environment it deployed to, not always "preview".
  [ "$(yq '.jobs.deploy.steps[] | select(.name == "Comment deploy URL on PR") | .env.DEPLOY_ENV' "$WF")" = '${{ inputs.environment }}' ]
  check "PR comment gets the environment" $?
  ! yq '.jobs.deploy.steps[] | select(.name == "Comment deploy URL on PR") | .with.script' "$WF" | grep -qF 'Vercel preview'
  check "PR comment label is not hardcoded to preview" $?
  yq '.jobs.deploy.steps[] | select(.name == "Comment deploy URL on PR") | .with.script' "$WF" | grep -qF 'Opening it requires a Vercel login.'
  check "PR comment says a Vercel login is required" $?
}

# A multi-line `folders:` block is listed one folder per line, not inside one pair of backticks.
case_summary() {
  step_script "Summary"
  export ENVIRONMENT=production DEPLOY_URL=https://site.vercel.app HEAD_SHA=abc123
  export FOLDERS=$'wireframes\n  artifacts\n'
  run_step
  expect_rc 0
  local summary
  summary=$(cat "$GITHUB_STEP_SUMMARY")
  printf '%s\n' "$summary" | grep -qxF '  - `wireframes`'; check "wireframes listed (got: $summary)" $?
  printf '%s\n' "$summary" | grep -qxF '  - `artifacts`'; check "artifacts listed (got: $summary)" $?
  printf '%s\n' "$summary" | grep -qxF '### Vercel production deploy (static)'; check "heading names the environment" $?
  printf '%s\n' "$summary" | grep -qxF -- '- URL: https://site.vercel.app'; check "URL listed (got: $summary)" $?
  ! printf '%s\n' "$summary" | grep -qF 'Nothing to publish'; check "no nothing-to-publish line on a deploy" $?
  # Nothing to publish yet: a line saying so, and no URL.
  export NOTHING_TO_PUBLISH=true DEPLOY_URL=''
  : >"$T/summary"
  run_step
  expect_rc 0
  summary=$(cat "$GITHUB_STEP_SUMMARY")
  printf '%s\n' "$summary" | grep -qF 'Nothing to publish yet:'; check "nothing-to-publish line (got: $summary)" $?
  printf '%s\n' "$summary" | grep -qF 'The first content merged to the default branch will deploy production.'
  check "says what deploys production (got: $summary)" $?
  ! printf '%s\n' "$summary" | grep -qF -- '- URL:'; check "no URL line (got: $summary)" $?
  printf '%s\n' "$summary" | grep -qxF -- '- Folders:'; check "folders not called published (got: $summary)" $?
  unset NOTHING_TO_PUBLISH
}

# platform-ref is ignored: a caller that still passes it runs, and is told to remove it. The step
# runs only when the input is set, so a caller that dropped it sees a skipped step, and its run:
# never reads the value. All five reusables carry the same step, first in the job that checks
# platform out, before any check can fail the job.
case_warn_platform_ref() {
  local name="Warn that platform-ref is ignored"
  local text="::warning::platform-ref is ignored: platform is checked out at the commit your uses: line resolved to. Remove the input; v3 drops it."
  local sel='.jobs[].steps[] | select(.name == "Warn that platform-ref is ignored")'
  local wf file got want=''
  for wf in ci deploy deploy-static release code-review; do
    file="$ROOT/.github/workflows/$wf.yml"
    got=$(yq "[$sel] | length" "$file")
    [ "$got" = 1 ]; check "$wf.yml has one warning step (got: $got)" $?
    got=$(yq '[.jobs[] | select(.steps | any_c(.with.path == ".platform")) | .steps[0].name] | .[]' "$file" | sort -u)
    [ "$got" = "$name" ]; check "$wf.yml: the warning is the first step of the job (got: $got)" $?
    got=$(yq "$sel | .if" "$file" | sed -e 's/^\${{ *//' -e 's/ *}}$//')
    [ "$got" = "inputs.platform-ref != ''" ]; check "$wf.yml: the warning runs only when platform-ref is set (got: $got)" $?
    got=$(yq "$sel | has(\"env\")" "$file")
    [ "$got" = false ]; check "$wf.yml: the warning step has no env (got: $got)" $?
    # Read first: under pipefail, `! yq | grep -q` passes when grep's early exit kills yq.
    got=$(yq "$sel | .run" "$file")
    grep -qF -- "$text" <<<"$got"; check "$wf.yml: the warning step prints the warning (got: $got)" $?
    ! grep -qF '${{' <<<"$got"; check "$wf.yml: the warning step does not interpolate into run: (got: $got)" $?
    # Comments above the step differ per workflow; the step itself must not.
    got=$(yq "$sel | ... comments = \"\"" "$file")
    [ -n "$want" ] || want=$got
    [ "$got" = "$want" ]; check "$wf.yml has the same warning step as ci.yml (got: $got)" $?
  done
  # The body prints the warning as a workflow command.
  step_script "$name"
  run_step
  expect_rc 0
  says "$text"
}

check_env() { # ENVIRONMENT FOLDERS, then the secret names that are set
  export ENVIRONMENT=$1 FOLDERS=$2
  shift 2
  # A push to the default branch unless a case says otherwise.
  export EVENT_NAME=push REF=refs/heads/main DEFAULT_BRANCH=main
  export VERCEL_TOKEN='' VERCEL_ORG_ID='' VERCEL_PROJECT_ID=''
  local name
  for name in "$@"; do export "$name=value"; done
  [ -z "$VERCEL_PROJECT_ID" ] || export VERCEL_PROJECT_ID=prj_abc123
}

case_check_ok() {
  step_script "Check inputs and Vercel secrets"
  check_env production "wireframes artifacts" VERCEL_TOKEN VERCEL_ORG_ID VERCEL_PROJECT_ID
  run_step
  expect_rc 0
  never_says "::error::"
  # A preview runs from a pull request on any branch.
  check_env preview wireframes VERCEL_TOKEN VERCEL_ORG_ID VERCEL_PROJECT_ID
  export EVENT_NAME=pull_request REF=refs/pull/7/merge
  run_step
  expect_rc 0
  never_says "::error::"
}

# Production only from the default branch, whatever the caller's `if:` says.
case_check_production_guard() {
  step_script "Check inputs and Vercel secrets"
  check_env production wireframes VERCEL_TOKEN VERCEL_ORG_ID VERCEL_PROJECT_ID
  local event
  for event in pull_request pull_request_target; do
    export EVENT_NAME=$event REF=refs/heads/main
    run_step
    expect_rc 1
    says "::error::Production refused: this run was triggered by $event."
  done
  local ref
  for ref in refs/heads/feature refs/heads/main-old refs/tags/v1.0.0 refs/pull/7/merge ""; do
    export EVENT_NAME=push REF=$ref
    run_step
    expect_rc 1
    says "::error::Production refused: this run is on '$ref', not the default branch ('main')."
  done
  # The default branch is whatever the repository says, not always main.
  export EVENT_NAME=workflow_dispatch REF=refs/heads/trunk DEFAULT_BRANCH=trunk
  run_step
  expect_rc 0
  export REF=refs/heads/main
  run_step
  expect_rc 1
  says "not the default branch ('trunk')"
  # An unknown default branch refuses.
  export REF=refs/heads/main DEFAULT_BRANCH=''
  run_step
  expect_rc 1
  says "::error::Production refused: the workflow_dispatch event does not say which branch is the default one"
  # An event whose payload may lack repository.default_branch (schedule) is refused, fail closed.
  export EVENT_NAME=schedule REF=refs/heads/main DEFAULT_BRANCH=''
  run_step
  expect_rc 1
  says "::error::Production refused: the schedule event does not say which branch is the default one"
}

# VERCEL_PROJECT_ID is an id (prj_...), never a project name.
case_check_project_id() {
  step_script "Check inputs and Vercel secrets"
  check_env preview wireframes VERCEL_TOKEN VERCEL_ORG_ID VERCEL_PROJECT_ID
  local bad
  for bad in brand-brain-client prj_ 'prj_a b' prj_abc-def 'prj_1&x=y'; do
    export VERCEL_PROJECT_ID=$bad
    run_step
    expect_rc 1
    says "VERCEL_PROJECT_ID must be a Vercel project id (prj_ followed by letters and digits"
  done
  export VERCEL_PROJECT_ID=prj_9fA1b2C3
  run_step
  expect_rc 0
}

case_check_missing_secrets() {
  step_script "Check inputs and Vercel secrets"
  check_env preview wireframes VERCEL_TOKEN
  run_step
  expect_rc 1
  says "::error::Missing secret(s): VERCEL_ORG_ID VERCEL_PROJECT_ID."
}

case_check_bad_inputs() {
  step_script "Check inputs and Vercel secrets"
  check_env stage "  " VERCEL_TOKEN VERCEL_ORG_ID VERCEL_PROJECT_ID
  run_step
  expect_rc 1
  says "environment must be preview or production (got: 'stage')"
  says "folders is empty"
  check_env "" wireframes VERCEL_TOKEN VERCEL_ORG_ID VERCEL_PROJECT_ID
  run_step
  expect_rc 1
  says "environment must be preview or production (got: '')"
}

# The step splits `folders` and forwards exclude-readmes as --keep-readmes.
case_stage_step() {
  mkdir -p "$REPO/.platform/.github/scripts"
  cp "$SCRIPT" "$REPO/.platform/.github/scripts/"
  put "wireframes/README.md" doc
  put "wireframes/home.html" home
  put "artifacts/x.html" x
  step_script "Stage allowlisted folders"
  export FOLDERS=" wireframes   artifacts " EXCLUDE_READMES=true RUNNER_TEMP="$T/runner"
  mkdir -p "$RUNNER_TEMP"
  # The staged output leaves the checkout for a directory that holds nothing else.
  OUT="$RUNNER_TEMP/deploy-static/.vercel/output"
  run_step
  expect_rc 0
  expect_staged artifacts/x.html wireframes/home.html
  [ "$OUTPUTS" = "dir=$RUNNER_TEMP/deploy-static"$'\n'"files=2" ]; check "dir and files outputs (got: $OUTPUTS)" $?
  [ ! -e "$REPO/.vercel/output" ]; check "no output left in the checkout" $?
  [ "$(ls -A "$RUNNER_TEMP/deploy-static")" = .vercel ] && [ "$(ls -A "$RUNNER_TEMP/deploy-static/.vercel")" = output ]
  check "the deploy directory holds only .vercel/output" $?
  # A leftover from an earlier run in the same directory is replaced, not merged into.
  put "wireframes/new.html" new
  mkdir -p "$RUNNER_TEMP/deploy-static/vercel.json"
  run_step
  expect_rc 0
  expect_staged artifacts/x.html wireframes/home.html wireframes/new.html
  [ ! -e "$RUNNER_TEMP/deploy-static/vercel.json" ]; check "leftovers in the deploy directory removed" $?
  rm -f "$REPO/wireframes/new.html"
  export EXCLUDE_READMES=false
  run_step
  expect_rc 0
  expect_staged artifacts/x.html wireframes/README.md wireframes/home.html
  # A `folders: |` block: one per line, every line is published, not only the first.
  export FOLDERS=$'wireframes\nartifacts\n' EXCLUDE_READMES=true
  run_step
  expect_rc 0
  expect_staged artifacts/x.html wireframes/home.html
  export FOLDERS=$'  wireframes\n\tartifacts  \n\n'
  run_step
  expect_rc 0
  expect_staged artifacts/x.html wireframes/home.html
  export FOLDERS=$'wireframes\n../docs'
  run_step
  expect_rc 2
  says "'../docs' is not a plain top-level folder name"
  export FOLDERS="wireframes ../docs"
  run_step
  expect_rc 2
  says "'../docs' is not a plain top-level folder name"
  # A renamed folder fails the step, so the deploy never runs.
  export FOLDERS="wireframes artefacts"
  run_step
  expect_rc 1
  says "::error::'artefacts' is not a folder"
}

# Zero files: the step succeeds with files=0 and an empty output, and the project check decides.
case_stage_step_empty() {
  mkdir -p "$REPO/.platform/.github/scripts"
  cp "$SCRIPT" "$REPO/.platform/.github/scripts/"
  put "wireframes/README.md" doc
  put "artifacts/README.md" doc
  step_script "Stage allowlisted folders"
  export FOLDERS="wireframes artifacts" EXCLUDE_READMES=true RUNNER_TEMP="$T/runner"
  mkdir -p "$RUNNER_TEMP"
  OUT="$RUNNER_TEMP/deploy-static/.vercel/output"
  run_step
  expect_rc 0
  expect_valid_output
  expect_staged
  [ "$OUTPUTS" = "dir=$RUNNER_TEMP/deploy-static"$'\n'"files=0" ]; check "files=0 output (got: $OUTPUTS)" $?
  # A renamed folder still fails the step.
  export FOLDERS="wireframes artefacts"
  run_step
  expect_rc 1
  says "::error::'artefacts' is not a folder"
}

# The step always passes --allow-empty: the script comes from the same commit as this YAML, so it
# always has the option. exclude-readmes: false adds --keep-readmes.
case_stage_step_flags() {
  mkdir -p "$REPO/.platform/.github/scripts"
  cat >"$REPO/.platform/.github/scripts/stage-static-output.sh" <<'STUB'
printf '%s\n' "$*" >"$ARGS_LOG"
mkdir -p .vercel/output/static/wireframes
printf '{"version":3}\n' >.vercel/output/config.json
printf x >.vercel/output/static/wireframes/a.html
STUB
  step_script "Stage allowlisted folders"
  export FOLDERS=wireframes EXCLUDE_READMES=false RUNNER_TEMP="$T/runner" ARGS_LOG="$T/args"
  mkdir -p "$RUNNER_TEMP"
  run_step
  expect_rc 0
  # Keep the status first: a $(...) in check's message would reset $? before check reads it.
  local rc
  [ "$(cat "$ARGS_LOG")" = "--allow-empty --keep-readmes . .vercel/output wireframes" ]; rc=$?
  check "--allow-empty and --keep-readmes passed (got: $(cat "$ARGS_LOG"))" "$rc"
  export EXCLUDE_READMES=true
  run_step
  expect_rc 0
  [ "$(cat "$ARGS_LOG")" = "--allow-empty . .vercel/output wireframes" ]; rc=$?
  check "--allow-empty alone with exclude-readmes (got: $(cat "$ARGS_LOG"))" "$rc"
}

# Callers pinned to an older v2.x tag without platform-ref still load this script from main, and
# the v2.3.0 YAML passes --allow-empty only when this pattern matches the script. Keep the option's
# case label on a line of its own until v2 is no longer supported.
case_allow_empty_label_for_old_callers() {
  grep -qE '^[[:space:]]*--allow-empty\)' "$SCRIPT"
  check "stage-static-output.sh has an --allow-empty) case label" $?
}

# The deploy runs from the directory the staging step made: .vercel/output and nothing else. The
# checkout ($REPO) gets files that would steer the CLI if it ran there.
deploy_env() {
  export ENVIRONMENT=$1 VERCEL_TOKEN=tok VERCEL_ORG_ID=team_abc VERCEL_PROJECT_ID=prj_123
  export DEPLOY_DIR="$T/runner/deploy-static"
  mkdir -p "$DEPLOY_DIR/.vercel/output/static/wireframes"
  printf '{"version":3}\n' >"$DEPLOY_DIR/.vercel/output/config.json"
  printf 'home' >"$DEPLOY_DIR/.vercel/output/static/wireframes/home.html"
  put "vercel.json" '{"outputDirectory":"."}'
  put ".vercel/project.json" '{"projectId":"prj_other","orgId":"team_other"}'
  put ".vercelignore" ""
}
expect_cli_outside_checkout() {
  local cwd
  cwd=$(cat "$VERCEL_CWD_LOG")
  [ "$cwd" = "$(cd "$DEPLOY_DIR" && pwd)" ]; check "the CLI runs in the deploy directory (got: $cwd)" $?
  case "$cwd" in "$REPO"|"$REPO"/*) false ;; *) true ;; esac
  check "the CLI does not run in the checkout (got: $cwd)" $?
}

case_deploy_preview() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  stub_curl
  deploy_env preview
  run_step
  expect_rc 0
  local calls
  calls=$(cat "$VERCEL_LOG")
  [ "$calls" = "deploy --prebuilt --environment preview" ]
  check "preview: explicit --environment preview, no --prod (got: $calls)" $?
  [ "$OUTPUTS" = "url=https://brand-brain-abc123.vercel.app" ]; check "url output (got: $OUTPUTS)" $?
  expect_cli_outside_checkout
  # The target is read back for the deployment the CLI reported, then the URL is probed.
  expect_curl_calls 2
  grep -qxF "https://api.vercel.com/v13/deployments/brand-brain-abc123.vercel.app?teamId=team_abc" "$CURL_LOG"
  local rc=$?
  check "read back brand-brain-abc123.vercel.app (got: $(cat "$CURL_LOG"))" "$rc"
  [ "$(cat "$CURL_NOAUTH_LOG")" = "https://brand-brain-abc123.vercel.app/" ]
  rc=$?
  check "probed the URL without a token (got: $(cat "$CURL_NOAUTH_LOG"))" "$rc"
  says "Protected: an unauthenticated request got HTTP 302 -> https://vercel.com/sso-api?"
  token_kept_out_of_argv
  ! grep -qw -- 'tok' "$VERCEL_LOG"; check "token not on the vercel command line (got: $calls)" $?
}

# A personal scope: VERCEL_ORG_ID is a user id, so no teamId is sent.
case_deploy_preview_personal_scope() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  stub_curl
  deploy_env preview
  export VERCEL_ORG_ID=user_abc
  run_step
  expect_rc 0
  grep -qxF "https://api.vercel.com/v13/deployments/brand-brain-abc123.vercel.app" "$CURL_LOG"
  local rc=$?
  check "read back without teamId (got: $(cat "$CURL_LOG"))" "$rc"
}

# The read-back finds the preview went to production: the job fails loudly and reports no URL.
case_deploy_preview_became_production() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  stub_curl
  export GET_BODY='{"uid":"dpl_2","target":"production"}'
  deploy_env preview
  run_step
  expect_rc 1
  says "::error::https://brand-brain-abc123.vercel.app was deployed as a preview but Vercel reports target 'production'"
  [ -z "$OUTPUTS" ]; check "no url output (got: $OUTPUTS)" $?
}

# A read-back that fails or can't be read fails the job too: an unconfirmed preview is not reported.
case_deploy_preview_readback_error() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  deploy_env preview
  local code
  for code in 404 500 fail; do
    stub_curl
    export GET_CODE=$code
    run_step
    expect_rc 1
    says "Could not confirm that https://brand-brain-abc123.vercel.app is a preview deployment"
    [ -z "$OUTPUTS" ]; check "no url output on HTTP $code (got: $OUTPUTS)" $?
  done
  # Not JSON, or JSON without a `target` key (an empty or error body), confirms nothing.
  local body
  for body in 'not json' '{}' '{"error":{"code":"not_found"}}' '[]'; do
    stub_curl
    export GET_BODY=$body
    run_step
    expect_rc 1
    says "Vercel reports target 'unreadable'"
    [ -z "$OUTPUTS" ]; check "no url output for body '$body' (got: $OUTPUTS)" $?
  done
}

case_deploy_production() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  stub_curl
  export GET_BODY='{"uid":"dpl_2","target":"production"}'
  deploy_env production
  run_step
  expect_rc 0
  local calls
  calls=$(cat "$VERCEL_LOG")
  [ "$calls" = "deploy --prebuilt --prod" ]; check "production: --prod (got: $calls)" $?
  expect_cli_outside_checkout
  # Production reads its target back too, then probes the URL.
  expect_curl_calls 2
  [ "$OUTPUTS" = "url=https://brand-brain-abc123.vercel.app" ]; check "url output (got: $OUTPUTS)" $?
}

case_deploy_production_readback() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  deploy_env production
  local body
  for body in '{"uid":"dpl_2","target":null}' '{"uid":"dpl_2","target":"preview"}' '{"uid":"dpl_2","target":"staging"}' '{}' 'not json'; do
    stub_curl
    export GET_BODY=$body
    run_step
    expect_rc 1
    says "was deployed with --prod but Vercel reports target"
    [ -z "$OUTPUTS" ]; check "no url output for body '$body' (got: $OUTPUTS)" $?
  done
  stub_curl
  export GET_CODE=500
  run_step
  expect_rc 1
  says "Could not confirm that https://brand-brain-abc123.vercel.app is a production deployment"
}

# After the deploy, a visitor without a login must hit a login wall: 401, or a redirect to
# Vercel's SSO or login. A site that answers the visitor itself (2xx, 404, another redirect) is
# NOT protected. No answer, 403 (Firewall rules can send it on a public deployment), 429 and 5xx
# cannot confirm either way: retried three times, then the job fails with its own message. Every
# failure leaves no url output (so no PR comment, and the GitHub deployment is recorded as failed).
probe_run() { # <env> <codes> [location]
  stub_curl
  export PROBE_CODE=$2 PROBE_LOCATION=${3:-}
  [ "$1" = production ] && export GET_BODY='{"uid":"dpl_2","target":"production"}'
  run_step
}
probe_tries() { grep -c '\.vercel\.app/$' "$CURL_LOG"; }
case_deploy_protection_probe() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  local env case_ code loc
  for env in preview production; do
    deploy_env "$env"
    # Protected, on the first try.
    for case_ in "401|" "302|https://vercel.com/sso-api?url=x" "307|https://vercel.com/login?next=%2Fsso-api" "302|https://vercel.com/login"; do
      probe_run "$env" "${case_%%|*}" "${case_#*|}"
      expect_rc 0
      [ "$OUTPUTS" = "url=https://brand-brain-abc123.vercel.app" ]; check "$env, probe $case_: url output (got: $OUTPUTS)" $?
      [ "$(probe_tries)" -eq 1 ]; check "$env, probe $case_: one try" $?
    done
    # Not protected: no retry, the delete-it message.
    for case_ in "200|" "204|" "302|https://brand-brain-abc123.vercel.app/wireframes/" "302|https://evil.example/vercel.com/sso-api" "302|https://vercel.com.evil.example/sso-api" "302|http://vercel.com/sso-api" "302|"; do
      code=${case_%%|*} loc=${case_#*|}
      probe_run "$env" "$code" "$loc"
      expect_rc 1
      says "::error::https://brand-brain-abc123.vercel.app is LIVE and NOT protected: a visitor without a Vercel login got HTTP $code"
      says "Delete this deployment now in the Vercel dashboard"
      [ -z "$OUTPUTS" ]; check "$env, probe $case_: no url output (got: $OUTPUTS)" $?
      [ "$(probe_tries)" -eq 1 ]; check "$env, probe $case_: not retried" $?
    done
    # Unconfirmed every time: three tries, 5 s apart, then the could-not-confirm message.
    for code in 403 429 500 503 fail; do
      probe_run "$env" "$code"
      expect_rc 1
      says "::error::Could not confirm that https://brand-brain-abc123.vercel.app is protected: after 3 tries"
      says "Check it in Vercel before deleting it"
      never_says "LIVE and NOT protected"
      [ -z "$OUTPUTS" ]; check "$env, probe $code: no url output (got: $OUTPUTS)" $?
      [ "$(probe_tries)" -eq 3 ]; rc=$?; check "$env, probe $code: three tries (got $(probe_tries))" "$rc"
      [ "$(tr '\n' ' ' <"$SLEEP_LOG")" = "5 5 " ]; rc=$?; check "$env, probe $code: 5 s between tries (got: $(cat "$SLEEP_LOG"))" "$rc"
    done
    says "still got no answer"
    # Unconfirmed, then an answer: the answer decides.
    probe_run "$env" "503 fail 401"
    expect_rc 0
    [ "$(probe_tries)" -eq 3 ]; check "$env: retried until the login wall answered" $?
    # A 404 gets one retry (a fresh alias may not have propagated): 404 then 401 passes, two
    # 404s are NOT protected.
    probe_run "$env" "404 401"
    expect_rc 0
    [ "$(probe_tries)" -eq 2 ]; check "$env: 404 retried once, then the login wall" $?
    probe_run "$env" "404 404"
    expect_rc 1
    says "is LIVE and NOT protected: a visitor without a Vercel login got HTTP 404"
    [ "$(probe_tries)" -eq 2 ]; rc=$?; check "$env: two 404s are not protected after 2 tries (got $(probe_tries))" "$rc"
    [ "$(tr '\n' ' ' <"$SLEEP_LOG")" = "5 " ]; check "$env: 5 s before the 404 retry" $?
    probe_run "$env" "429 200"
    expect_rc 1
    says "is LIVE and NOT protected: a visitor without a Vercel login got HTTP 200"
    [ "$(probe_tries)" -eq 2 ]; check "$env: stops retrying once the site answers" $?
  done
  ! grep -q 'followed redirects' "$CURL_HEADERS"; check "the probe never follows redirects" $?
}

# Without a staged output, or with anything else in the deploy directory, the CLI never runs.
case_deploy_dir_guard() {
  step_script "Vercel deploy"
  stub_vercel "https://brand-brain-abc123.vercel.app"
  stub_curl
  deploy_env preview
  export DEPLOY_DIR=""
  run_step
  expect_rc 1
  says "The staged output is missing"
  deploy_env preview
  put "../runner/deploy-static/vercel.json" '{}'
  run_step
  expect_rc 1
  says "holds more than .vercel/output"
  # An empty output (staged with --allow-empty) is never uploaded, whatever the earlier steps did.
  local env
  for env in preview production; do
    rm -rf "$T/runner"
    deploy_env "$env"
    rm -rf "$DEPLOY_DIR/.vercel/output/static/wireframes"
    run_step
    expect_rc 1
    says "::error::The staged output has no files; refusing to deploy an empty site."
    [ -z "$OUTPUTS" ]; check "$env: no url output (got: $OUTPUTS)" $?
  done
  [ ! -s "$VERCEL_LOG" ]; check "the CLI never ran" $?
  expect_curl_calls 0
}

# The CLI gets the token from the step's env, never from argv.
case_deploy_token_from_env() {
  [ "$(yq '.jobs.deploy.steps[] | select(.name == "Vercel deploy") | .env.VERCEL_TOKEN' "$WF")" = '${{ secrets.VERCEL_TOKEN }}' ]
  check "VERCEL_TOKEN set in the deploy step's env" $?
  ! yq '.jobs.deploy.steps[] | .run // ""' "$WF" | grep -qE -- '--token'; check "no --token flag anywhere" $?
  local step
  for step in "Install the Vercel CLI" "Vercel deploy"; do
    [ "$(yq ".jobs.deploy.steps[] | select(.name == \"$step\") | .env.VERCEL_TELEMETRY_DISABLED" "$WF")" = 1 ]
    check "telemetry disabled in '$step'" $?
  done
}

# Job-level concurrency: production queues per repository, previews cancel older runs of the
# same pull request, and the group cannot collide with a caller's own workflow-level group.
case_concurrency() {
  # String assertions are all that can be tested outside GitHub; actionlint checks the syntax.
  local group cancel
  group=$(yq '.jobs.deploy.concurrency.group' "$WF")
  cancel=$(yq '.jobs.deploy.concurrency.cancel-in-progress' "$WF")
  case "$group" in refokus-platform-deploy-static-*) true ;; *) false ;; esac
  check "group has a prefix of its own (got: $group)" $?
  printf '%s' "$group" | grep -qF 'github.repository'; check "group is per repository" $?
  printf '%s' "$group" | grep -qF "inputs.environment == 'production' && 'production'"; check "one production group per repository" $?
  printf '%s' "$group" | grep -qF 'github.event.pull_request.number || github.ref'; check "previews grouped per pull request or ref" $?
  printf '%s' "$group" | grep -qF 'toJSON(inputs.folders)'; check "group includes the folders, on one line" $?
  printf '%s' "$group" | grep -qF 'inputs.concurrency-key'; check "group includes concurrency-key" $?
  [ "$(yq '.on.workflow_call.inputs.concurrency-key.default' "$WF")" = "" ] &&
    [ "$(yq '.on.workflow_call.inputs.concurrency-key.type' "$WF")" = string ]
  check "concurrency-key is an optional string defaulting to ''" $?
  [ "$cancel" = "\${{ inputs.environment != 'production' }}" ]; check "production never cancelled, previews are (got: $cancel)" $?
  ! grep -rqE 'group: *refokus-platform-deploy-static' "$ROOT/examples"; check "no example uses the reusable's prefix" $?
}

# The Start GitHub deployment step, run in node with a stub core: it loads github-deployment.cjs
# from the platform checkout and calls start().
case_start_deployment() {
  command -v node >/dev/null 2>&1 || { echo "    skip: node not installed"; return; }
  yq '.jobs.deploy.steps[] | select(.name == "Start GitHub deployment") | .with.script' "$WF" >"$T/start.js"
  cat >"$T/run-script.js" <<'EOF'
// Runs a github-script body the way actions/github-script does: an async function with
// require (resolved from the working directory), github, context and core.
const fs = require('fs');
const path = require('path');
const AsyncFunction = Object.getPrototypeOf(async () => {}).constructor;
const calls = { failed: [], warnings: [], started: 0 };
const core = {
  setFailed: (m) => calls.failed.push(String(m)),
  warning: (m) => calls.warnings.push(String(m)),
  info: () => {},
};
const req = (p) => require(p.startsWith('.') ? path.resolve(process.cwd(), p) : p);
const body = fs.readFileSync(process.argv[2], 'utf8');
new AsyncFunction('require', 'github', 'context', 'core', body)(req, {}, {}, core)
  .then(() => { globalThis.__started && (calls.started = globalThis.__started); console.log(JSON.stringify(calls)); })
  .catch((e) => { console.log(JSON.stringify({ threw: String(e) })); process.exit(1); });
EOF
  local out
  # With the script present, start() is called.
  mkdir -p "$REPO/.platform/.github/scripts"
  printf 'exports.start = async () => { globalThis.__started = (globalThis.__started || 0) + 1; };
'     >"$REPO/.platform/.github/scripts/github-deployment.cjs"
  out=$(cd "$REPO" && ENVIRONMENT=preview node "$T/run-script.js" "$T/start.js")
  printf '%s' "$out" | grep -qF '"failed":[],"warnings":[],"started":1'; check "start() runs when the script loads (got: $out)" $?
}

# --- the Vercel project check -----------------------------------------------------------------

PROJECT_STEP="Check the Vercel project"
precheck_env() { export ENVIRONMENT=${1:-preview} VERCEL_TOKEN=tok VERCEL_ORG_ID=team_abc VERCEL_PROJECT_ID=prj_123; }

case_precheck_has_production() {
  step_script "$PROJECT_STEP"
  stub_curl
  precheck_env
  run_step
  expect_rc 0
  says "protects all deployments with Vercel Authentication and is not connected to Git"
  says "has a READY production deployment"
  expect_curl_calls 2
  grep -qxF "https://api.vercel.com/v9/projects/prj_123?teamId=team_abc" "$CURL_LOG"
  local rc=$?
  check "read the project (got: $(cat "$CURL_LOG"))" "$rc"
  grep -qxF "https://api.vercel.com/v7/deployments?projectId=prj_123&teamId=team_abc&target=production&state=READY&limit=1" "$CURL_LOG"
  rc=$?
  check "asked for the project's READY production deployments (got: $(cat "$CURL_LOG"))" "$rc"
  token_kept_out_of_argv
}

# A personal scope: VERCEL_ORG_ID is a user id, which the API rejects as a teamId.
case_precheck_personal_scope() {
  step_script "$PROJECT_STEP"
  stub_curl
  precheck_env
  export VERCEL_ORG_ID=user_abc
  run_step
  expect_rc 0
  grep -qxF "https://api.vercel.com/v9/projects/prj_123" "$CURL_LOG"
  local rc=$?
  check "project read without teamId (got: $(cat "$CURL_LOG"))" "$rc"
  grep -qxF "https://api.vercel.com/v7/deployments?projectId=prj_123&target=production&state=READY&limit=1" "$CURL_LOG"
  rc=$?
  check "no teamId for a personal scope (got: $(cat "$CURL_LOG"))" "$rc"
}

# Production checks the project too, but not for a production deployment: it is what makes one.
case_precheck_production() {
  step_script "$PROJECT_STEP"
  stub_curl
  export LIST_BODY='{"deployments":[]}'
  precheck_env production
  export FILES=3
  run_step
  expect_rc 0
  [ -z "$OUTPUTS" ]; check "no nothing-to-publish output with files (got: $OUTPUTS)" $?
  expect_curl_calls 1
  grep -qxF "https://api.vercel.com/v9/projects/prj_123?teamId=team_abc" "$CURL_LOG"
  local rc=$?
  check "production reads the project (got: $(cat "$CURL_LOG"))" "$rc"
  token_kept_out_of_argv
}

case_precheck_no_production() {
  step_script "$PROJECT_STEP"
  precheck_env
  local files
  # Unset, non-zero and unreadable counts take the normal path.
  for files in "" 3 x 00; do
    stub_curl
    export LIST_BODY='{"deployments":[],"pagination":{"count":0}}' FILES=$files
    run_step
    expect_rc 1
    says "::error::Preview refused: the Vercel project has no READY production deployment."
    says "Vercel makes a project's first deployment production"
    says "Deploy production once from the default branch"
    never_says "Nothing to publish"
    token_kept_out_of_argv
  done
}

NOTICE="::notice::Nothing to publish yet: the listed folders have no files to publish and the Vercel project has no production deployment, so nothing was deployed. The first content merged to the default branch will deploy production."

# Zero files and no production deployment yet (a new repository): green, with a notice and the
# nothing-to-publish output that skips the GitHub deployment, the deploy and the PR comment.
case_empty_no_production() {
  step_script "$PROJECT_STEP"
  local env rc
  for env in production preview; do
    stub_curl
    export LIST_BODY='{"deployments":[],"pagination":{"count":0}}'
    precheck_env "$env"
    export FILES=0
    run_step
    expect_rc 0
    says "$NOTICE"
    never_says "::error::"
    [ "$OUTPUTS" = "nothing-to-publish=true" ]; check "$env: nothing-to-publish output (got: $OUTPUTS)" $?
    expect_curl_calls 2
    grep -qxF "https://api.vercel.com/v7/deployments?projectId=prj_123&teamId=team_abc&target=production&state=READY&limit=1" "$CURL_LOG"
    rc=$?
    check "$env: asked for READY production deployments (got: $(tr '\n' ' ' <"$CURL_LOG"))" "$rc"
    token_kept_out_of_argv
  done
}

# Zero files when production is live: an empty deploy would replace it, so the job fails, preview
# and production alike, as it did before --allow-empty.
case_empty_with_production() {
  step_script "$PROJECT_STEP"
  local env
  for env in production preview; do
    stub_curl
    precheck_env "$env"
    export FILES=0
    run_step
    expect_rc 1
    says "::error::No files to publish: every file in the listed folders is excluded"
    says "already has a READY production deployment"
    never_says "::notice::"
    [ -z "$OUTPUTS" ]; check "$env: no nothing-to-publish output (got: $OUTPUTS)" $?
  done
}

# Zero files, and the production list can't be read: unknown is not safe, so the job fails.
case_empty_list_error() {
  step_script "$PROJECT_STEP"
  local env code
  for env in production preview; do
    for code in 401 403 500 fail; do
      stub_curl
      precheck_env "$env"
      export FILES=0 LIST_CODE=$code
      run_step
      expect_rc 1
      says "::error::Deploy refused: the listed folders have no files to publish, and the job could not check for a READY production deployment (Vercel API HTTP"
      [ -z "$OUTPUTS" ]; check "$env/$code: no nothing-to-publish output (got: $OUTPUTS)" $?
    done
    local body
    for body in '<html>oops</html>' '{}' 'null' '{"error":{}}' '{"deployments":"abc"}' '{"deployments":null}'; do
      stub_curl
      precheck_env "$env"
      export FILES=0 LIST_BODY=$body
      run_step
      expect_rc 1
      says "could not read the Vercel API's list of production deployments"
      never_says "::notice::"
      [ -z "$OUTPUTS" ]; check "$env/$body: no nothing-to-publish output (got: $OUTPUTS)" $?
    done
  done
}

# Zero files never skips the project check: an unprotected, Git-connected or unreadable project
# fails before the production list is even asked for.
case_empty_project_check_fails() {
  step_script "$PROJECT_STEP"
  local env body
  for env in production preview; do
    for body in '{"id":"prj_123","ssoProtection":null,"link":null}' \
      '{"id":"prj_123","ssoProtection":{"deploymentType":"all"},"link":{"type":"github"}}' '{}'; do
      stub_curl
      export PROJECT_BODY=$body LIST_BODY='{"deployments":[]}'
      precheck_env "$env"
      export FILES=0
      run_step
      expect_rc 1
      says "::error::Deploy refused:"
      never_says "::notice::"
      [ -z "$OUTPUTS" ]; check "$env: no nothing-to-publish output (got: $OUTPUTS)" $?
      expect_curl_calls 1
    done
    stub_curl
    export PROJECT_CODE=500 LIST_BODY='{"deployments":[]}'
    precheck_env "$env"
    export FILES=0
    run_step
    expect_rc 1
    says "could not read the Vercel project's settings (Vercel API HTTP 500)"
    expect_curl_calls 1
  done
}

# What nothing-to-publish skips, and what it can't: the input checks, staging and the project
# check have no `if:`, so they always run first; the GitHub deployment and the deploy are
# skipped; the PR comment and the finish step depend on those. Only the project check sets it.
case_empty_wiring() {
  local step want
  want="\${{ steps.project.outputs.nothing-to-publish != 'true' }}"
  for step in "Start GitHub deployment" "Vercel deploy"; do
    [ "$(yq ".jobs.deploy.steps[] | select(.name == \"$step\") | .if" "$WF")" = "$want" ]
    check "'$step' is skipped when there is nothing to publish" $?
  done
  for step in "Check inputs and Vercel secrets" "Checkout caller repo" "Checkout platform repo (for its scripts)" \
    "Install the Vercel CLI" "Stage allowlisted folders" "$PROJECT_STEP"; do
    [ "$(yq ".jobs.deploy.steps[] | select(.name == \"$step\") | has(\"if\")" "$WF")" = false ]
    check "'$step' always runs" $?
  done
  [ "$(yq ".jobs.deploy.steps[] | select(.name == \"$PROJECT_STEP\") | .id" "$WF")" = project ]
  check "project check has id project" $?
  [ "$(yq ".jobs.deploy.steps[] | select(.name == \"$PROJECT_STEP\") | .env.FILES" "$WF")" = '${{ steps.stage.outputs.files }}' ]
  check "project check reads the staged file count" $?
  yq '.jobs.deploy.steps[] | select(.name == "Comment deploy URL on PR") | .if' "$WF" | grep -qF "steps.deploy.outcome == 'success'"
  check "PR comment only after a successful deploy" $?
  yq '.jobs.deploy.steps[] | select(.name == "Finish GitHub deployment") | .if' "$WF" | grep -qF "steps.gh-deployment.outputs.deployment-id != ''"
  check "finish only when a deployment was started" $?
  [ "$(yq '.jobs.deploy.outputs.url' "$WF")" = '${{ steps.deploy.outputs.url }}' ]; check "url comes from the deploy step only" $?
  [ "$(yq '.jobs.deploy.steps[] | .run // ""' "$WF" | grep -c 'nothing-to-publish=true')" -eq 1 ]
  check "only one step sets nothing-to-publish" $?
}

# Any answer other than a readable 200 refuses the preview: unknown is not safe.
case_precheck_api_error() {
  step_script "$PROJECT_STEP"
  precheck_env
  local code
  for code in 401 403 404 500 fail; do
    stub_curl
    export LIST_CODE=$code
    run_step
    expect_rc 1
    says "Preview refused: could not check for a READY production deployment"
    token_kept_out_of_argv
  done
  says "(Vercel API HTTP 000)"
  # A 200 whose body has no deployments array is unreadable, not "no production deployment".
  local body
  for body in '<html>oops</html>' '{}' 'null' '{"error":{}}' '{"deployments":"abc"}' '{"deployments":null}'; do
    stub_curl
    export LIST_BODY=$body
    run_step
    expect_rc 1
    says "could not read the Vercel API's list of production deployments"
  done
}

# Vercel Authentication must cover every deployment, production domain included, for preview
# and production alike. Every other scope, or none, refuses.
case_project_not_all_deployments() {
  step_script "$PROJECT_STEP"
  local env type
  for env in preview production; do
    for type in preview prod_deployment_urls_and_all_previews all_except_custom_domains ALL; do
      stub_curl
      export PROJECT_BODY="{\"id\":\"prj_123\",\"ssoProtection\":{\"deploymentType\":\"$type\"},\"link\":null}"
      precheck_env "$env"
      run_step
      expect_rc 1
      says "::error::Deploy refused: Vercel Authentication does not protect all deployments of this project (ssoProtection.deploymentType is '$type', needs 'all')"
      says "Settings -> Deployment Protection, turn Vercel Authentication on and set it to All Deployments"
      expect_curl_calls 1
      token_kept_out_of_argv
    done
  done
}

case_project_sso_off() {
  step_script "$PROJECT_STEP"
  local env body
  for env in preview production; do
    for body in '{"id":"prj_123","ssoProtection":null,"link":null}' '{"id":"prj_123"}' '{"id":"prj_123","ssoProtection":{}}' '{"id":"prj_123","ssoProtection":"all"}'; do
      stub_curl
      export PROJECT_BODY=$body
      precheck_env "$env"
      run_step
      expect_rc 1
      says "::error::Deploy refused: Vercel Authentication does not protect all deployments"
      expect_curl_calls 1
    done
  done
}

# A Git-connected project is deployed by Vercel's Git integration too, whole repository included.
case_project_git_connected() {
  step_script "$PROJECT_STEP"
  local env
  for env in preview production; do
    stub_curl
    export PROJECT_BODY='{"id":"prj_123","ssoProtection":{"deploymentType":"all"},"link":{"type":"github","org":"refokus-agency","repo":"brand-brain-x","productionBranch":"main","deployHooks":[]}}'
    precheck_env "$env"
    run_step
    expect_rc 1
    says "::error::Deploy refused: the Vercel project is connected to a Git repository (github)."
    says "Settings -> Git and click Disconnect"
    never_says "brand-brain-x"
    expect_curl_calls 1
  done
  # Unprotected and Git-connected: both problems are reported in one run.
  stub_curl
  export PROJECT_BODY='{"id":"prj_123","ssoProtection":null,"link":{"type":"gitlab"}}'
  precheck_env production
  run_step
  expect_rc 1
  says "Vercel Authentication does not protect all deployments"
  says "connected to a Git repository (gitlab)"
}

# Vercel leaves `link` out of an unlinked project (@vercel/sdk types it optional, not nullable,
# unlike ssoProtection), so an absent key is "not connected", like null.
case_project_link_absent() {
  step_script "$PROJECT_STEP"
  local env
  for env in preview production; do
    stub_curl
    export PROJECT_BODY='{"id":"prj_123","name":"brand-brain","ssoProtection":{"deploymentType":"all"}}'
    precheck_env "$env"
    run_step
    expect_rc 0
    says "is not connected to Git"
  done
}

# The project can't be read: refuse, preview and production alike.
case_project_api_error() {
  step_script "$PROJECT_STEP"
  local env code body
  for env in preview production; do
    precheck_env "$env"
    for code in 401 403 404 500 fail; do
      stub_curl
      export PROJECT_CODE=$code
      run_step
      expect_rc 1
      says "::error::Deploy refused: could not read the Vercel project's settings (Vercel API HTTP"
      expect_curl_calls 1
      token_kept_out_of_argv
    done
    says "(Vercel API HTTP 000)"
    for body in 'not json' '{}' '[]' '{"error":{"code":"forbidden"}}'; do
      stub_curl
      export PROJECT_BODY=$body
      run_step
      expect_rc 1
      says "could not read the Vercel project's settings (the API answer is not a project)"
    done
  done
}

# Ids go into the URL, so anything but a plain id is refused before any call.
case_precheck_bad_ids() {
  step_script "$PROJECT_STEP"
  stub_curl
  precheck_env
  local bad
  for bad in 'prj_1&target=preview' brand-brain-client prj_ 'prj_abc-def' PRJ_abc; do
    stub_curl
    export VERCEL_PROJECT_ID=$bad
    run_step
    expect_rc 1
    says "VERCEL_PROJECT_ID is not a Vercel project id (prj_...)"
    expect_curl_calls 0
  done
}

# The project check runs for every environment, and before the GitHub deployment and the deploy.
case_precheck_wiring() {
  local check_i start_i deploy_i
  [ "$(yq ".jobs.deploy.steps[] | select(.name == \"$PROJECT_STEP\") | has(\"if\")" "$WF")" = false ]
  check "project check runs for every environment" $?
  check_i=$(yq ".jobs.deploy.steps | to_entries | .[] | select(.value.name == \"$PROJECT_STEP\") | .key" "$WF")
  start_i=$(yq '.jobs.deploy.steps | to_entries | .[] | select(.value.name == "Start GitHub deployment") | .key' "$WF")
  deploy_i=$(yq '.jobs.deploy.steps | to_entries | .[] | select(.value.name == "Vercel deploy") | .key' "$WF")
  [ -n "$check_i" ] && [ "$check_i" -lt "$start_i" ] && [ "$check_i" -lt "$deploy_i" ]
  check "project check runs before the GitHub deployment and the deploy" $?
}

# --- Vercel CLI install -----------------------------------------------------------------------

# A stub `npm` that logs its arguments and working directory, and lays out the CLI as `npm ci`
# would. NPM_FAIL=1 makes it fail.
stub_npm() {
  mkdir -p "$T/bin"
  cat >"$T/bin/npm" <<'EOF'
#!/usr/bin/env bash
printf '%s | %s\n' "$PWD" "$*" >>"$NPM_LOG"
[ "${NPM_FAIL:-0}" = 1 ] && { echo "npm ERR! network" >&2; exit 1; }
mkdir -p node_modules/.bin
printf '#!/usr/bin/env bash\necho "Vercel CLI 65.7.0"\n' >node_modules/.bin/vercel
chmod +x node_modules/.bin/vercel
EOF
  chmod +x "$T/bin/npm"
  export NPM_LOG="$T/npm.log"
  : >"$NPM_LOG"
}

case_install_step() {
  mkdir -p "$REPO/.platform/.github/scripts/vercel-cli"
  cp "$ROOT/.github/scripts/vercel-cli/package.json" "$ROOT/.github/scripts/vercel-cli/package-lock.json" \
    "$REPO/.platform/.github/scripts/vercel-cli/"
  # A caller .npmrc that must not apply: the install runs outside the checkout.
  put ".npmrc" "ignore-scripts=false"
  step_script "Install the Vercel CLI"
  stub_npm
  export RUNNER_TEMP="$T/runner"
  mkdir -p "$RUNNER_TEMP"
  run_step
  expect_rc 0
  local log
  log=$(cat "$NPM_LOG")
  [ "$log" = "$T/runner/vercel-cli | ci --ignore-scripts --no-audit --no-fund" ]
  check "npm ci --ignore-scripts, run from \$RUNNER_TEMP/vercel-cli (got: $log)" $?
  cmp -s "$ROOT/.github/scripts/vercel-cli/package-lock.json" "$T/runner/vercel-cli/package-lock.json"
  check "installs from platform's lockfile" $?
  [ "$OUTPUTS" = "bin=$T/runner/vercel-cli/node_modules/.bin/vercel" ]; check "bin output (got: $OUTPUTS)" $?
  says "Vercel CLI 65.7.0"
  [ ! -e "$REPO/node_modules" ]; check "nothing installed into the checkout" $?
  # A failed install fails the step.
  export NPM_FAIL=1
  run_step
  expect_rc 1
  [ -z "$OUTPUTS" ]; check "no bin output on a failed install (got: $OUTPUTS)" $?
  unset NPM_FAIL
}

# The install step holds no secret: whatever runs during the install cannot read one.
case_install_step_no_secrets() {
  local env
  env=$(yq '.jobs.deploy.steps[] | select(.name == "Install the Vercel CLI") | .env // {} | to_entries | .[].value' "$WF")
  ! printf '%s' "$env" | grep -qF 'secrets.'; check "no secrets in the install step's env (got: $env)" $?
  [ "$(yq '.jobs.deploy | has("env")' "$WF")" = false ]; check "no job-level env" $?
  [ "$(yq '.jobs.deploy.steps[] | select(.name == "Vercel deploy") | .env.VERCEL_BIN' "$WF")" = '${{ steps.vercel-cli.outputs.bin }}' ]
  check "the deploy runs the installed binary" $?
  local install_i deploy_i
  install_i=$(yq '.jobs.deploy.steps | to_entries | .[] | select(.value.name == "Install the Vercel CLI") | .key' "$WF")
  deploy_i=$(yq '.jobs.deploy.steps | to_entries | .[] | select(.value.name == "Vercel deploy") | .key' "$WF")
  [ -n "$install_i" ] && [ "$install_i" -lt "$deploy_i" ]; check "install runs before the deploy" $?
}

# The lockfile pins exactly the version package.json asks for, from the public registry.
case_cli_lockfile() {
  local dir="$ROOT/.github/scripts/vercel-cli" want got
  want=$(jq -r '.dependencies.vercel' "$dir/package.json")
  [[ "$want" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; check "package.json pins an exact vercel version (got: $want)" $?
  got=$(jq -r '.packages["node_modules/vercel"].version' "$dir/package-lock.json")
  [ "$want" = "$got" ]; check "lockfile has vercel $want (got: $got)" $?
  [ "$(jq -r '.packages[""].dependencies.vercel' "$dir/package-lock.json")" = "$want" ]
  check "lockfile root matches package.json" $?
  ! jq -r '.packages[] | .resolved // empty' "$dir/package-lock.json" | grep -qv '^https://registry\.npmjs\.org/'
  check "every package resolves from registry.npmjs.org" $?
  # --ignore-scripts skips these, and the Script tests CLI job proves the CLI works without them.
  # A bump that adds one fails here, so someone checks the CLI still works without it.
  got=$(jq -r '.packages | to_entries[] | select(.value.hasInstallScript) | .key' "$dir/package-lock.json" | LC_ALL=C sort | tr '\n' ' ')
  [ "$got" = "node_modules/esbuild node_modules/fsevents " ]
  check "only esbuild and fsevents declare install scripts (got: $got)" $?
}

# Anything but a bare https URL on the last stdout line fails the step and writes no output.
case_deploy_bad_url() {
  step_script "Vercel deploy"
  deploy_env preview
  local bad
  for bad in "" "Error: something" "http://x.vercel.app" "https://x.vercel.app/path" 'https://x.vercel.app$(id)'; do
    stub_vercel "$bad"
    run_step
    expect_rc 1
    says "did not print a deployment URL"
    [ -z "$OUTPUTS" ]; check "no url output for '$bad' (got: $OUTPUTS)" $?
  done
}

# --- runner ----------------------------------------------------------------------------------

ALL=(allowlist any_folders dotfiles symlinks symlinked_folder readmes keep_readmes spaces
  option_like_names readme_variants non_ascii_names special_files
  invalid_folders no_folders missing_folder empty_output wipes_previous unreadable_folder
  copy_fails_keeps_output duplicate_folder
  out_dir_is_root out_dir_outside_repo usage no_inline_expressions only_prebuilt_deploy contract
  summary warn_platform_ref check_ok check_production_guard check_project_id check_missing_secrets
  check_bad_inputs
  stage_step stage_step_empty stage_step_flags allow_empty_label_for_old_callers
  control_chars allow_empty
  deploy_preview deploy_preview_personal_scope deploy_preview_became_production
  deploy_preview_readback_error deploy_production deploy_production_readback
  deploy_protection_probe deploy_dir_guard deploy_token_from_env deploy_bad_url concurrency
  start_deployment
  precheck_has_production precheck_personal_scope precheck_production precheck_no_production
  precheck_api_error project_not_all_deployments project_sso_off project_git_connected
  project_link_absent project_api_error precheck_bad_ids precheck_wiring
  empty_no_production empty_with_production empty_list_error empty_project_check_fails empty_wiring
  install_step install_step_no_secrets cli_lockfile)
[ $# -gt 0 ] && ALL=("$@")

failed=()
n=0
for c in "${ALL[@]}"; do
  n=$((n + 1))
  setup
  CASE_FAIL=0
  # A mistyped name must fail, not pass by running nothing.
  if declare -F "case_$c" >/dev/null; then
    "case_$c"
  else
    echo "    FAIL: no such case: $c"
    CASE_FAIL=1
  fi
  if [ "$CASE_FAIL" -eq 0 ]; then
    echo "PASS ${n}/${#ALL[@]} $c"
  else
    echo "FAIL ${n}/${#ALL[@]} $c"
    failed+=("$c")
  fi
done

if [ "${#failed[@]}" -eq 0 ]; then
  echo "All ${#ALL[@]} cases passed."
  exit 0
fi
echo "Failed: ${failed[*]}"
exit 1
