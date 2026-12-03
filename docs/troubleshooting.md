# Troubleshooting

Common failure modes when using the centralized workflows, and how to fix them.

> **Dependabot PRs failing?** Most likely your caller still references `GH_PAT_TOKEN` or your repo declares it as a required secret. The current platform reusables use `GITHUB_TOKEN` instead — sync your caller from [examples/](../examples/) and you're done. See [dependabot.md](dependabot.md).

## CI or deploy doesn't trigger at all

**Symptoms:** you push and nothing happens in the Actions tab.

**Likely causes:**

- The caller file isn't in `.github/workflows/`. Must be that exact path.
- The file has a YAML syntax error. GitHub silently ignores invalid workflows. Check Actions → "All workflows" — broken files sometimes show up with a warning icon. You can also lint locally with `gh workflow view` or `yamllint`.
- The triggering event doesn't match. Each caller file declares specific triggers (`pull_request`, or `push: branches: [main]`, etc.). A push to a branch that's not in the list, or a PR event that doesn't fire (draft PRs on some configurations), won't trigger anything.
- Branch protection is blocking the run before it starts.

**Fix:** verify the file path and syntax, then check the event type matches `on:`.

## "Resource not accessible by integration" on checkout

**Symptoms:** a checkout step fails — either your own repo or a submodule.

**Cause:** the caller didn't grant `contents: read`, or the checkout needs to reach a private repo the built-in `GITHUB_TOKEN` can't see (in practice, a submodule that lives in a different private repo).

> The secondary checkout of `refokus-agency/platform` into `.platform/` is **not** a likely cause. `platform` is public, and the reusables check it out with the default `GITHUB_TOKEN` and no explicit `token:` — no PAT is involved anywhere in that step.

**Fix:**

