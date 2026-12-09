# Base image

Status: implemented

## Problem

The image was built from `condaforge/mambaforge:latest`. That image is
deprecated and based on Ubuntu 20.04, whose standard support ended in
May 2025. Node.js, Miniforge and the baked conda envs were unpinned or
floating. Common utilities were missing: `zip`, `rsync`, `ssh`, `pigz`,
`parallel`, and `gh` for GitHub access.

## Design

- Base: `ubuntu:resolute-20261123` (Ubuntu 26.04 LTS, standard support to
  2031). The dated tag pins the base; update it deliberately.
- Miniforge, Node.js and `gh` are downloaded as pinned release files and
  checked against the checksums published with each release. Versions are
  set at the top of their `%post` blocks:

  | Component | Version | Location |
  |---|---|---|
  | Miniforge | 26.9.4-2 | `/opt/conda` |
  | Node.js | 26.14.0 (LTS) | `/opt/node` |
  | gh | 2.106.1 | `/opt/gh`, linked to `/usr/local/bin/gh` |

- `biotools` and `pydata` are resolved at build time. The resolved package
  lists are written to `/opt/envs/*.lock.txt` (`conda list --explicit
  --md5`) and attached to the GitHub release of each image
  (`docs/design/release-image.md`).
  `pydata` stays on Python 3.12, so packages already in `/envs/pip` keep
  importing.
- `PATH` lists `pydata` before `biotools`. `biotools` pulls in its own
  Python (3.15 at this build) as a dependency of MultiQC; with the old order
  `python` resolved to it and could not import pandas. Shared binaries
  (`bgzip`, `tabix`) are the same htslib version in both envs.
- `/opt/hermit-image.txt` records the image version, build time, OS and the
  pinned versions.

## GitHub CLI

- Credentials live in `CONFIG_DIR/gh`, mounted at `~/.config/gh`, shared by
  all instances that use the same `CONFIG_DIR`.
- `./run_agent.sh --auth gh` runs `gh auth login` with HTTPS as git
  protocol. `GH_TOKEN` in `.env` is the alternative for headless use.
- `hermit.env` sets `credential.https://github.com.helper` to
  `!gh auth git-credential` through `GIT_CONFIG_COUNT`/`KEY_0`/`VALUE_0`,
  so `git` over HTTPS uses the `gh` login without a per-instance
  `.gitconfig`.
- `GIT_AUTHOR_NAME` and `GIT_AUTHOR_EMAIL` in `.env` set author and
  committer identity.
- Agents run without permission prompts and can use the token. The docs
  recommend a fine-grained token limited to specific repositories.

## Validation

Built 2026-12-08 with `singularity build --fakeroot` (Apptainer 1.5.5).
Release checksums for Miniforge, Node.js and gh verified during build. In
the image: all listed system tools present, `python` is 3.12 with pandas
and pysam, samtools 1.25. `run_agent.sh start` with a scratch store: the
git credential helper and `GIT_AUTHOR_*` reach the instance,
`~/.config/gh` is mounted from `CONFIG_DIR/gh`. Envs from an existing
store (fastani, mash, miniprot, mummer, orthofinder) ran under the new
image. Not tested: `--auth gh` login and a real `git push`.

## Compatibility with existing stores

Conda envs in `/envs` carry their own libraries and run on the newer glibc.
Tools compiled into `/envs/local` against Ubuntu 20.04 system libraries
(for example `libssl1.1`) may fail to load; rebuild them.

## Non-goals

- Moving the baked envs to a newer Python. That would make `/envs/pip`
  packages with compiled extensions unimportable in existing stores.
- Exact rebuilds from the lock files. They document a build; the def
  file does not install from them.
