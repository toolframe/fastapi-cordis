# CI and package publishing

This repository is standalone. Its tests, build, and installation checks need no
sibling checkout, application configuration, or private package registry.

## Run the CI checks locally

Install Bash, [uv](https://docs.astral.sh/uv/getting-started/installation/) 0.12.8,
and the Python versions to check. The following commands use Python 3.11 to run
the full local check. Dependency installation requires access to PyPI.

```sh
uv python install 3.11
./scripts/ci.sh 3.11
```

Each invocation creates a fresh uv cache and virtual environments in a temporary
directory. Ruff checks `src`, `tests`, `examples`, and `scripts`. The script builds
the sdist and wheel with `uv build --no-sources`, then checks both with Twine
7.0.0 in strict mode. It also checks metadata, README, `py.typed`, the MIT
license, and sdist contents, including guides, examples, tests, and scripts.

The complete pytest suite exercises the installed wheel with the dependencies
from `uv.lock`. Both the wheel and sdist also get separate clean installations
with runtime dependencies resolved from PyPI. Each installation runs `uv pip
check` and verifies the import path, version, Pydantic configuration, FastAPI
lifespan, service lease, and cleanup outside the checkout.

To retain the distributions after a full validation, pass a new destination in
an existing directory.

```sh
./scripts/ci.sh 3.11 /tmp/fastapi-cordis-dist-311
```

To reproduce the CI matrix with one build, start with a new output path. The
build step checks the source and exercises the sdist. Each test step installs
the same wheel, runs the complete suite, and tests a clean runtime installation.

```sh
uv python install 3.11 3.12 3.13 3.14
./scripts/ci.sh --build 3.11 /tmp/fastapi-cordis-ci-dist
for version in 3.11 3.12 3.13 3.14; do
  ./scripts/ci.sh --test-wheel "$version" /tmp/fastapi-cordis-ci-dist
done
```

Workflow and shell checks are separate from Python package checks:

```sh
actionlint  # validated with actionlint 1.7.12
bash -n scripts/ci.sh
```

## GitHub Actions

`ci.yml` runs on pull requests, pushes to `main`, manual dispatch, and reusable
workflow calls. The `code-quality` job builds and checks the distributions once
with Python 3.11 and saves them as `distributions-<commit SHA>` for seven days.
The artifact includes `SHA256SUMS` for the versioned wheel and sdist. Each
matrix job verifies both hashes before it tests the wheel on Python 3.11, 3.12,
3.13, or 3.14. The jobs run on [Ubuntu 24.04](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).

All external actions are pinned to full commit IDs, with release comments. Jobs
have timeouts, checkout credentials are not persisted, and default permissions
are `contents: read`. Pull request runs cannot publish. The validation concurrency
group differs from the publishing group; a reusable validation call cannot cancel
its caller.

## Prepare the external publishing settings

The workflow files prepare publishing; adding them does not upload a package.
Before a maintainer publishes:

1. Create or choose the actual GitHub repository and push this source there.
   Enable GitHub Actions and permit the pinned actions. No owner name is hardcoded
   and no sibling repository variables or credentials are needed.
2. Create a GitHub environment named exactly `pypi`. Restrict it to release tags
   and configure maintainer approval as appropriate.
3. Configure a GitHub Trusted Publisher on PyPI for project name `fastapi-cordis`.
   Use the actual GitHub owner and repository name, workflow filename
   `publish.yml`, and environment name `pypi`. If the project does not yet exist,
   use a pending publisher and confirm that the package name is available. See the
   official
   [new project publisher guide](https://docs.pypi.org/trusted-publishers/creating-a-project-through-oidc/)
   and [publishing guide](https://docs.pypi.org/trusted-publishers/using-a-publisher/).
   No API token secret is required.
4. Ensure `.github/workflows/publish.yml` is on the default branch so GitHub can
   dispatch it, and ensure the release tag includes these workflows and scripts.

## Run a release

Before tagging, align `project.version`, `fastapi_cordis.__version__`, release
notes, and the installation documentation; review metadata and dependency ranges.
The current version is `0.2.2`, so the required tag is exactly `v0.2.2`. Branches,
unprefixed tags, and tags for any other version are rejected before validation.
`python scripts/check_release.py refs/tags/v0.2.2` checks this guard locally.

A maintainer creates and pushes the tag, then manually dispatches **Publish** on
that tag to publish to PyPI. For example, this command runs remote publishing
after the external setup has been completed:

```sh
gh workflow run publish.yml --ref v0.2.2
```

The publish run checks out its exact event SHA, checks the version tag, and calls
the complete CI matrix at the same revision. Only after all cells pass does it
download this run's shared distributions, verify their SHA-256 hashes, and
upload the wheel and sdist with the
[PyPA publishing action](https://github.com/pypa/gh-action-pypi-publish). It does
not rebuild in the publishing job or download artifacts from a different run.
Only that final job receives `id-token: write`, with the `pypi` GitHub
environment, for Trusted Publishing and the action's attestations. Existing
versions are not silently skipped. A tag push by itself does not run CI or
publish; the manual publishing workflow runs validation for the selected tag.

After publication, verify a clean installation of the published version with
its runtime dependencies from PyPI.