- Confirm the caller's `permissions:` block grants `contents: read`. Sync the caller from [examples/](../examples/) if you're unsure.
- If you pass `submodules: true` and a submodule points at a different private repo, configure `CHECKOUT_TOKEN`. See [secrets.md → Submodules](secrets.md#submodules).
- If the failing step is the `.platform/` checkout specifically, confirm the `platform-ref` input points at a ref that actually exists.

## Preview deploy fails at "Start GitHub deployment"

**Symptoms:** the preview deploy job fails on its "Start GitHub deployment" step, before any Vercel step runs, with:

```
Could not start the GitHub deployment: Resource not accessible by integration. Preview deploys must be recorded as GitHub deployments: grant `deployments: write` in the calling workflow's `permissions:` block.
```

**Cause:** since v2, `deploy.yml` records every preview as a GitHub deployment, and the caller's `GITHUB_TOKEN` can't create one without `deployments: write`.

**Fix:** add `deployments: write` to the `permissions:` block of your `pr-preview.yml`, as in [examples/pr-preview.yml](../examples/pr-preview.yml). Stage and production deploys don't fail on this: they log a ``Grant `deployments: write` to record … deploys`` warning and deploy anyway.

## "401 Unauthorized" when installing from GitHub Packages

**Symptoms:** `pnpm install` / `npm ci` / `bun install` fails with `401` on a `@refokus-agency/*` package.

**Cause:** the caller didn't grant `packages: read`, so the `GITHUB_TOKEN` written into `.npmrc` can't read from GitHub Packages. Or the package lives outside `refokus-agency`.

**Fix:**

- Each reusable writes `.npmrc` before install, authenticating with the built-in `GITHUB_TOKEN` — not a PAT. Confirm the caller's `permissions:` block grants `packages: read`; every file in [examples/](../examples/) already does.
- If the package lives in a different org, `GITHUB_TOKEN` can't reach it at all. That needs a PAT with `read:packages` written by your own workflow — the platform reusables don't accept one for this.
- If you have a committed `.npmrc` in your repo, make sure it doesn't override the one written by the workflow. Remove the committed one, or use `.npmrc` only for scope config (`@refokus-agency:registry=...`) without auth — the workflow adds auth at CI time.

## Vercel deploy fails with "Project not found"

**Symptoms:** `vercel pull` or `vercel deploy` errors out saying the project doesn't exist.

**Cause:** `VERCEL_PROJECT_ID` isn't set, or is pointing at a project the `VERCEL_TOKEN` can't access.

**Fix:**

- Confirm `VERCEL_PROJECT_ID` is set as a **repo-level** secret (it's unique per project; shouldn't be at org level).
- Confirm `VERCEL_TOKEN` belongs to a user/team that has access to that Vercel project.
- Run `vercel projects ls --token=<your-token>` locally to sanity-check that the token can see the project.

## CI step is skipped when I expected it to run

**Symptoms:** no lint/test/build step in the logs even though you have the scripts.

**Cause:** the reusable checks for the script in `package.json` before running it. If the check returns false, the step is skipped.

**Fix:**

- Verify the script exists in `package.json`: `node -e "console.log(require('./package.json').scripts)"`.
- The check is case-sensitive. `"Lint"` won't match — must be `"lint"`.
- If you have a monorepo, the reusable only checks the root `package.json`. You may need to add a root-level script that delegates (e.g. `"lint": "pnpm -r lint"`).

## Package manager auto-detect picks the wrong one

**Symptoms:** reusable uses npm when you expected pnpm (or vice versa).

**Cause:** multiple lockfiles in the repo. Order of precedence: `pnpm-lock.yaml` → `bun.lockb` / `bun.lock` → `package-lock.json`. If you have both pnpm and npm lockfiles, pnpm wins.

**Fix:**

- Delete the stale lockfile from your repo.
- Or pass `package-manager: <pm>` explicitly in the caller to override.

## Setup fails with "Multiple versions of pnpm specified"

**Symptoms:** the `Setup pnpm` step fails with:

```
Error: Multiple versions of pnpm specified:
  - version 11 in the GitHub Action config with the key "version"
  - version pnpm@11.17.0 in the package.json with the key "packageManager"
```

**Cause:** the caller passes `pnpm-version` AND `package.json` pins `packageManager`, and the two strings differ. `pnpm/action-setup` compares them exactly, so a major-only `'11'` does not match `pnpm@11.17.0`. It never checks `devEngines.packageManager`: a pnpm declared only there raises no error, and the explicit `pnpm-version` silently wins instead.

**Fix:**

- Remove `pnpm-version` from the caller's `with:` block (recommended). The setup action then uses the version `package.json` declares, and the `Resolve pnpm version` step logs `source: packageManager`.
- Or pass the exact version `package.json` pins: `pnpm-version: '11.17.0'`. You then have two places to keep in sync.

## Static deploy refused: "Vercel Authentication does not protect all deployments"

**Symptoms:** a `deploy-static.yml` preview or production deploy fails at `Check the Vercel project` with:

```text
::error::Deploy refused: Vercel Authentication does not protect all deployments of this project (ssoProtection.deploymentType is '<value>', needs 'all'), so its content could be served to anyone with the URL. ...
```

**Cause:** the callers publish content from private client repositories, so every URL of the project, production domain included, must require a Vercel login. `<value>` is the project's current scope: `none` (Vercel Authentication is off), `preview` or `prod_deployment_urls_and_all_previews` (Standard Protection, the production domain is public), or `all_except_custom_domains`.

**Fix:** in the Vercel dashboard, open the project → **Settings** → **Deployment Protection**, turn **Vercel Authentication** on and set it to **All Deployments**, save, and re-run the job. Nothing was uploaded.

## Static deploy refused: "the Vercel project is connected to a Git repository"

**Symptoms:** `Check the Vercel project` fails with:

```text
::error::Deploy refused: the Vercel project is connected to a Git repository (github). Vercel's Git integration deploys the whole repository on every push, bypassing the folder allowlist. ...
```

**Cause:** a Git-connected project is also deployed by Vercel itself on every push, from the whole repository, so the folder allowlist protects nothing. If the project was connected while the repository held confidential folders, check its deployments list for builds Vercel made from Git and delete them.

**Fix:** in the Vercel dashboard, open the project → **Settings** → **Git** and click **Disconnect**, then re-run the job. Create new projects with the CLI (`vercel project add <name>`) so they are never connected.

## Static deploy refused: "could not read the Vercel project's settings"

**Symptoms:** `Check the Vercel project` fails with `could not read the Vercel project's settings (Vercel API HTTP <code>)` or `(the API answer is not a project)`.

**Cause and fix:** the check fails closed, so an unknown answer refuses the deploy. **401 or 403:** `VERCEL_TOKEN` can't read the project, or `VERCEL_ORG_ID` is not the team that owns it. **404:** `VERCEL_PROJECT_ID` or `VERCEL_ORG_ID` is wrong. **000 or 5xx:** Vercel was unreachable; re-run the job.

## Static preview refused: "the Vercel project has no READY production deployment"

**Symptoms:** a `deploy-static.yml` preview fails at `Check the Vercel project` with:

```text
::error::Preview refused: the Vercel project has no READY production deployment. Vercel makes a project's first deployment production, so this preview would go live on the production domain. Deploy production once from the default branch with the production caller (e.g. Actions -> Run workflow on main), then re-run this preview.
```

The same step says `could not check for a READY production deployment (Vercel API HTTP <code>)` or `could not read the Vercel API's list of production deployments` when it could not get an answer. It refuses then too, because an unknown answer is not a safe one.

**Cause:** Vercel promotes a project's first deployment to production even without `--prod`. A preview sent to a project that was never deployed to production would replace nothing and go live on `<project>.vercel.app`. That happened once, which is why the check exists. A production deployment that failed or is still building does not count: only a `READY` one does.

**Fix:**

- **No READY production deployment yet:** run the production caller once. With `main-production-static.yml`, that's Actions → Deploy Production → Run workflow on `main`. Then re-run the preview. If the listed folders have no files to publish yet, the production run ends green with "Nothing to publish yet" instead: merge the first content to the default branch, which deploys production, and previews work from then on.
- **HTTP 401 or 403:** `VERCEL_TOKEN` can't read the project's deployments, or `VERCEL_ORG_ID` is not the team that owns it. **404:** `VERCEL_PROJECT_ID` or `VERCEL_ORG_ID` is wrong. **000 or 5xx:** Vercel was unreachable. Re-run the job.

A related error comes after the deploy: `<url> was deployed as a preview but Vercel reports target 'production'`. The pre-check passed, but Vercel still made the deployment production, so it is live on the production domain. The job fails so this doesn't go unnoticed. Redeploy production from the default branch, or roll back in the Vercel dashboard. `Could not confirm that <url> is a preview` means the read-back itself failed. Check the deployment's target in the Vercel dashboard.

## Static deploy ends green with "Nothing to publish yet"

**Symptoms:** a `deploy-static.yml` preview or production run passes, but deploys nothing, with this notice at `Check the Vercel project` and the same line in the step summary:

```text
::notice::Nothing to publish yet: the listed folders have no files to publish and the Vercel project has no production deployment, so nothing was deployed. The first content merged to the default branch will deploy production.
```

**Cause:** every file in the listed folders is excluded (usually each folder holds only its own `README.md`) or the folders are empty, and the Vercel project has never been deployed to production. That is a new repository with no content yet, not an error. No GitHub deployment is recorded, the workflow has no `url` output and no PR comment is posted.

**Fix:** nothing to fix. Merge the first page to one of the listed folders on the default branch: that push deploys production, and previews work from then on. If you expected content to be published, check the `Stage allowlisted folders` log, which lists every excluded path with its reason.

## Static deploy fails: "No files to publish"

**Symptoms:** `Check the Vercel project` fails with `::error::No files to publish: every file in the listed folders is excluded ... and the Vercel project already has a READY production deployment.`, or with `Deploy refused: the listed folders have no files to publish, and the job could not check for a READY production deployment (Vercel API HTTP <code>)`. With a `platform-ref` older than this check, `Stage allowlisted folders` fails with `No files to publish in: <folders>` instead.

**Cause:** the listed folders have nothing to publish, and the project is already live (or the job could not confirm that it is not). Deploying an empty output would replace the live site with nothing, so the job refuses. A folder renamed or emptied by mistake, or `folders` listing the wrong ones, is the usual cause.

**Fix:** check the `Stage allowlisted folders` log for what was excluded, and fix the content or `folders`. On an API error: **401 or 403**, `VERCEL_TOKEN` can't read the project's deployments; **000 or 5xx**, Vercel was unreachable, re-run the job.

## Static production refused: "this run was triggered by pull_request"

**Symptoms:** `Check inputs and Vercel secrets` fails with `Production refused: this run was triggered by pull_request` (or `pull_request_target`).

**Cause:** `deploy-static.yml` never deploys production from a pull request: its head has not been reviewed or merged. A caller passes `environment: production` on a pull request trigger.

**Fix:** use `environment: preview` in the pull request caller (`pr-preview-static.yml`), and deploy production from `main-production-static.yml`, which runs on the default branch.

## Static production refused: "this run is on '<ref>', not the default branch"

**Symptoms:** `Check inputs and Vercel secrets` fails with `Production refused: this run is on 'refs/heads/<branch>', not the default branch ('main')`.

**Cause:** production only deploys runs on the repository's default branch, such as a push to it or a manual run on it, never a pull request. This run was on another branch or a tag, or the repository's default branch is not the one the caller triggers on.

A related message, `Production refused: the <event> event does not say which branch is the default one`, means the event's payload has no `repository.default_branch` (some events, such as `schedule`, may not), so the run cannot be confirmed to be on it and production is refused, fail closed. Trigger production with a push to the default branch or a manual run instead.

**Fix:** run the production caller on the default branch (Actions → Run workflow → pick the default branch). If the repository's default branch is not `main`, change `branches:` and the `if:` in `main-production-static.yml` to it.

## Static deploy fails: "VERCEL_PROJECT_ID must be a Vercel project id"

**Symptoms:** `Check inputs and Vercel secrets` fails with `VERCEL_PROJECT_ID must be a Vercel project id (prj_ followed by letters and digits, ...), not a project name`, or `Check the Vercel project` with `VERCEL_PROJECT_ID is not a Vercel project id (prj_...)`.

**Cause:** the secret holds a project name (or a malformed id). `deploy-static.yml` takes only the id: a name is resolved within the scope and could point at another project after a rename.

**Fix:** copy the id from the Vercel dashboard (project → **Settings** → **General** → **Project ID**, it starts with `prj_`) into the repository's `VERCEL_PROJECT_ID` secret.

## Static deploy fails: "is LIVE and NOT protected"

**Symptoms:** `Vercel deploy` fails after the upload with:

```text
::error::https://<deployment>.vercel.app is LIVE and NOT protected: a visitor without a Vercel login got HTTP 200, not a login wall. ...
```

**Cause:** after the deploy, the job requests the URL with no token and no redirects followed. A login wall answers `401` or redirects to `https://vercel.com/sso-api…` or `https://vercel.com/login…`. This time the site itself answered (a `2xx`, a redirect somewhere else, or a `404` twice, 5 s apart: one `404` is retried because a fresh alias can briefly answer it), so the content is public even though the project check passed: protection changed between the check and the deploy, or a bypass applies to this URL. The job wrote no `url` and no PR comment, and marked the GitHub deployment failed.

**Fix, now:** delete the deployment: Vercel dashboard → project → **Deployments** → that deployment → **Delete**. For production, also roll the production domain back to a protected deployment, or delete it too. Then check **Settings** → **Deployment Protection**: Vercel Authentication on **All Deployments**, and no protection bypass you did not set up. Re-run the job only after that.

## Static deploy fails: "Could not confirm that <url> is protected"

**Symptoms:** `Vercel deploy` fails after the upload with `Could not confirm that https://<deployment>.vercel.app is protected: after 3 tries a visitor without a Vercel login still got HTTP <code>` (or `no answer`), after `Protection check 1/3 ... retrying in 5 s.` lines.

**Cause:** three requests 5 s apart got an answer that proves nothing either way: no answer, `403`, `429` or a `5xx`. A `403` is not taken as protected because Vercel Firewall rules can send it for a public deployment. The deployment is live. The job wrote no `url` and no PR comment, and marked the GitHub deployment failed.

**Fix:** check it in Vercel before deleting anything. Open the URL in a private browser window. If it asks for a Vercel login, it is protected: re-run the job. If it shows content, delete the deployment (project → **Deployments** → that deployment → **Delete**) and set Vercel Authentication to **All Deployments**. If you have Firewall rules that block unknown visitors, that is the likely source of a `403`; the check still needs a `401` or the login redirect.

## Static production fails: "was deployed with --prod but Vercel reports target"

**Symptoms:** `Vercel deploy` fails with `<url> was deployed with --prod but Vercel reports target '<target>'`, or `Could not confirm that <url> is a production deployment (Vercel API HTTP <code>)`.

**Cause:** the read-back of the new deployment did not confirm it is production (`target: production`). The production domain may still serve the previous deployment.

**Fix:** check the project's production deployment in the Vercel dashboard. If the new one is not production, re-run the job; if it keeps happening, report it with the run log.

## Static deploy fails: "platform-ref must be main or a release tag"

**Symptoms:** `Check inputs and Vercel secrets` fails with `platform-ref must be main or a release tag such as v2, v2.3 or v2.3.0 (got: '<value>')`.

**Cause:** `platform-ref` picks the code that decides what a private repository publishes, so `deploy-static.yml` only accepts `main` or a release tag, never a branch or a commit SHA.

**Fix:** set `platform-ref` to the same ref as the `uses:` line (`v2` in the examples), or remove it to use `main`.

## Static deploy fails: "package-lock.json is missing at platform-ref"

**Symptoms:** `Install the Vercel CLI` fails with `.platform/.github/scripts/vercel-cli/package-lock.json is missing at platform-ref '<ref>'`.

**Cause:** `platform-ref` points at a release from before `deploy-static.yml` installed its CLI from a lockfile.

**Fix:** use a `platform-ref` that ships `deploy-static.yml`: the same ref as your `uses:` line, a later release tag, or `main`.

## Static deploy fails: "A path contains a control character"

**Symptoms:** `Stage allowlisted folders` fails with `A path contains a control character (newline, tab...): $'wireframes/page\nname.html'`, followed by `N path(s) contain a control character. Nothing was staged.`

**Cause:** a file or folder under a listed folder has a newline, tab or other control character in its name, usually from a copy-paste or a tool that saved the name as typed. Such a name cannot be listed one per line or published safely, so nothing is deployed. The name is shown quoted (`$'...'`), with `\n` for a newline and `\t` for a tab.

**Fix:** rename the file in the repository (`git mv`) to a name without control characters, push, and let the deploy run again.

## Deploys work on preview but fail on production

**Symptoms:** `deploy-preview` is green, `deploy-production` fails.

**Likely causes:**

- Missing production-only env vars in the Vercel project. Preview uses development/preview env; production needs production env. Check Vercel → Project → Settings → Environment Variables.
- The `vercel build --prod` step surfaces build errors that a non-prod build tolerates (e.g. stricter TypeScript with production-only `next.config.js`).

**Fix:** run `vercel pull --environment=production && vercel build --prod` locally with the project token and reproduce.

## Semantic-release doesn't publish

**Symptoms:** `release` job runs and exits successfully but no new version is published.

**Likely causes:**

- No commits on main since the last release that trigger a version bump. Semantic-release follows Conventional Commits — `fix:` bumps patch, `feat:` bumps minor, `BREAKING CHANGE:` bumps major. Other commit types (`chore:`, `docs:`, `test:`) don't release.
- `.releaserc` missing or misconfigured. Check `releases` output in logs.
- `publishConfig.registry` in `package.json` not pointing at GitHub Packages.

**Fix:**

- Push a commit that follows Conventional Commits.
- Verify `.releaserc` (or `release` key in `package.json`) exists and configures the GitHub Packages plugin.
- Check the logs — semantic-release is verbose about why it didn't release.

## Semantic-release fails with "GH013: Repository rule violations found"

**Symptoms:** the release job fails at the `prepare` step of `@semantic-release/git` with:

```
remote: error: GH013: Repository rule violations found for refs/heads/main.
- Changes must be made through a pull request.
```

**Cause:** `@semantic-release/git` tries to push the version-bump + CHANGELOG commit directly to `main`, but the branch is protected by a ruleset that requires PRs. The built-in `GITHUB_TOKEN` cannot bypass that ruleset.

**Fix:** configure a GitHub App with branch-protection bypass and pass its credentials to the release job. See [secrets.md → Release bypass with a GitHub App](secrets.md#release-bypass-with-a-github-app) for the full setup.

If you don't want to set up a GitHub App, two alternatives:

- Remove `@semantic-release/git` from the plugins list in `.releaserc.json`. The release still creates a tag, GitHub Release, and publishes the package — only the version-bump commit and CHANGELOG.md aren't pushed back to the repo.
- Switch to `release-please` (PR-based, no direct push to `main`). `platform` itself uses release-please for the same reason.

## Caching seems ineffective

**Symptoms:** every run re-downloads all dependencies.

**Likely causes:**

- Lockfile changed between runs (check `git log` on the lockfile).
- Cache key is per-lockfile-hash; changing the lockfile invalidates the cache. This is correct behavior.
- For bun, caching is handled internally by `oven-sh/setup-bun` and differs from pnpm/npm's `actions/setup-node` cache.

**Fix:** usually none needed. If the lockfile churns on every PR (e.g. Dependabot), cache misses are expected.

## The reusable works for me but not for another repo

**Symptoms:** identical caller files behave differently.

**Likely causes:**

- Missing secrets in the second repo. `secrets: inherit` silently passes nothing for secrets the caller doesn't have, and **every secret the reusables declare is `required: false`** — so there is no startup error to point at it. The step that needs the secret either skips or fails deeper in the log. Check secret availability first; see [secrets.md → Verifying secrets are available](secrets.md#verifying-secrets-are-available).
- Different `package.json` scripts between repos (one has `lint`, the other doesn't).
- Different lockfile (one uses pnpm, the other npm).

**Fix:** compare the two repos' `package.json`, lockfile, and secret availability. 90% of divergence is one of these three.

## Workflow run is using old reusable code

**Symptoms:** you fixed a bug in `platform`, the release-please PR was merged (so a new release exists), but callers on `@v2` are still hitting the old behavior. (Callers on `@v1` never get it: `v1` is frozen at `v1.12.1`; see [migration.md → Upgrading from v1 to v2](migration.md#upgrading-from-v1-to-v2).)

**Causes (in order of likelihood):**

1. The release-please PR was merged but no new release was actually cut yet. Check the [Actions tab](https://github.com/refokus-agency/platform/actions/workflows/release-please.yml) for the latest `Release Please` run and confirm a release was created.
2. `@v2` hasn't been force-moved yet. Run `git ls-remote origin refs/tags/v2` and compare the SHA against the latest release commit; they should match.
3. GitHub caches reusable workflow content briefly (seconds to a minute). Usually self-resolves.

**Fix:**

- Wait 1–2 minutes, then re-run.
- If it persists, try a `workflow_dispatch` manual trigger to force a fresh run.
- Verify the caller's `@v2` ref is actually pulling latest by checking the reusable's first step in the logs — the action URL includes a SHA.
- If the consumer needs a fix urgently and the release-please cycle is too slow, temporarily switch the caller to `@main` (or a specific commit SHA) until the next release lands.

## Code review finishes green but posts no comment

**Symptoms:** someone comments `@claude review`, the check goes green after several minutes, the run billed real money — and no review comment appeared on the pull request. Or one appeared, but it is generic prose with no inline comments, clearly not the output of the `code-review` plugin. Or the inline findings are there and the summary comment beside them is not.

**Start with what the run told you.** Since [#79](https://github.com/refokus-agency/platform/issues/79) the `Verify review outcome` step reads the transcript the action leaves behind and comments on the pull request itself when the review did not run, did not finish, or finished without saying anything — so complete silence is no longer one of the shapes this takes. Read that comment first and match it against the causes below.

If you need the turn-by-turn detail, set `show-full-output: true` on your caller and re-run. It defaults to `false` because tool results are unsanitized and a public run log outlives the pull request, so turn it on temporarily and on a private repo. Read the transcript looking for `permission_denied` — that is what finally settled [#76](https://github.com/refokus-agency/platform/issues/76) after two plausible-but-wrong fixes.

**Causes (in order of likelihood):**

1. **Your caller overrides `allowed-tools` with a value that predates [#76](https://github.com/refokus-agency/platform/issues/76)**, which omits `Skill`. The `prompt` default *is* a slash command and `Skill` is the tool that executes one; denied, the orchestrator improvises a review from the prompt's plain English instead. Tell-tale: not one `Task` call anywhere in the transcript.
2. **Your override omits `Task`.** The command is built from subagents — agents that triage the pull request, summarise the change, find issues and validate each finding — and none of them launch. Tell-tale: `modelUsage` carries a single model entry, when the command mandates two haiku triage agents before it reaches the diff.
3. **Your caller overrides `prompt` with the bare slash command.** That drops the eligibility-check override and restores both the one-review-per-pull-request dead end and the `trivial` stop.
4. **A stop condition legitimately fired** — the pull request is closed, or automated. Since [#76](https://github.com/refokus-agency/platform/issues/76) the `prompt` default requires the command to post a comment naming the condition before stopping, so *complete* silence is not this.
5. **The fan-out ran in the background and the run ended under it** — [#91](https://github.com/refokus-agency/platform/issues/91). The guard reports `fanout_ran=true summary_posted=false inline_posted=false`, and the transcript carries `"status": "async_launched"` per agent plus a `subagent_stats` block reading `started_in_background: N, completed: 0`. The orchestrator's closing message says it is waiting for completion notifications. Tell-tale: `subagent_stats.requested` is `unset`, not `foreground`. Fixed in the `prompt` default; a caller pinned to a tag older than that fix, or overriding `prompt`, still has it. A healthy run reads `requested: {foreground: N}`, `started_in_background: 0`, `completed: N` — see [34868917208](https://github.com/refokus-agency/meetmira-custom-code/actions/runs/34868917208).
6. **The review tried to comment and the call was refused.** The `Bash(gh pr comment:*)` rule matches by prefix and denies a command carrying a shell construct — a heredoc, `$(...)`, a `$VAR` in double quotes — so a summary body written that way never reaches the pull request. The guard counts a comment only when its call came back without an error, and it tracks the summary (`gh pr comment`) apart from the inline findings. With inline findings posted it reports `summary_posted=false inline_posted=true` and posts a "posted its findings but no summary" note; with nothing posted at all it posts the "ended without posting anything" note instead. Tell-tale: a `gh pr comment` `tool_use` whose `tool_result` has `"is_error": true`, often with `Contains simple_expansion`. The `prompt` default asks for a single-quoted `--body '...'`; an override that drops that instruction is the usual cause.
7. **Your caller overrides `prompt` and the review found something.** The summary-on-every-review rule lives in the `prompt` default, so an override without it gets the upstream behaviour: inline findings, and a summary only when there are none. The guard cannot tell that apart from a refused summary, so it posts the "posted its findings but no summary" note on every such review. Expected for an override; carry the summary paragraph of the default into it to stop the note.

**Fix:** drop the override and inherit the defaults — that is what they are for, and neither [examples/comment-code-review.yml](../examples/comment-code-review.yml) nor this repo's own caller overrides either input. If you genuinely need to override, copy the current default out of [.github/workflows/code-review.yml](../.github/workflows/code-review.yml) verbatim and add to it rather than writing one from scratch. Full argument in [architecture.md → Two input defaults that look redundant and are not](architecture.md#two-input-defaults-that-look-redundant-and-are-not).

## No telemetry comment appeared after a code review

**Symptoms:** the review ran and commented, but the separate **Run telemetry** comment — cost, turns, duration, per-agent context — is missing. Or it appeared with the aggregate line and no per-agent table.

**Start with the run log.** The telemetry step never fails the job, so it reports every one of its own dead ends as a `::notice::` instead. Open the `Report run telemetry` step and read it — the notice names the cause directly, and the list below just expands on what each one means.

**Causes:**

1. **The review was skipped by one of the four eligibility gates.** No run, no spend, no comment — by design. The gate that fired left its own `::notice::` in an earlier step.
2. **`::notice::… could not comment on pull request #N`** — your caller has not granted `pull-requests: write`. The review's own comment would have failed the same way; if that one landed and this one did not, check that the caller did not narrow permissions between them.
3. **`::notice::… no run transcript to report on`** — the action produced no `execution_file`. Usually the review never started (an auth failure, a cancelled run). The `Verify review outcome` step above will have more to say about it.
4. **`::notice::… the run transcript is not valid JSON`** — the run was killed while the action was still writing the transcript, or `claude-code-action` changed the file's format. If the run itself looks healthy, suspect the format: the script expects a single JSON array of `SDKMessage`, and the action pins its own moving CLI version.
5. **`::notice::… the reporting script is missing`** — the `Checkout platform repo` step failed, so `.platform/.github/scripts/` is not on disk. Transient GitHub failures do this; re-run the job.
6. **The comment has no per-agent table.** Either the run genuinely fanned out to nothing, or — the more likely one — the transcript carries `Task` calls but no itemised per-agent usage, and the table was dropped on purpose rather than rendered with the main agent standing alone. The notice says which. See [architecture.md → What the run reports about itself](architecture.md#what-the-run-reports-about-itself) for why all-or-nothing is the right behaviour there.

**Not a cause:** a red job. The step carries `continue-on-error: true` and the script cannot exit non-zero, so a missing telemetry comment never shows up as a failed check. If the job is red, something else made it red — read `Verify review outcome`.

## Code review shows `permission_denied` on a tool that IS in `allowed-tools`

**Symptoms:** the transcript denies a `Bash` call whose command clearly matches an allowlist entry — `gh pr diff ...` against `Bash(gh pr diff:*)`, say. The `decision_reason` is not about permission at all; it reads `Contains for_statement`, `Contains simple_expansion`, `Contains command_substitution` or similar.

**Cause:** a prefix rule matches the literal command, and the parser refuses any line carrying a shell construct that could smuggle a second command past the prefix — a loop, a `;`-chain, a redirection, a `$?` or `$(...)`. The tool was allowed; the *shape* was not. Three of the twenty denials in run [34868917208](https://github.com/refokus-agency/meetmira-custom-code/actions/runs/34868917208) were this, all on allowed tools.

**Fix:** nothing in this repo, and adding allowlist entries does not help. The model recovers on its own by reissuing the command plainly, at the cost of a turn. If you see it dominating a run, the lever is the `prompt` input — one command per call, no loops, no redirection, no `$?`.

**Not to be confused with** a denial whose reason is `This command requires approval` or a bare permission message. That one *is* the allowlist, and it is usually correct: `Write`, `Edit`, `git fetch`, `tar`, `node -e`, `python3 -c` and `rm` are all deliberately absent, because the checked-out pull request head is untrusted. Before widening the list, read [architecture.md → Two input defaults that look redundant and are not](architecture.md#two-input-defaults-that-look-redundant-and-are-not); a review that completed and posted findings while logging these denials is working as designed, not degraded.

## Code review warns "related pull requests lookup failed"

**Symptoms:** the `Resolve review context` step logs `::warning::[code-review] related pull requests lookup failed: stack` (or `siblings`, or `base chain`). The review still runs, but it may post a finding that another pull request in the stack already fixes. The prompt also gets a `Context not read:` block naming the failed lookups and what they left unchecked, for example `Context not read: the stack lookup.` followed by `Left unchecked: the rest of the stack this pull request belongs to, …`. The block asks the review to name it in the summary comment, so the failure shows up there too. A caller that overrides `prompt` gets the block as well; whether the summary mentions it depends on that prompt.

**Cause:** one of the three lookups behind the related pull requests block did not answer usably — a non-2xx response, a token without the permission it needs, or output that does not parse. The failed lookup contributes no entries and is named in the `Context not read:` block; the other two still list theirs. If every lookup fails, there is no related pull requests block, only the `Context not read:` block. Look at the `gh` error printed just above the warning:

1. **`stack` with a 403 or 404.** The stacks API is a public preview. A 404 means the endpoint is unavailable to this repository (no stack answers `200 []`, not 404); a 403 means the job's `GITHUB_TOKEN` may not read it. Nothing to fix in the caller — the review simply runs without stack context until the API is available. Until then every review's summary notes that the stack lookup failed: that is expected, not a new problem on each pull request.
2. **`siblings` or `base chain` with a 403.** Your caller narrowed `permissions:` below what listing pull requests needs. The documented caller grants `pull-requests: write`, which covers it — see [examples/comment-code-review.yml](../examples/comment-code-review.yml).
3. **Any lookup with a 5xx or a timeout.** A transient GitHub error. Comment the trigger phrase again.

A lookup can also answer successfully with pull requests that carry no usable number, which logs `related pull requests lookup returned a pull request without a usable number: stack` (or `siblings`, or `base chain`). The response shape changed — most likely the stacks preview API renamed a field. It counts as a failed lookup: it is named in the `Context not read:` block, and the entries it could read are still listed. Report it so that [`review-context.sh`](../.github/scripts/review-context.sh) can be updated.

A related warning, `related pull request #N has an unrecognised status and is not listed`, means a lookup answered but one pull request came back with a `state` other than `open` or `closed` — most likely the stacks preview API changed shape. That pull request is left out rather than labelled closed without merging; the rest of the block is unaffected. Report it so that the status mapping in [`review-context.sh`](../.github/scripts/review-context.sh) can be updated.

**Not a cause:** a missing block on a pull request with no stack, no open pull request sharing a non-default base, and no open pull request whose head is its base. That is the expected output, and it logs no warning and adds no `Context not read:` block. See [architecture.md → Verdicts, the summary and the review context](architecture.md#verdicts-the-summary-and-the-review-context).

## Code review warns "closing issues lookup failed"

**Symptoms:** the `Resolve review context` step logs `::warning::[code-review] closing issues lookup failed: closing issues` (or `epics`). The review still runs. With `closing issues`, the prompt has no closing issues block, only `Context not read: the closing issues lookup.`: the review does not check the acceptance criteria of the issues the pull request closes, nor whether its changes belong to other sub-issues of their epics. With `epics`, the closing issues are listed without their epics or candidate sub-issues, and `Context not read: the epic lookup.` says scope creep was not checked. Either block asks the review to name it in the summary comment.

**Cause:** the GraphQL query behind the block did not answer usably, or it counted more closing issues (`totalCount`) than it returned. Look at the `gh` error printed just above the warning:

1. **A 401 or 403, or `Resource not accessible by integration`.** Your caller narrowed `permissions:` below what reading issues needs. The documented caller grants `issues: write` and `pull-requests: write`, which cover it — see [examples/comment-code-review.yml](../examples/comment-code-review.yml).
2. **`epics` only.** An epic or a sub-issue list could not be read (an error, or a sub-issue list returned as `null` instead of a list), for example in a repository the job's token cannot see. The closing issues are still judged; only the scope check is missing, and the review is told not to label any change out of scope. If GitHub hides such an epic without an error, there is no warning at all and the closing issue is listed with no epic.
3. **A 5xx or a timeout.** A transient GitHub error. Comment the trigger phrase again.

A related warning, `closing issues lookup returned an entry that is not valid (<kind>)`, means one issue came back with a repository name, number or state the script does not accept. That entry is left out and the rest are still listed, but the omission is reported to the review: a closing issue left out adds `Context not read: the closing issues lookup.`, and an epic or sub-issue left out adds `Context not read: the epic lookup.`. If every closing issue is left out, the unread block replaces the listing, as for a failed lookup. Report it so that [`review-context.sh`](../.github/scripts/review-context.sh) can be updated.

**Not a cause:** no block on a pull request that closes no issue. That is the expected output, with no warning and no `Context not read:` block. On a stacked pull request (any base but the default branch) GitHub ignores `Closes #N` in the body, so the block is missing until the issue is linked by hand in the pull request's Development sidebar. See [architecture.md → Verdicts, the summary and the review context](architecture.md#verdicts-the-summary-and-the-review-context).

## Code review warns "the review context could not be built"

**Symptoms:** the `Resolve review context` step logs `::warning::[code-review] the review context could not be built (platform checkout: <outcome>); the review runs with the caller's prompt only and is asked to report it as context not read in the summary.` The review runs, but without the reviewed commit, related pull requests, closing issues and site blocks, so its summary does not name the commit, it may post a finding that another pull request already fixes, it does not check the closing issues' acceptance criteria or scope, and, when the repository sets `SITE_URL_TEMPLATE`, it is not pointed at the preview site. The step appends a fixed block after the caller's prompt — `Context not read: the review context.`, `Left unchecked: the reviewed commit, the related pull requests and the closing issues.` (with `and the preview site <URL>` at the end when the `Resolve preview site` step found one; the browser is then left off, because nothing tells the review which site to check) and the instruction to name it in the summary — followed by the same performance block as always, so the summary comment says it too (unless the prompt is blank, which passes through untouched). The block is appended to an overridden `prompt` as well; whether the summary then mentions it depends on that prompt.

**Cause:** the step could not run [`review-context.sh`](../.github/scripts/review-context.sh), so it fell back to the caller's prompt. The outcome in the message tells you which way:

1. **`platform checkout: failure`.** The `Checkout platform repo (for the context script)` step failed. Check that `platform-ref` names a ref that exists. A transient GitHub error clears when you comment the trigger phrase again.
2. **`platform checkout: success`.** The checkout worked but the script is missing at `platform-ref`, or it exited non-zero. A ref older than the script doesn't have it. Point `platform-ref` at a ref that does. If the script failed, its own error is printed just above the warning: report it, and run `./.github/scripts/test-review-context.sh` locally to reproduce.

## Code review stopped: "Code review not run" on a repository with `SITE_URL_TEMPLATE`

**Symptoms:** instead of a review, the pull request gets a comment that starts with **Code review not run**, the `Resolve preview site` step (for reason 8, `Install Playwright MCP`) logs `::error::[code-review] preview site: <reason>`, and the job is red. This only happens when the repository sets `SITE_URL_TEMPLATE`: with a site configured, a review without it would look complete and not be, so it does not run. The reason in the log is one of:

1. **`pending-timeout` — "the preview is still deploying".** The newest preview deployment for the head commit was still `queued`, `pending` or `in_progress` after 5 minutes. Wait for the `pr-preview` run to finish and comment the trigger phrase again.
2. **`missing` — "no preview deployment for this commit".** There is no `preview` deployment for the head commit. Either the `pr-preview` run has not started its deploy yet (comment again once it has), or it never will for this commit: `pr-preview.yml` deploys only after CI passes (`needs: ci`), so a pull request whose CI is still running or failed has no preview (fix CI, or wait for it, then comment again), `pr-preview` skips this pull request (Dependabot pull requests are skipped by design, see [dependabot.md](dependabot.md)), or the repository has no `pr-preview.yml` on v2, which records the deployment (see [migration.md → Upgrading from v1 to v2](migration.md#upgrading-from-v1-to-v2)). The same stop follows a 404 on the statuses of a deployment that was listed a moment earlier: it was deleted in the meantime. If the repository should not review a site, unset `SITE_URL_TEMPLATE`, or, when it comes from the organization, set a repository variable `SITE_URL_TEMPLATE` to `none`; a caller that passes the template through its `site-url-template` input sets that input to `none` instead (see [secrets.md → `SITE_URL_TEMPLATE`](secrets.md#site_url_template-for-the-preview-site-review)).
3. **`failed` — "the preview deploy failed".** The newest status is `failure`, `error` or `inactive`, or `success` without a URL. The comment links the deploy's log: fix the deploy, push, and comment again.
4. **`unreadable` — "the deployments could not be read".** The GitHub API answered 403 or 404 to the deployment list, or 403 to a deployment's statuses: `comment-code-review.yml` does not grant `deployments: read`. A rate-limited 403 is retried and ends as `error` instead, never here. Add it to its `permissions:` block, as in [examples/comment-code-review.yml](../examples/comment-code-review.yml).
5. **`invalid-template` — "`SITE_URL_TEMPLATE` is invalid".** The variable has no `{preview_url}` after the host (`https://{preview_url}` is rejected: the placeholder is a whole URL, so it goes in the path, query or fragment), does not start with `https://` and a host, or holds a character that is not a URL character (a space, a quote, a backtick). Fix it where it is set, the `SITE_URL_TEMPLATE` Actions variable or the caller's `site-url-template` input; see [secrets.md](secrets.md#site_url_template-for-the-preview-site-review).
6. **`invalid-url` — "the preview deployment URL is not a Vercel URL".** The deployment's `environment_url` is not `https://<name>.vercel.app`, so it is not opened. Check the URL in the Deployments page of the repository: something other than `deploy.yml` may be recording `preview` deployments.
7. **`error` — "the preview site could not be resolved".** An unexpected failure: a GitHub error other than 403 or 404 (or a rate limit) that lasted through three tries 5 seconds apart, an answer the script could not read, or `resolve-preview-site.sh` missing at `platform-ref` (a ref older than the script). The error is printed just above the `::error::` line. A transient GitHub error clears when you comment again; otherwise report it, and run `./.github/scripts/test-resolve-preview-site.sh` locally to reproduce.
8. **"the browser for the preview site could not be installed".** The preview was found, but the `Install Playwright MCP` step's `npm ci` failed, so the review would have had no browser for it. The npm error is in that step's log, just above the `::error::` line. A registry outage clears when you comment again; an error about the lockfile or a package that no longer resolves needs a fix to `.github/scripts/playwright-mcp/package-lock.json` at `platform-ref` — report it.

## Code review says the site could not be checked

**Symptoms:** a review on a repository with `SITE_URL_TEMPLATE` ran, but its summary says the site could not be checked, or the transcript shows no `mcp__playwright__` call.

**Cause:** the preview was resolved, but the browser did not work. In order of likelihood:

1. **The site is unreachable or asks for a password** (Vercel deployment protection, or a staging site behind a password). The review goes on without it and says so with the URL. Make the preview reachable without login, or accept that the site is not checked.
2. **The page loaded but not the pull request's code.** The summary says the preview deployment's assets did not load: the site's loader did not trust the preview origin, or Vercel protection blocked the script. Fix the loader's allowlist for `*.vercel.app`.
3. **The Playwright MCP or Chrome did not start.** The MCP installed but did not start, or could not launch `/usr/bin/google-chrome` (a failed install stops the review instead, see above). Look at the action's MCP server status in its own log. A runner image without Chrome or an `@playwright/mcp` bump that changed its flags are the usual causes; see [architecture.md](architecture.md#the-preview-site-and-the-performance-note) for what to check on a bump.
4. **The site block was dropped.** The `Resolve review context` step logs `::warning::[code-review] the preview site URL is not valid` or `::warning::[code-review] the vitals tag is not valid`, and the prompt has no `Site checked:` block, so the review runs without the browser. Either value comes from the `Resolve preview site` step and is checked again before it reaches the prompt. Neither should happen with an unchanged `platform-ref`; report it with the run log.

## Still stuck

- Re-read [architecture.md](architecture.md) to check whether you're fighting the design.
- Check the Actions tab for similar failures in other repos — the issue may be org-wide (expired token, Vercel outage, etc.).
- Ping `@taprile314`.
