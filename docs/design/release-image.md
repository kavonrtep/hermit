# Released images

Status: implemented

## Problem

Every user built `bioinfo-agent.sif` locally. The build needs root or
`--fakeroot`, takes about 45 minutes, and resolves the newest conda
packages at build time, so two collaborators' images differed.

## Design

A version tag `vX.Y.Z` is the release of hermit and of its image.

- `.github/workflows/release-image.yml` runs on tag push and by hand
  (`workflow_dispatch` with an existing tag).
- It builds on `ubuntu-24.04` with Apptainer from the Apptainer PPA, as
  root, in `/mnt` (the runner's second disk), after deleting preinstalled
  toolchains to free space.
- `bioinfo-agent.def` takes `HERMIT_VERSION` as a build argument
  (`%arguments`, default `dev`). It sets the `Version` label and
  `image_version` in `/opt/hermit-image.txt`. The workflow passes the tag
  without `v` and checks the result.
- Smoke test: main tools on `PATH`, `import pandas, pysam, cyvcf2`.
- Published:
  - GitHub release for the tag: `bioinfo-agent.sif`,
    `bioinfo-agent.sif.sha256`, `biotools.lock.txt`, `pydata.lock.txt`,
    `hermit-image.txt`. A rebuild replaces the files (`--clobber`).
  - ORAS artifact `oras://ghcr.io/<owner>/hermit:<version>` and `:latest`,
    pushed with the workflow token.
- The lock files of each release describe exactly the released image. The
  `locks/` directory is removed from the repository; it described one local
  build and would drift from the releases.

## Download

`./run_agent.sh --pull-image [TAG]`:

- TAG defaults to the tag of the checkout (`git describe --exact-match`),
  else the latest release from the GitHub API. `latest` forces the latter.
- Downloads with `curl` (resumable), compares the SHA-256 with the release
  file, keeps the current image as `bioinfo-agent-previous.sif`.
- Warns when the instance still runs the previous image.
- `HERMIT_REPO` (default `kavonrtep/hermit`) selects the repository.

`singularity pull oras://ghcr.io/...` is the alternative, for example on
MetaCentrum.

## Limits

- GitHub release files must be under 2 GiB. The image is about 1.5 GB.
- x86_64 only. ARM would need a second job on an ARM runner.
- A rebuild of an older tag by hand also moves `:latest` to it.
- The GHCR package took the public visibility of the repository; anonymous
  pulls work. Check this if the repository is ever made private.

## Validation

- Build arguments: a test def with `%arguments` built with
  `--build-arg HERMIT_VERSION=5.0.0` on Apptainer 1.5.5; label and file
  carried the value.
- Workflow YAML parses. Not linted with actionlint.
- First run of v5.0.0 failed at the registry push: `sudo -E` kept HOME, so
  root owned `~/.apptainer`. Fixed; the rerun passed all steps in 16 min.
- `--pull-image v5.0.0` downloaded the release, the checksum matched,
  `image_version=5.0.0`; pandas and gh work in the image.
- Anonymous token and manifest requests to `ghcr.io/kavonrtep/hermit`
  return 200; tags `5.0.0` and `latest` are listed.
- `--pull-image` error paths: no release, and a tag without files.
