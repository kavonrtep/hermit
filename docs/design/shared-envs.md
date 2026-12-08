# Shared software store

Status: implemented

## Problem

Each hermit instance keeps its own `ENVS_DIR`, mounted at `/envs`. The
directory holds conda environments, the conda package cache, pip and npm
prefixes, and per-instance runtime state (`home`, `screens`, `hermit.env`).
Running several instances installs the same packages several times. On the
reference host the package cache alone is 4.1 GB per instance; environments
add little because conda hardlinks their files from the cache.

Instances should be able to share installed software, while an instance that
needs full isolation can keep its own copy.

## Design

`ENVS_DIR` is split into two directories:

- **Store** (`STORE_DIR`): installed software. Mounted read-write at `/envs`.
  Several instances may point at the same store.
- **State** (`STATE_DIR`): per-instance runtime state. Never shared. Lives
  next to the store.

Sharing is decided by the store path alone. Instances that set the same
`STORE_DIR` share software; an instance with its own `STORE_DIR` is isolated,
which is the previous behaviour.

The conda package cache and the environments stay in the same store and the
same bind mount. Linux refuses hardlinks across mount points (`EXDEV`) even on
one filesystem, and conda then copies files. Splitting the cache into a
separate mount would remove most of the saving.

## Interface

Variables in `.env` or the calling environment:

```bash
STORE_DIR=/mnt/data/hermit-store     # default: ./envs
STATE_DIR=...                        # default: ${STORE_DIR}-state/${INSTANCE_NAME}
```

`ENVS_DIR` remains accepted as an alias for `STORE_DIR`. If both are set and
differ, `run_agent.sh` exits with an error. Both paths are made absolute
without resolving symlinks.

Shared store, two instances:

```bash
INSTANCE_NAME=qc       STORE_DIR=/mnt/data/hermit-store ./run_agent.sh start
INSTANCE_NAME=variants STORE_DIR=/mnt/data/hermit-store ./run_agent.sh start
```

State then lives in `/mnt/data/hermit-store-state/qc` and
`/mnt/data/hermit-store-state/variants`.

Isolated instance:

```bash
INSTANCE_NAME=sandbox STORE_DIR=/mnt/data/sandbox-store ./run_agent.sh start
```

`start` and `status` print the store and state paths and the other running
instances that use the same store.

`./run_agent.sh --setup` installs agent CLIs into the store. It is run once
per store, not once per instance.

`./run_agent.sh --migrate` converts a legacy `ENVS_DIR` (see Migration).

## Layout

```
STORE_DIR/                    → /envs (rw)
├── STORE                     layout marker, KEY=VAL
├── .lock, .lock.holder       store install lock and its current holder
├── .instances/NAME           registry, written at start
├── conda/envs/               conda environments
├── conda/pkgs/               conda package cache
├── pip/                      PIP_TARGET in analysis mode
├── local/{bin,lib,include}/  compiled tools, htool symlinks, agy
├── npm_global/               agent CLIs (claude, codex, copilot)
├── R_libs/
└── installed.log             shared install log

STATE_DIR/                    not mounted as a whole
├── hermit.env                --env-file for this instance (mode 600)
├── home/                     --home; bound at its own host path
└── screens/                  → /state/screens (rw), SCREENDIR
```

`hermit.env` is read by Singularity on the host and is not mounted. It holds
API keys when they are set, so moving it out of `/envs` also stops the agent
from reading it. It gains `HERMIT_INSTANCE=${INSTANCE_NAME}`.

The image sets `SCREENDIR=/envs/screens` in `%environment`; `hermit.env`
overrides it. `bioinfo-agent.def` is updated to `/state/screens` and creates
the `/state` mount point, so a rebuild is not required.

`STORE` marker:

```
layout=2
created=2026-10-29T19:27:05
```

`.instances/NAME`:

```
state=/mnt/data/hermit-store-state/qc
image=/home/petr/hermit/bioinfo-agent.sif
started=2026-10-29T19:27:12
```

A store user is a registry entry whose name appears in
`singularity instance list`. Entries of stopped instances are ignored, not
removed.

`installed.log` keeps its five-field format. The instance name is appended to
the detail field so shared logs stay attributable without breaking existing
`grep "| OK"` parsers:

```
2026-10-29T19:28:09 | OK | seqtk | conda | /envs/conda/envs/seqtk (instance=hermit-test-a)
```

## Concurrency

Installs into a store are serialised by `hlock` (`agent/bin/hlock`), which
runs a command while holding `flock` on `/envs/.lock`:

- `htool` re-executes itself under `hlock` for search-and-install, so two
  instances asking for the same tool install it once. `htool search` and
  `htool list` take no lock.
- The `conda`/`mamba` wrappers lock `install`, `create`, `remove`,
  `uninstall`, `update`, `upgrade`, `env` and `clean`; the `pip`/`pip3`
  wrappers lock `install` and `uninstall`. This applies in all modes,
  including `--dev`.
- `hlock` is re-entrant through `HERMIT_LOCK_HELD=1`, so `htool` calling
  `mamba` does not wait for itself.
