---
id: "0001"
status: accepted
date: 2026-12-10
owners: [taprile314, beogip]
supersedes:
superseded_by:
---

# Platform's scripts come from the commit of the workflow the caller pinned

## Context

A reusable workflow in platform runs two sets of files: its own YAML, and the platform files it checks out into `.platform/` at run time (the `setup` composite action, the scripts and the Vercel CLI lockfile).

The caller picks the version of the YAML with `uses: ...@v2.3.0`. The `.platform/` checkout did not follow it: it used the `platform-ref` input, which defaulted to `main`. The reusable could not default to its own version, because inside a reusable the `github` context describes the caller, not the reusable.

So a caller pinned to `@v2.3.0` ran the v2.3.0 YAML with `main`'s scripts, and a script bug merged to `main` reached every caller without a release.

GitHub now exposes `job.workflow_repository` and `job.workflow_sha`. Inside a reusable, they name the repository and the commit that the caller's `uses:` resolved to. Using them was proposed in [#60](https://github.com/refokus-agency/platform/issues/60#issuecomment-5667718880), and a spike confirmed they name that commit for `@tag`, `@sha`, `@branch` and local-path callers ([spike results](https://github.com/refokus-agency/platform/issues/162#issuecomment-7563810067)).

## Considered Options

- Keep `platform-ref`, defaulting to `main`
- Keep `platform-ref`, defaulting to the major tag (`v2`)
- Keep `platform-ref`, and require callers to set it to their `uses:` ref
- Read the commit from the OIDC `job_workflow_sha` claim ([#155](https://github.com/refokus-agency/platform/issues/155))
- Check out `job.workflow_sha`, and keep `platform-ref` as a working override
- Check out `job.workflow_sha` always, and ignore `platform-ref` with a warning until v3 removes it

## Decision Outcome

Chosen option: "Check out `job.workflow_sha` always, and ignore `platform-ref` with a warning until v3 removes it", because it is the only option where the YAML, the composite action and the scripts can never come from different commits, and it needs nothing from callers.

- Keeping the `main` default keeps the bug. Requiring callers to match the two refs is what the examples and our internal tooling did; it breaks on every Dependabot bump of `uses:`, which does not touch `platform-ref`.
- A major-tag default still drifts within the major: a caller pinned to an exact v2 release would get the scripts of the latest v2 release, and a branch still could not be tested end to end.
- The OIDC claim needs `id-token: write` from every caller and a step to decode the token. The `job` context needs neither.
- Every use of an override is covered without it. To test a platform branch, a throwaway caller points `uses:` at the branch, and the YAML and the scripts both come from it. To roll back a script, `uses:` pins an earlier release that has this change. Running one release's YAML with another commit's scripts is the bug this removes.

Every `.platform/` checkout (`ci.yml`, `deploy.yml`, `deploy-static.yml`, `release.yml`, and both sparse checkouts in `code-review.yml`) uses `repository: ${{ job.workflow_repository }}` and `ref: ${{ job.workflow_sha }}`, with `persist-credentials: false` and no fallback. In v2, `platform-ref` stays declared with default `''`, so a caller that passes it still starts: GitHub fails a call that passes an input the reusable does not declare. The first step of each reusable logs a warning when it is set, and nothing else reads it. v3 removes the input. `code-review.yml` keeps `continue-on-error` on its context checkout, and the fallbacks behind it, which still cover a transient checkout failure.

**It ships as `fix:`, an exception to the rule in `CLAUDE.md` and [contributing.md → Breaking changes](../contributing.md#breaking-changes)** that changing an input default's behavior needs `feat!:`. No caller fails: the input is still declared, and a caller that passes it gets a warning, not an error. A caller whose `platform-ref` matched its `uses:` ref gets the same files as before. A caller that left it out gets the files of the release it pinned instead of `main`'s, which is what the pin promised. Only a caller whose two refs had drifted apart sees different files, and that drift is the bug. A major would also strand every caller of all five reusables on the last v2 release until each one re-pins, the same cost weighed in [architecture.md → On versioning](../architecture.md#on-versioning). No caller in the org pins `platform-ref: main` on purpose: every caller that passes it meant to match its `uses:` ref. Removing the input is the breaking part, and it waits for v3.

**`deploy-static.yml` no longer refuses a `platform-ref` that is not `main` or a release tag.** The check existed because the input let a caller choose where the publishing rules came from. The rules now come from the same commit as the workflow the caller chose, so they are trusted exactly as much as the workflow. The check would also have rejected the new `''` default. The guards for a `platform-ref` older than the workflow go with it, since the YAML and the scripts can no longer differ.

### Consequences

- Good, because from the first release with this change, a release pin means that release for everything the job runs, and pinning an earlier such release rolls the scripts back too. A script fix reaches callers on such releases only through a release. Tags cut before it are unchanged: v1.x, and v2.0.0 to v2.3.0 without `platform-ref`, still load their scripts from `main`.
- Good, because a platform branch can be tested end to end, `deploy-static.yml` included, from a throwaway caller at `@my-branch`.
- Good, because Dependabot bumps of `uses:` merge without a fix-up commit once callers drop `platform-ref`, and the examples no longer carry it.
- Good, because the guards and the troubleshooting entries that existed only for a mismatched `platform-ref` are gone.
- Bad, because `main` still has callers that load scripts from it: v1, and v2 tags from before this change that do not set `platform-ref`. A script on `main` must keep working for them until they re-pin, and `record-github-deployment.cjs` stays until v1 support ends ([#144](https://github.com/refokus-agency/platform/issues/144)).
- Bad, because a caller that sets `platform-ref` gets a warning on every run until it removes the input, and v3 makes that removal mandatory.
- Bad, because `job.workflow_*` does not exist on GitHub Enterprise Server. We don't use it.
