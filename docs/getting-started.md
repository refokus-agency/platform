# Getting started

This guide walks through setting up a **new repo** with the centralized CI/CD. If you're moving an existing repo with its own workflows, read the [migration guide](migration.md) instead.

## Prerequisites

Before you start, make sure:

- Your repo lives in the `refokus-agency` organization. This is what makes the `secrets: inherit` line in every example safe to copy as-is — `inherit` forwards your whole secret set to the reusable. Calling from another org? Use an explicit secrets map instead: see [secrets.md](secrets.md#calling-from-outside-refokus-agency).
- The required secrets are available to the repo (see [secrets](secrets.md)).
- Your `package.json` has the scripts you want CI to run (`lint`, `typecheck`, `test`, `build` — all optional).
- For Vercel-deployed projects: a Vercel project exists and `VERCEL_PROJECT_ID` is set at the repo level.

## 1. Figure out which workflows you need

The workflows in [`examples/`](../examples/) are **atomic**: each file handles one trigger (PR, push to main, push to production) and one action. Pick the ones that match the triggers your repo cares about.

| File | Trigger | What it runs |
|---|---|---|
| `pr-ci.yml` | PR | CI only |
| `pr-preview.yml` | PR | CI + preview deploy |
| `main-stage.yml` | push to `main` | CI + stage deploy |
| `main-production.yml` | push to `main` | CI + production deploy |
| `production-deploy.yml` | push to `production` | CI + production deploy |
| `main-release.yml` | push to `main` | CI + semantic-release |
| `pr-preview-static.yml` | PR | preview deploy of allowlisted static folders |
| `main-production-static.yml` | push to `main` | production deploy of allowlisted static folders |

Common combinations:

| Shape | Files |
|---|---|
| Library (release on main) | `pr-ci.yml` + `main-release.yml` |
| Vercel 2-env (preview on PR, prod on main) | `pr-preview.yml` + `main-production.yml` |
| Vercel 3-env (preview on PR, stage on main, prod on production branch) | `pr-preview.yml` + `main-stage.yml` + `production-deploy.yml` |
| Static folders, no Node project (e.g. a Brand Brain) | `pr-preview-static.yml` + `main-production-static.yml`, with `folders:` set to what you publish. The Vercel project must have Vercel Authentication on **All Deployments** and must not be connected to Git, or every deploy is refused; production only deploys from the default branch. Only each folder's own top-level `README.md` is left out (`README.txt` and the like are published), and the site root `/` returns 404, so share page paths. See [architecture.md](architecture.md#reusable-workflow-deploy-staticyml) |

If your repo has a shape not listed, combine the atomic files that match your triggers. The reusables work fine in any valid combo.

## 2. Copy the files into your repo

Keep their filenames — the naming convention is shared across Refokus repos so anyone browsing any `.github/workflows/` folder recognizes the pattern.

```bash
# Example for a 3-env Vercel service
mkdir -p .github/workflows
BASE=https://raw.githubusercontent.com/refokus-agency/platform/main/examples
curl -o .github/workflows/pr-preview.yml $BASE/pr-preview.yml
curl -o .github/workflows/main-stage.yml $BASE/main-stage.yml
curl -o .github/workflows/production-deploy.yml $BASE/production-deploy.yml
```

## 3. Adapt the callers (if needed)

The examples work out of the box. Tweak only if you need to:

- **Override the package manager.** Auto-detect works 99% of the time. If your repo has a weird lockfile state, pass it explicitly:

  ```yaml
  ci:
    uses: refokus-agency/platform/.github/workflows/ci.yml@v2
    with:
      package-manager: bun
    secrets: inherit
  ```

- **Change the Node version.** Default is `24`. Override per-job:

  ```yaml
  with:
    node-version: '22'
  ```

- **Change the pnpm or bun version.** `ci.yml`, `deploy.yml` and `release.yml` accept `pnpm-version` and `bun-version`. You usually don't need `pnpm-version`: left empty, the version comes from `package.json` (`devEngines.packageManager` or `packageManager`), with pnpm `10` as the fallback when `package.json` declares none. If you do set it, it must match `packageManager` exactly, or setup fails with "Multiple versions of pnpm specified" (see [troubleshooting](troubleshooting.md#setup-fails-with-multiple-versions-of-pnpm-specified)). That check covers `packageManager` only: if pnpm is declared only in `devEngines.packageManager`, a set `pnpm-version` wins with no error, so leave it empty. `bun-version` defaults to `latest`.

  ```yaml
  with:
    pnpm-version: '11.17.0' # must equal packageManager: pnpm@11.17.0, if set
    bun-version: '1.2.0'
  ```

- **Skip a CI step.** If your repo doesn't have a `lint` script (or doesn't want it run), it'll be skipped automatically. But you can also disable it explicitly:

  ```yaml
  with:
    run-lint: false
  ```