- Lock wait is unbounded. When the lock is busy, `hlock` prints
  `hlock: waiting for store lock (instance=NAME pid=N cmd=...)` once.

Reads (running tools, `henv`) take no lock.

## Immutable environments

An environment in the store may be in use by another instance. `mamba create`
on an existing prefix deletes and rebuilds it. Rules:

- `htool` refuses to install into an existing env (one with `conda-meta/`)
  and suggests `htool --env NAME-2 TOOL`.
- The `conda`/`mamba` wrappers refuse `create` and `env create` when the
  target (`-p`, `--prefix`, `-n`, `--name`) exists, in all modes. Removing
  the env first is an explicit, separate step.
- `install`, `remove` and `update` into an existing env remain allowed in
  `--dev` mode. Agents are told in `CLAUDE.md`/`AGENTS.md` not to modify
  existing envs. This is a convention, not enforced.
- `htool` symlinks in `/envs/local/bin` are never overwritten (previous
  behaviour). The first instance to install a binary name wins.

`/envs/pip` is a single shared prefix. Two instances that need different
versions of the same pip package will conflict. The lock prevents corrupt
writes but not version conflicts. Such instances should use separate stores
or a conda env with pip inside it.

## Antigravity

`agy` is a single self-updating binary. `--setup` installs it with the vendor
installer's `--dir /envs/local/bin`, so it is in the store and on `PATH` in
every instance, independent of `$HOME`. The previous setup passed
`--skip-aliases --skip-path`, which the installer rejects, so the `agy` step
failed.

## Migration

A legacy store is a `STORE_DIR` without a `STORE` marker that contains
`home/`, `screens/` or `hermit.env`. `start`, `--setup`, `--auth` and the
attach commands refuse to run against it and print:

```
Error: store /path/envs uses the old layout.
  Run: ./run_agent.sh --migrate
```

Legacy stores have no registry. `--migrate` refuses while any running
instance has this `INSTANCE_NAME` or runs this checkout's `.sif`. It:

1. Moves `home/` and `screens/` to `STATE_DIR`. Refuses if the target
   already exists.
2. Deletes `hermit.env` (regenerated on every start).
3. Moves an `agy` binary from `home/.local/bin` into `local/bin`, replacing
   the old symlink.
4. Writes the `STORE` marker.

Only the instance named in `INSTANCE_NAME` receives the old `home/`. Other
instances start with an empty home; credentials are unaffected because they
live in `CONFIG_DIR`.

## Related fix

`instance_running` matched instance names as substrings, so `hermit` matched
`hermit-asm`. It now matches the name exactly.

## Non-goals

- Read-only shared layer with private overlay (option B). Can be added later
  as a mount mode on top of this layout.
- Sharing across hosts or over NFS. `flock` semantics on network filesystems
  are not relied on.
- Garbage collection of unused envs or cache entries. `mamba clean -a` inside
  any instance remains the manual tool.
- Per-instance `.env` files. Instances are still selected by environment
  variables or by separate checkouts. Note that `.env` is sourced after the
  calling environment and overrides it.
- Locking `--setup`. Running it while instances use the store may replace
  agent CLIs under running sessions.
- Version checks between the `.sif` images of instances sharing a store.

## Failure modes

| Situation | Behaviour |
|---|---|
| `STORE_DIR` and `ENVS_DIR` both set, different | exit 1 before any mount |
| Legacy layout detected | exit 1, prints `--migrate` hint |
| `--migrate` while a matching instance runs | exit 1, lists instances |
| `--migrate` with existing `STATE_DIR/home` | exit 1, resolve by hand |
| Install in another instance holds the lock | wait, one message |
| Instance killed while holding the lock | `flock` releases on process exit |
| `htool --env NAME` with existing NAME | exit 1, suggests `NAME-2` |
| `mamba create` onto existing env | exit 1 |
| Store on a filesystem without hardlinks | conda copies; works, uses more disk |

## Validation

Run 2026-10-29 from a scratch copy of the checkout, with throwaway instances:

- `bash -n` on `run_agent.sh` and the changed scripts in `agent/bin`.
- Legacy store: `start` refused; conflicting `STORE_DIR`/`ENVS_DIR`
  refused; `--migrate` moved `home/`, `screens/` and `agy`, wrote the
  marker; a second `--migrate` was a no-op; `--migrate` refused while an
  instance with the same name ran.
- Two instances on one store: `htool seqtk` started in both within 1 s. One
  `mamba create` ran; the second instance printed the lock message and found
  the installed tool. `installed.log` held one `conda` and one `existing`
  line, tagged with the two instance names. `status` listed both instances.
- 12 of 19 files in the new env had link count 2 (hardlinked from the
  cache); the 7 copies contain the install prefix.
- `htool --env seqtk ...`, `mamba create -p /envs/conda/envs/seqtk` and
  `conda create -n seqtk` were refused; the env still worked.
- `htool search` returned immediately while the lock was held.
- An instance on a separate store did not find `seqtk`.
- Inside an instance: `SCREENDIR=/state/screens`, `HERMIT_INSTANCE` set,
  no `hermit.env` under `/envs`.

Not run: `--setup` (downloads vendor CLIs) and `agy` itself.
