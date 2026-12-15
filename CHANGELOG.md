# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Releases on or after `v1.1.0` are managed by [release-please](https://github.com/googleapis/release-please-action) — the changelog below those entries is generated from conventional commits. The pre-`v1.1.0` history is preserved manually.

## [2.3.1](https://github.com/refokus-agency/platform/compare/v2.3.0...v2.3.1) (2026-12-15)


### Bug Fixes

* check out platform at the caller's pinned commit ([#163](https://github.com/refokus-agency/platform/issues/163)) ([d8d2b12](https://github.com/refokus-agency/platform/commit/d8d2b12f5bdd8c8a7a00634e0afc32c700ef5d8f)), closes [#162](https://github.com/refokus-agency/platform/issues/162)

## [2.3.0](https://github.com/refokus-agency/platform/compare/v2.2.0...v2.3.0) (2026-12-03)


### Features

* **deploy-static:** end green when a new repository has nothing to publish yet ([#160](https://github.com/refokus-agency/platform/issues/160)) ([032625c](https://github.com/refokus-agency/platform/commit/032625c941052b97b890a09f2d3d5069dcdb4632))

## [2.2.0](https://github.com/refokus-agency/platform/compare/v2.1.0...v2.2.0) (2026-12-03)


### Features

* add deploy-static reusable for allowlisted static Vercel deploys ([#152](https://github.com/refokus-agency/platform/issues/152)) ([6f8d63f](https://github.com/refokus-agency/platform/commit/6f8d63f4e6f861525eb10ac4712e4cb33e095f0f))

## [2.1.0](https://github.com/refokus-agency/platform/compare/v2.0.0...v2.1.0) (2026-11-26)


### Features

* **code-review:** default the review to Opus 5.5 and drop opus-model ([#147](https://github.com/refokus-agency/platform/issues/147)) ([042d99f](https://github.com/refokus-agency/platform/commit/042d99f9d16868686cbde03bec6ddcd9e0e4725a))

## [2.0.0](https://github.com/refokus-agency/platform/compare/v1.12.1...v2.0.0) (2026-11-20)


### ⚠ BREAKING CHANGES

* **code-review:** deploy.yml requires `deployments: write` from preview callers, and code-review.yml requires `deployments: read` when SITE_URL_TEMPLATE is set. See docs/migration.md, "Upgrading from v1 to v2".

### Features

* **code-review:** give the review PR context and require evidence for findings ([#137](https://github.com/refokus-agency/platform/issues/137)) ([b831170](https://github.com/refokus-agency/platform/commit/b831170eab6da4effdadb444c5ac45f5a1bb8321)), closes [#117](https://github.com/refokus-agency/platform/issues/117) [#120](https://github.com/refokus-agency/platform/issues/120) [#121](https://github.com/refokus-agency/platform/issues/121) [#122](https://github.com/refokus-agency/platform/issues/122)


### Bug Fixes

* **code-review:** check the commenter's real permission instead of author_association ([#143](https://github.com/refokus-agency/platform/issues/143)) ([997b3ab](https://github.com/refokus-agency/platform/commit/997b3aba214d11fb6432e308fa50a350f2e637a4))

## [1.12.1](https://github.com/refokus-agency/platform/compare/v1.12.0...v1.12.1) (2026-10-07)


### Bug Fixes

* **workflows:** forward pnpm-version and resolve it from package.json ([#108](https://github.com/refokus-agency/platform/issues/108)) ([#109](https://github.com/refokus-agency/platform/issues/109)) ([55d7b8c](https://github.com/refokus-agency/platform/commit/55d7b8c1d2c53f9b99430cb078cc508a4792c9ff))

## [1.12.0](https://github.com/refokus-agency/platform/compare/v1.11.0...v1.12.0) (2026-09-18)


### Features

* **workflows:** pin third-party actions by commit SHA in secrets-bearing jobs ([#98](https://github.com/refokus-agency/platform/issues/98)) ([caf20e5](https://github.com/refokus-agency/platform/commit/caf20e5cc848446802a25b5623e9683f4493f22f))

## [1.11.0](https://github.com/refokus-agency/platform/compare/v1.10.3...v1.11.0) (2026-09-15)


### Features

* report agent run telemetry in code-review comment ([#94](https://github.com/refokus-agency/platform/issues/94)) ([#95](https://github.com/refokus-agency/platform/issues/95)) ([3b0dde0](https://github.com/refokus-agency/platform/commit/3b0dde0084d9d88b9d8f95d324b71d299a81e888))


### Bug Fixes

* **code-review:** reusable owns review serialization ([#97](https://github.com/refokus-agency/platform/issues/97)) ([df02d4f](https://github.com/refokus-agency/platform/commit/df02d4ffdf6a6a7325ba748c409d722b5af921ab))

## [1.10.3](https://github.com/refokus-agency/platform/compare/v1.10.2...v1.10.3) (2026-09-14)


### Bug Fixes

* **code-review:** require the review fan-out to run in the foreground ([#92](https://github.com/refokus-agency/platform/issues/92)) ([019a09c](https://github.com/refokus-agency/platform/commit/019a09cacc7a97a4ce49fe3b1ec676d2d6f7a0fe))

## [1.10.2](https://github.com/refokus-agency/platform/compare/v1.10.1...v1.10.2) (2026-09-11)


### Bug Fixes

* **code-review:** report runs that end silently ([#81](https://github.com/refokus-agency/platform/issues/81)) ([46f12e8](https://github.com/refokus-agency/platform/commit/46f12e8704a9ebdc059eb7af7807fb9d5c5880a8))

## [1.10.1](https://github.com/refokus-agency/platform/compare/v1.10.0...v1.10.1) (2026-09-11)


### Bug Fixes

* let code-review run at its own defaults ([121b6a6](https://github.com/refokus-agency/platform/commit/121b6a694b6a08f6b7e25772c272f725b8ea83a1))
* let code-review run at its own defaults ([#76](https://github.com/refokus-agency/platform/issues/76)) ([40dd0d0](https://github.com/refokus-agency/platform/commit/40dd0d09cf3b64c869d4ab7f39c6ef5406655d4d))

## [1.10.0](https://github.com/refokus-agency/platform/compare/v1.9.1...v1.10.0) (2026-09-09)


### Features

* keep the review off Opus and stop comments cancelling it ([083e8c2](https://github.com/refokus-agency/platform/commit/083e8c251cf9122294c4689a7d2b4d34e5909812))
* trigger code review by `[@claude](https://github.com/claude) review` comment only ([35e4c75](https://github.com/refokus-agency/platform/commit/35e4c75973096acab4388d53e7e7e8885c1236a1))
* trigger code review by `[@claude](https://github.com/claude) review` comment only ([d04e951](https://github.com/refokus-agency/platform/commit/d04e9512ba321495a15523e8b9a248c0d601bb5e))

## [1.9.1](https://github.com/refokus-agency/platform/compare/v1.9.0...v1.9.1) (2026-09-09)


### Bug Fixes

* unstarve the code review and stop gating it on a prior comment ([c421970](https://github.com/refokus-agency/platform/commit/c421970d73f9f5bee09b1bc8f425bf4a8591dfa6))
* unstarve the code review and stop gating it on a prior comment ([405f53f](https://github.com/refokus-agency/platform/commit/405f53f30125ff16bcffeddd5c7d85c5a8d8e0e5))

## [1.9.0](https://github.com/refokus-agency/platform/compare/v1.8.1...v1.9.0) (2026-09-08)


### Features

* add reusable code-review workflow backed by claude-code-action ([3b404e1](https://github.com/refokus-agency/platform/commit/3b404e19d19bf033c27e3504754c1fb2ef526de2))
* default federation inputs to caller org variables ([8c2adb0](https://github.com/refokus-agency/platform/commit/8c2adb0f0f3f4910773a204105402eb25fa18a72))


### Bug Fixes

* name the code-review job for its action, not its workflow ([acd5d46](https://github.com/refokus-agency/platform/commit/acd5d46bee67029596d8000649812e47c073ad6b))
* skip code review on bot-authored pull requests ([0bc2fc8](https://github.com/refokus-agency/platform/commit/0bc2fc8da943899994641ed5433c8184acbc1671))
* skip code review on bot-authored pull requests ([4b87d25](https://github.com/refokus-agency/platform/commit/4b87d25e867226c90f968f3de0f8069e565805a2))

## [1.8.1](https://github.com/refokus-agency/platform/compare/v1.8.0...v1.8.1) (2026-07-20)


### Bug Fixes

* **deploy:** rename record-github-deployment script to .cjs ([e2f24a3](https://github.com/refokus-agency/platform/commit/e2f24a39d799b7acd622c0ab9d0790977f29cb37))
* **deploy:** use supported github-script script input instead of script-path ([e58ea6c](https://github.com/refokus-agency/platform/commit/e58ea6cba7c8a79294d7286afae907bb73edf387))
* **deploy:** use supported github-script script input instead of script-path ([1f6c83c](https://github.com/refokus-agency/platform/commit/1f6c83c3f9b917528d654247c9167e70c70f169c)), closes [#56](https://github.com/refokus-agency/platform/issues/56)

## [1.8.0](https://github.com/refokus-agency/platform/compare/v1.7.1...v1.8.0) (2026-07-16)


### Features

* **deploy:** record GitHub deployment status for stage/production ([82ae53b](https://github.com/refokus-agency/platform/commit/82ae53b62a29b6f48933e8ba5929bfed646e597d))

## [1.7.1](https://github.com/refokus-agency/platform/compare/v1.7.0...v1.7.1) (2026-07-16)


### Bug Fixes

* ship semantic-release v25 default for OIDC npm publishing ([1ef9997](https://github.com/refokus-agency/platform/commit/1ef9997a3a7857a99246d023269dc9aab8fe1639))
* ship semantic-release v25 default for OIDC npm publishing ([bf9a300](https://github.com/refokus-agency/platform/commit/bf9a300f964318c09e066401c2c4644ae7cb5f65))

## [1.7.0](https://github.com/refokus-agency/platform/compare/v1.6.0...v1.7.0) (2026-07-16)


### Features

* support git submodules in ci.yml and deploy.yml ([b569ebe](https://github.com/refokus-agency/platform/commit/b569ebe1da414b71809202f30c4a48e2b78d8388))
* support git submodules in ci.yml and deploy.yml ([506ecf7](https://github.com/refokus-agency/platform/commit/506ecf764c0284c1c8e1b5a84a39fce5d2b9874d))

## [1.6.0](https://github.com/refokus-agency/platform/compare/v1.5.0...v1.6.0) (2026-07-02)


### Features

* **deploy:** comment preview URL on PR ([b4bf28d](https://github.com/refokus-agency/platform/commit/b4bf28dee83cfa859174599a691cd91c132f0e3e))
* **deploy:** comment preview URL on PR ([c366920](https://github.com/refokus-agency/platform/commit/c366920612e478ebd5b32e1518e0728aa3ed2b4e))

## [1.5.0](https://github.com/refokus-agency/platform/compare/v1.4.0...v1.5.0) (2026-06-30)


### Features

* add transferred input to deploy.yml reusable ([b5cbe85](https://github.com/refokus-agency/platform/commit/b5cbe8504cb5fc6351e06b50f792cea1834e5042))
* add transferred input to deploy.yml reusable ([#21](https://github.com/refokus-agency/platform/issues/21)) ([7c8ca8b](https://github.com/refokus-agency/platform/commit/7c8ca8bceede6e18b16b89276cfb24841228703d))

## [1.4.0](https://github.com/refokus-agency/platform/compare/v1.3.1...v1.4.0) (2026-06-24)


### Features

* add release workflow variant for public npm via OIDC Trusted Publishing ([a15f725](https://github.com/refokus-agency/platform/commit/a15f725840eedab92fba909e49c7eedcaa5d9ce9))
* add release workflow variant for public npm via OIDC Trusted Publishing ([#30](https://github.com/refokus-agency/platform/issues/30)) ([549042d](https://github.com/refokus-agency/platform/commit/549042d2058ac0987b1a445b76335026014c35bb))

## [1.3.1](https://github.com/refokus-agency/platform/compare/v1.3.0...v1.3.1) (2026-06-01)


### Reverts

* **ci:** drop GitHub App token for private package reads ([04d2a4d](https://github.com/refokus-agency/platform/commit/04d2a4dddad44b641c36a2b45589c279639cd00e))
* **ci:** drop GitHub App token for private package reads ([babdd38](https://github.com/refokus-agency/platform/commit/babdd381473329c2a042f60e9075b0c951788e6e))

## [1.3.0](https://github.com/refokus-agency/platform/compare/v1.2.1...v1.3.0) (2026-06-01)


### Features

* **ci:** mint Package Consumer App token to read private packages ([e8df169](https://github.com/refokus-agency/platform/commit/e8df169757760f42981b6133c52078ae20b6f94d))
* **ci:** mint Package Consumer App token to read private packages ([bfb0758](https://github.com/refokus-agency/platform/commit/bfb0758df2f7c45a6833fe111a131b347db5a1cc))

## [1.2.1](https://github.com/refokus-agency/platform/compare/v1.2.0...v1.2.1) (2026-04-29)


### Bug Fixes

* **release:** use job-level env to gate app-token step ([#18](https://github.com/refokus-agency/platform/issues/18)) ([ad158a2](https://github.com/refokus-agency/platform/commit/ad158a22b68c36036f5803d06e483ce4d3685c8e))

## [1.2.0](https://github.com/refokus-agency/platform/compare/v1.1.0...v1.2.0) (2026-04-29)


### Features

* add release-please automated versioning ([69b0c83](https://github.com/refokus-agency/platform/commit/69b0c83672209ed450ad3c1ad9caaa433ed217aa))
* add release-please automated versioning ([5af91ef](https://github.com/refokus-agency/platform/commit/5af91ef1a040d6497af7ad8d8059c4bb63ea4d25))
* default --ignore-scripts in install, add unsafe-install-scripts escape hatch ([51e025b](https://github.com/refokus-agency/platform/commit/51e025b9cfd60532cbb094c53e273513890fa90d))
* **examples:** add workflow_dispatch trigger to all callers ([274a51b](https://github.com/refokus-agency/platform/commit/274a51b40318615af246f1320d8b163c52c83692))
* **release:** support GitHub App token for branch-protection bypass ([6198c74](https://github.com/refokus-agency/platform/commit/6198c743e7349abe1c60b0f2740c47f21217473d))
* **release:** support GitHub App token for branch-protection bypass ([2d94bcb](https://github.com/refokus-agency/platform/commit/2d94bcb34a9b2cd2e2debba6881444df51612074))
* use GITHUB_TOKEN instead of GH_PAT_TOKEN now that platform is public ([1a0cd65](https://github.com/refokus-agency/platform/commit/1a0cd65a0e5bb4ca1b553151f0f842b5694963d5))


### Bug Fixes

* **deploy:** pass --scope to vercel alias set ([04c2004](https://github.com/refokus-agency/platform/commit/04c2004fef51c5e55a8ca4f6b14d9c08ff92033c))
* **examples:** dedupe push+pull_request runs and deploy previews only on PRs ([40736e6](https://github.com/refokus-agency/platform/commit/40736e668f9cddc6a5dc82c625d07ef4443557b9))
* **release:** use cycjimmy/semantic-release-action with extra-plugins input ([e6ba4d8](https://github.com/refokus-agency/platform/commit/e6ba4d80105ad84da3d22a1a8c9a684fa050e445))

## [1.1.0](https://github.com/refokus-agency/platform/compare/v1.0.0...v1.1.0) (2026-04-27)


### Features

* add release-please automated versioning ([69b0c83](https://github.com/refokus-agency/platform/commit/69b0c83672209ed450ad3c1ad9caaa433ed217aa))
* add release-please automated versioning ([5af91ef](https://github.com/refokus-agency/platform/commit/5af91ef1a040d6497af7ad8d8059c4bb63ea4d25))
* default --ignore-scripts in install, add unsafe-install-scripts escape hatch ([51e025b](https://github.com/refokus-agency/platform/commit/51e025b9cfd60532cbb094c53e273513890fa90d))
* **examples:** add workflow_dispatch trigger to all callers ([274a51b](https://github.com/refokus-agency/platform/commit/274a51b40318615af246f1320d8b163c52c83692))
* use GITHUB_TOKEN instead of GH_PAT_TOKEN now that platform is public ([1a0cd65](https://github.com/refokus-agency/platform/commit/1a0cd65a0e5bb4ca1b553151f0f842b5694963d5))


### Bug Fixes

* **deploy:** pass --scope to vercel alias set ([04c2004](https://github.com/refokus-agency/platform/commit/04c2004fef51c5e55a8ca4f6b14d9c08ff92033c))
* **examples:** dedupe push+pull_request runs and deploy previews only on PRs ([40736e6](https://github.com/refokus-agency/platform/commit/40736e668f9cddc6a5dc82c625d07ef4443557b9))
* **release:** use cycjimmy/semantic-release-action with extra-plugins input ([e6ba4d8](https://github.com/refokus-agency/platform/commit/e6ba4d80105ad84da3d22a1a8c9a684fa050e445))

## [1.0.0] — 2026-04-24

Initial tagged release. Stable surface for consumers; callers should reference `@v1`.

### Added
- Reusable workflows: `ci.yml` (lint + typecheck + test + build), `deploy.yml` (Vercel deploy parameterized by environment), `release.yml` (semantic-release to GitHub Packages).
- Composite action `setup` (auto-detects pm from lockfile, installs Node + pm, caches).
- Atomic caller examples in `examples/` (`pr-ci.yml`, `pr-preview.yml`, `main-stage.yml`, `main-production.yml`, `production-deploy.yml`, `main-release.yml`).
- Open-source foundation: `CONTRIBUTING.md`, issue templates, PR template, `LICENSE` (MIT), `SECURITY.md`, `CODE_OF_CONDUCT.md`, `GOVERNANCE.md`, `.github/dependabot.yml`.
- `GITHUB_TOKEN`-based auth across all reusables (replaces `GH_PAT_TOKEN`), so Dependabot PRs run CI without manual intervention.

[1.0.0]: https://github.com/refokus-agency/platform/releases/tag/v1.0.0
