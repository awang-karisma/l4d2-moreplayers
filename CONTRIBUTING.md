# Contributing

This file is for people who build, change or release the plugin. Server admins only need the [README](README.md).

## Building from source

```bash
make            # downloads the pinned SourceMod compiler, builds build/package/
make package    # build/l4d2-moreplayers-<version>.zip
make check      # gamedata key check + compile with warnings as errors
```

You can also compile `scripting/l4d2_moreplayers.sp` directly with `spcomp`. Put `scripting/include` (which contains the pinned Left4DHooks and Actions includes) on the include path, then install the `.smx` with the gamedata and translation files from this repository.

`make check` must pass before every commit. Any gamedata change also needs `make sigscan`, which checks every signature against real server binaries (needs Docker or `SERVER_DIR`).

## Releases and versioning

Releases are built and published by GitHub Actions with [semantic-release](https://semantic-release.gitbook.io/). The version comes from the [Conventional Commits](https://www.conventionalcommits.org/) messages since the last release, and `CHANGELOG.md` is generated from them.

| Branch | Publishes | Example |
|---|---|---|
| `dev` | a **prerelease** on every push with a releasable commit | `0.2.0-dev.3` |
| `main` | a **stable release** when the `dev` → `main` pull request is merged | `0.2.0` |

| Commit | Version bump |
|---|---|
| `fix(…)`, `perf(…)`, `revert`, `chore(gamedata): …` | patch |
| `feat(…)` | minor |
| `feat!:` / `BREAKING CHANGE:` footer | major (moves 0.x to 1.0.0) |
| `docs`, `ci`, `build`, `refactor`, `test`, other `chore` | none |

Work flows `feature branch → dev → main`. Each push to `dev` opens or updates one `dev` → `main` pull request. Merge it with **Create a merge commit** (not squash or rebase), so the original commit messages reach `main`. After a stable release, `main` is merged back into `dev` automatically.

Every release attaches `l4d2-moreplayers-<version>.zip`, and the plugin reports the same version in `l4d2mp_version`. Prereleases are marked as such on the releases page; servers should run stable releases.

Repository setup for maintainers:

- **`REPOSITORY_PUSH_ACCESS` secret** (optional, recommended): a fine-grained token with *Contents* and *Pull requests* write access. Without it the workflows use `GITHUB_TOKEN`, which can't push the release commit to a protected `main`, and its pull requests don't trigger the build workflow. With `GITHUB_TOKEN`, enable *Settings → Actions → General → Allow GitHub Actions to create and approve pull requests*.
- **`SM_URL` variable** (optional): an exact SourceMod tarball URL for release builds. Without it, releases use the compiler pinned in `release.yml`.
- The root commit is tagged `v0.0.0` as the version baseline, so the first release is `0.1.0` rather than `1.0.0`. Push it once with `git push origin v0.0.0`; the release workflow stops with an error while no `v*` tag exists. Every later tag is created by the workflow.
- Release tooling runs on Node 26 with pnpm (`pnpm install`, then `pnpm exec semantic-release --dry-run` to preview the next version locally).

