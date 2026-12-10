# Contributing

How to change the reusables in this repo without breaking every downstream project.

## Who this is for

If you're one of the small group of maintainers on this repo (CI/CD improvements, fixes to the reusables, adding new project types), read this before opening a PR.

If you're a consumer of the reusables (you have a caller workflow in your repo), you don't need this — read [getting-started.md](getting-started.md) or [migration.md](migration.md) instead.

## The blast radius

Most repos in the org point their workflows at `refokus-agency/platform@v2` (the floating major tag; `@v1` is frozen at `v1.12.1`). A breaking change merged into `main` becomes part of the next release, and once that release is cut, `@v2` moves to it — at which point every consumer picks it up.

Treat this repo accordingly:

- Never push directly to `main`. Always PR.
- Always test on a branch first (see "Testing changes" below).
- When in doubt, ask someone to review even trivial changes — a missing backtick in YAML can take everything down.
- A truly breaking change should not land on `main` casually — it requires a major bump (see [Breaking changes](#breaking-changes)).

## Development workflow

### 1. Branch off `main`

```bash
git checkout main
git pull
git checkout -b fix/whatever
```

### 2. Make your change

Common change types and their scope:

- **Bug in a reusable**: edit the `.yml` in `.github/workflows/` or `.github/actions/setup/`.
- **New input**: add to the `inputs:` section of the reusable. Make it optional with a sensible default unless you want to force every caller to update.
- **New project type**: usually means a new caller example in `examples/` + docs update. Rarely a new reusable.
- **Doc changes**: just edit the markdown.

Keep changes small. A PR that touches one reusable is easy to review; a PR that restructures everything is not.

### 3. Test on a branch (see next section)

### 4. Open a PR

PR description should cover:

- What changed and why.
- Which project types / repos are affected.
- Whether it's a breaking change (changes the contract callers depend on).
- How you tested it.

### 5. Merge

After review, squash-merge into `main`. The merge becomes part of the next release-please release PR; once that PR is merged, `@v2` moves to the new commit and consumers pick it up on their next run.

This holds for the files the reusables check out too. Platform's scripts, the composite action and the lockfiles come from the commit the caller's `uses:` resolved to, so a fix to them reaches `@v2` callers only through a release, never straight from `main`.

## Testing changes

You can't test a reusable workflow by "running" it — it only runs when called. Options:

### Option A: Test against your branch in a real repo

1. In your branch, push to `refokus-agency/platform`.
2. In a test repo (pick a low-stakes one — `navigation` or a throwaway), temporarily change the caller's `uses:` line to point at your branch:

   ```yaml
   uses: refokus-agency/platform/.github/workflows/ci.yml@your-branch-name
   ```

3. Push a commit to trigger the caller.
4. Watch the run. Iterate.
5. Once happy, revert the test repo to `@v2`, merge your PR into `platform`.

This is the most realistic test — it exercises the actual caller → reusable path.

**The branch runs end to end, scripts included.** Every reusable checks platform out at the commit your `uses:` line resolved to (`job.workflow_sha`), so the run takes your branch's workflow, composite action, scripts and Vercel CLI lockfile together, `deploy-static.yml` included. Leave `platform-ref` out of the test caller: it is ignored and only logs a warning. See [architecture.md](architecture.md#why-does-each-reusable-re-checkout-the-platform-repo).

**For `code-review.yml` this is the only option, and step 3 differs.** Trigger it by commenting `@claude review` on a pull request in the test repo, not by pushing. And do not reach for the dogfood caller in this repo instead: GitHub runs an `issue_comment` workflow from the default branch, so the in-repo caller exercises `code-review.yml` as it exists on `main`, never the version on your branch. See [architecture.md](architecture.md#testing-a-change-to-code-reviewyml).

### Option B: act (local runner)

[`act`](https://github.com/nektos/act) runs workflows locally in Docker. It has limitations (reusable workflows with secrets don't work perfectly, composite actions sometimes misbehave) but it catches syntax errors and obvious logic bugs fast.

```bash
# From the platform repo root
act -j ci -W .github/workflows/ci.yml
```

Use it for quick feedback; don't rely on it as the only test.

### Option C: dry-run with `workflow_dispatch`

Add a temporary `workflow_dispatch:` trigger to the reusable's `on:` block (alongside `workflow_call`), push to a branch, and trigger it manually from the Actions tab. This runs the reusable standalone without a caller.

Useful for testing in isolation, but **remove the `workflow_dispatch` trigger before merging** — reusables shouldn't be manually triggerable in main.

## Versioning

Callers reference the floating major tag of the current major, `@v2`. `@v2` always points at the latest non-breaking release on the v2.x line. `@v1` is frozen at `v1.12.1`.

- **Patch / minor changes** (non-breaking): each release moves `@v2` to the new commit. Callers on `@v2` pick it up on their next run.
- **Breaking changes**: a new major (`v3`) is cut. Callers stay on `@v2` until they explicitly migrate by editing their `uses:` line, as happened with `v1` → `v2` (see [migration.md → Upgrading from v1 to v2](migration.md#upgrading-from-v1-to-v2)).

`@main` is still available — useful for testing pre-release changes from a low-stakes consumer, or for repos that want bleeding edge. The vast majority should use `@v2`.

### How releases work

Releases are automated by [release-please](https://github.com/googleapis/release-please-action) on every push to `main`:

1. Commits on `main` use [conventional commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `chore:`, `docs:`, `refactor:`, etc., with `feat!:` or a `BREAKING CHANGE:` footer for breaking changes).
2. Release-please opens (or updates) a pending **release PR** that aggregates all unreleased commits, calculates the next semver bump from the conventional commit types, and updates `CHANGELOG.md`.
3. When you merge the release PR, release-please:
   - Tags the merge commit (`v1.2.3`).
   - Creates a GitHub Release.
   - The `release-please.yml` workflow's follow-up job force-moves `v2` to the same commit, so consumers on `@v2` pick up the change.

Two visible artifacts: the **release PR** (your gate to cut the version when you want) and the **GitHub Release** (after merge, with changelog).

## Breaking changes

A change is **breaking** if it:

- Removes or renames an input.
- Changes the default of an input in a way that changes behavior.
- Adds a `required: true` input or secret.
- Changes the semantics of an existing input (e.g. `environment: stage` now means something different).

For breaking changes:

1. Use a `feat!:` prefix or include a `BREAKING CHANGE:` footer in the commit. Release-please picks this up and cuts a major bump (for example `v2.x.y` → `v3.0.0`) on the next release PR.
2. Document the migration path in a `## Upgrading from vN to vN+1` section of [migration.md](migration.md) (see [Upgrading from v1 to v2](migration.md#upgrading-from-v1-to-v2)).
3. Announce in the team channel before merging the release PR — once `v2` exists, `@v1` stops moving and consumers stay on the old line until they migrate explicitly.
4. Update `examples/` in this repo to point at `@v2` so new repos start on the current major.

Note: callers on `@v1` are not *broken* when `v2` is cut — nothing about their current runs changes. But they do go **stale**, and more so than the usual semver story suggests: release-please treats this repo as a single package on `main`, so once `main` is on 2.x there is no v1.x release line to publish to and no maintenance branch feeding one. The `v1` tag simply stops moving, and every fix after that point is invisible to anyone pinned there until they re-pin.

That cost is per *repo*, not per reusable — a major cut for one workflow strands callers of all five. So a change that is semantically breaking in a reusable with very few consumers may legitimately ship as `feat:` on the current major instead, with the contract change documented in prose. See [architecture.md](architecture.md#on-versioning) for the one precedent, its reasoning, and the condition under which it expires. [ADR 0001](adr/0001-platform-scripts-come-from-the-workflow-commit.md) records a different exception: a default whose old behavior was the bug, changed as `fix:` while the input stays declared.

## Adding a new input

Prefer additive changes:

```yaml
inputs:
  existing-input:
    type: string
    default: 'old-default'
  new-input:            # <-- added
    type: string
    default: 'safe-default'
    required: false     # <-- optional, so existing callers don't break
```

When in doubt, default to the current behavior. Callers that want the new behavior opt in explicitly.

## Adding a new secret

Secrets are a touchier change because repos may not have the secret configured at all.

- If the reusable marks the secret as `required: true`, every caller must have it. Repos that don't will fail.
- Prefer making new secrets optional (`required: false`) and having the reusable behave gracefully when they're missing.

## Pinning third-party actions

**Every third-party `uses:` under `.github/` must reference a full-length commit SHA with a trailing version comment.** Never a tag, never a branch.

```yaml
# Right
uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1

# Wrong — a tag is mutable, and whoever can move it runs code in every consumer repo
uses: actions/checkout@v7
```

This applies to `.github/workflows/**` and `.github/actions/**`. It does **not** apply to first-party `refokus-agency/platform/...@v2` references in `examples/` (those are deliberately floating — see [architecture.md](architecture.md#why-are-third-party-actions-pinned-by-sha)) or to local `./` references.

Don't type SHAs by hand. Generate them:

```sh
brew install suzuki-shunsuke/pinact/pinact
pinact run
```

`pinact run` rewrites every unpinned ref in place and writes the matching version comment. `.pinact.yaml` at the repo root scopes it to `.github/`, so it will not touch `examples/`.

pinact is a **local** tool here. CI does not run it — the gate is our own script, so that no third-party code runs in the workflow whose job is to limit third-party code. See [architecture.md](architecture.md#why-are-third-party-actions-pinned-by-sha).

Check your work the same way CI will:

```sh
./.github/scripts/check-action-pins.sh            # full check, hits the GitHub API
./.github/scripts/check-action-pins.sh --no-api   # offline: shape and comment only
```

The `Pin check` workflow runs that script on every pull request. It fails if a ref is unpinned, if a pin has no version comment, or if a version comment disagrees with the commit it labels. To fix a red run, run `pinact run` and commit the result.

If you change the script itself, `./.github/scripts/check-action-pins.sh --self-test` runs it against [`.github/scripts/fixtures/pin-check/`](../.github/scripts/fixtures/pin-check) and asserts it still rejects what it is supposed to reject. CI runs it too, before the real check.

If you change [`review-context.sh`](../.github/scripts/review-context.sh) or the `Resolve review context` step in `code-review.yml`, run `./.github/scripts/test-review-context.sh`. It stubs `gh` with [`.github/scripts/fixtures/review-context/gh`](../.github/scripts/fixtures/review-context/gh), so it needs no token or network. The `Script tests` workflow runs it on every pull request. A bug in it reaches callers with the next release, and reaches those still loading scripts from `main` (v1, and v2 tags from before [ADR 0001](adr/0001-platform-scripts-come-from-the-workflow-commit.md)) as soon as it merges. Add a case for any behaviour you change.

If you change the `Resolve actor` step in `code-review.yml` (who may request a review), run `./.github/scripts/test-resolve-actor.sh`. It uses the same stub `gh`, and the `Script tests` workflow runs it on every pull request. The step decides which commenters get a review in every caller, so add a case for any behaviour you change.

If you change [`stage-static-output.sh`](../.github/scripts/stage-static-output.sh) or a step in `deploy-static.yml`, run `./.github/scripts/test-stage-static-output.sh`. It builds throwaway repositories with symlinks, dotfiles and odd file names, and runs the workflow's own steps against stubs for the Vercel CLI, `npm` and the Vercel API (plus one `github-script` step in `node`), so it needs no token or network. The `Script tests` workflow runs it on every pull request. The script decides what a repository publishes to Vercel, so add a case for any rule you change.

**Bumps are Dependabot's job, not yours.** Dependabot updates the SHA and its version comment together, weekly, so its PRs pass the gate unmodified.

One thing Dependabot can't do for you: it does not look inside `.github/actions/`. If you add a composite action there, it needs its own entry in `.github/dependabot.yml` or its pins freeze forever. You don't have to remember this — the `Composite actions have Dependabot coverage` job fails the PR and prints the block to paste. To check before pushing:

```sh
./.github/scripts/check-dependabot-coverage.sh
```

Background: [dependabot.md](dependabot.md#action-pins-in-this-repo).

## Deprecating something

1. Add a warning in the reusable when the deprecated path is used:

   ```yaml
   - if: inputs.old-input != ''
     run: echo "::warning::old-input is deprecated; use new-input instead"
   ```

2. Update the docs to mark it deprecated.
3. Leave it in place for at least one "cycle" (practically: a few months) so callers have time to migrate.
4. Remove in the next major version.

## Code review expectations

PRs to this repo should get:

- **At least one review** from another maintainer.
- **Explicit confirmation** that the change was tested (Option A above, ideally).
- **A clear commit message** once squashed. The squash message becomes the commit on `main`; keep it useful for `git log` / `git blame` spelunking later.

## Releasing

Releases are fully automated. To cut one:

1. Land your conventional-commit PRs on `main` as usual.
2. Release-please will (re)open a PR titled something like `chore(main): release 1.2.3`. Review the proposed CHANGELOG and version.
3. Merge the release PR. The `release-please.yml` workflow tags `v2.3.4`, creates the GitHub Release, and force-moves `v2` to the same commit.
4. Verify on the Tags page that `v2` now points at the new commit. Consumers on `@v2` pick it up automatically on their next run.

You don't tag manually. If something looks off in the release PR (wrong version, missing entries), check that the underlying commit messages used the right conventional-commit types.

## File structure conventions

- **Reusables** live in `.github/workflows/`. One file per reusable, named after what it does (`ci.yml`, `deploy.yml`, `release.yml`).
- **Composite actions** live in `.github/actions/<name>/action.yml`. Each action is a directory; GitHub requires `action.yml` (or `action.yaml`) at that path.
- **Examples** live in `examples/`. One per (trigger, action) pair, flat — no per-project-type grouping. See [architecture.md](architecture.md#why-atomic-caller-files-instead-of-templates-per-project-type) for the rationale.
- **Docs** live in `docs/`. Markdown files, cross-linked.
- **Never** put YAML with secrets, tokens, or project-specific paths in this repo. It's meant to be generic.

## When to say no

It's tempting to centralize every shared-ish bit of CI into this repo. Resist it. The repo stays useful only if:

- Every reusable is used by multiple repos.
- Every reusable is generic (no special-casing per repo).
- The scope is "CI + Vercel deploy + GitHub Packages release". Not "every GitHub Action we've ever wanted".

If someone wants to add a reusable that's only used in one place, push back: it belongs in that repo's own `.github/workflows/`, not here.