- **Allow install scripts.** By default the composite action passes `--ignore-scripts` to pnpm/npm/bun, which disables `postinstall` / `prepare` / similar lifecycle scripts during `install`. This is a security precaution against supply-chain attacks. If your repo legitimately needs those scripts to run (native modules like `sharp` or `bcrypt`, binary downloaders like `puppeteer`), opt out explicitly:

  ```yaml
  with:
    unsafe-install-scripts: true
  ```

  The name signals the risk — enabling this re-opens a path for compromised dependencies to exfiltrate secrets. See [dependabot.md](dependabot.md) for details.

### Optional test summary

Have your test script emit a Jest or Vitest JSON report (for example, `vitest run --reporter=default --reporter=json --outputFile=results.json`). Set `test-report: results.json` under the CI caller’s `with`. The pinned Throng action reads the report locally, writes totals, duration and up to eight failures to the job summary, and leaves the test exit status intact. Limit reports to 16 MiB. Omit the input to skip the step.

For trusted same-repository PRs you can also set `test-summary-comment: true` and grant the caller `pull-requests: write`. One comment updates on reruns. Keep secrets out of test output. Forks, Dependabot, non-PR events and read-only callers retain the job summary. Avoid granting write access to untrusted tests.

## 4. Verify secrets

Your repo needs these secrets available (via org inheritance or repo-level):

| Secret | Needed by | Expected level |
|---|---|---|
| `GITHUB_TOKEN` | all workflows | **automatic** (built-in) |
| `VERCEL_TOKEN` | `deploy.yml`, `deploy-static.yml` | org |
| `VERCEL_ORG_ID` | `deploy.yml`, `deploy-static.yml` | org |
| `VERCEL_PROJECT_ID` | `deploy.yml`, `deploy-static.yml` | **repo** (each project has its own) |

`GITHUB_TOKEN` is generated automatically — no setup needed. The reusables consume it for cloning the public `refokus-agency/platform` and authing GitHub Packages installs (using the `permissions: contents: read, packages: read` declared in the example callers). `pr-preview.yml` additionally declares `pull-requests: write` so `deploy.yml` can post the preview URL as a PR comment, and `deployments: write` so it can record the preview as a GitHub deployment. The preview deploy fails without `deployments: write`; the stage and production callers declare it too, but there it is optional (a missing grant only logs a warning). See [architecture.md → `deploy.yml`](architecture.md#reusable-workflow-deployyml).

Check the Vercel secrets under **Settings → Secrets and variables → Actions** in the repo. Anything inherited from the org will show up under "Organization secrets".

See [secrets.md](secrets.md) for how to create them.

## 5. Open a PR and verify

```bash
git checkout -b test-ci
git commit --allow-empty -m "test: trigger CI"
git push -u origin test-ci
gh pr create --fill
```

In the PR checks:

1. Each workflow you added that triggers on `pull_request` appears.
2. The CI job passes (or fails with an actionable error).
3. If you included `pr-preview.yml`, the preview deploy runs and produces a URL.

For on-push flows (stage, production, release), merge the PR or push to the corresponding branch and watch the Actions tab.

If something breaks, check [troubleshooting.md](troubleshooting.md).

## 6. (Recommended) Require the CI check on `main`

Adding `pr-ci.yml` makes the check run on every PR, but by default GitHub still lets anyone merge with that check red — or without waiting for it at all. To actually block merges on a failing check, add a branch protection rule (or ruleset) on `main` requiring it:

```bash
gh api repos/<org>/<repo>/branches/main/protection \
  --method PUT \
  --input - <<'EOF'
{
  "required_status_checks": { "strict": true, "checks": [{ "context": "ci" }] },
  "enforce_admins": false,
  "required_pull_request_reviews": null,
  "restrictions": null
}
EOF
```

Or via the UI: **Settings → Branches → Add branch protection rule** for `main`, enable "Require status checks to pass before merging", and select the `ci` check (it only shows up as selectable after it has run at least once on the repo).

Without this, the CI added in step 2 is purely informational — every repo that copies these workflows should turn it into an actual merge gate.

## 7. (Optional) Verify Dependabot flow

Dependabot PRs run CI exactly like human PRs in this setup — no special handling required. If you want to confirm the flow on a fresh repo:

1. Wait for or force a Dependabot PR (`@dependabot recreate` or `@dependabot rebase` on an existing one).
2. Confirm the auto-triggered `ci` check runs and turns green.
3. If you used `pr-preview.yml`, confirm `deploy-preview` shows as "skipped" for Dependabot PRs (the example caller has `if: github.actor != 'dependabot[bot]'` on that job — Vercel secrets aren't accessible to Dependabot, so we skip the deploy and let CI carry the green check).

See [dependabot.md](dependabot.md) for the full rationale.

## What happens under the hood

When a trigger fires:

1. The matching workflow file in your repo runs.
2. It calls the reusable(s) in `refokus-agency/platform`.
3. Each reusable checks out your repo, sets up Node + package manager, runs its steps, and exits.
4. Your repo never has to know how lint/test/deploy actually work — it just declares "on this trigger, run these reusables".

See [architecture.md](architecture.md) for the full design.
