
# Hermit: Sandboxed AI Data Analyst for Bioinformatics

<img src="logo.png" width="500" alt="Hermit logo">

Run Claude Code, OpenAI Codex CLI, GitHub Copilot CLI, or Google Antigravity
CLI inside a Singularity/Apptainer container with read-only data protection,
resource-aware execution, and persistent software environments.

## Why This Exists

AI coding agents with full autonomy (`--dangerously-skip-permissions` / `--yolo`)
can accidentally destroy data. This setup uses Singularity bind mounts to
enforce read-only access at the kernel level — no amount of agent confusion
can delete or modify your input data.

The agent acts as a **data analyst**, not a pipeline runner. It explores your
data, picks appropriate tools, and builds custom analyses on the fly.

## Project Layout

Self-contained — copy the whole directory to deploy on a new server.

```
hermit/
├── bioinfo-agent.def        Singularity image definition
├── bioinfo-agent.sif        Built container image
├── run_agent.sh             Launcher script
├── .env                     Configuration (data paths, API keys)
├── CLAUDE.md                Context file for Claude Code
├── AGENTS.md                Context file for Codex CLI
├── extras/claude-bwrap.sh   Claude Code in bubblewrap, without hermit
├── config/                  Agent credentials (auto-created)
├── envs/                    Software store, mounted at /envs (auto-created)
├── envs-state/NAME/         Per-instance state: home, screens, env file
└── workspace/               Scratch files (can be symlink → SSD)
```

## Quick Start

### 1. Get the code and the image

```bash
git clone https://github.com/kavonrtep/hermit.git
cd hermit
./run_agent.sh --pull-image
```

`--pull-image` downloads `bioinfo-agent.sif` (about 1.5 GB, x86_64) from a
[GitHub release](https://github.com/kavonrtep/hermit/releases) and checks
its SHA-256 checksum. It takes the release matching the checked-out tag, or
the latest release; `--pull-image v5.0.0` selects one. The same image is in
the GitHub Container Registry:

```bash
singularity pull bioinfo-agent.sif oras://ghcr.io/kavonrtep/hermit:5.0.0
```

To build the image yourself instead (needs root or `--fakeroot`, about
45 minutes):

```bash
sudo singularity build bioinfo-agent.sif bioinfo-agent.def
```

### 2. Configure data paths

```bash
cp env.template .env
nano .env
```

Set your data paths. They are mounted at their **original host locations**
inside the container — paths in logs, scripts, and output match exactly.

```bash
# .env
INPUT_DIRS=/mnt/ceph/454_data,/mnt/ceph/shared_data  # read-only
OUTPUT_DIR=/mnt/ceph/users/yourname/results  # read-write
REFS_DIR=/mnt/ceph/references                # optional, read-only
PROJECT_DIR=..                               # optional, see below
```

`PROJECT_DIR` is the project the agent works on, usually the repository that
hermit is cloned into. It is mounted read-write, and `shell` and the agents
start in it. A relative path is taken from the hermit directory, so `..`
means "the directory containing hermit". Without `PROJECT_DIR`, sessions
start in `./workspace`.

**Tip:** Symlink workspace to local SSD for fast temp I/O:
```bash
ln -sfn /local/ssd/scratch ./workspace
```

### 3. Install agents

```bash
chmod +x run_agent.sh
./run_agent.sh --setup
```

### 4. Authenticate

```bash
./run_agent.sh --auth claude    # Claude Code
./run_agent.sh --auth copilot   # GitHub Copilot CLI
./run_agent.sh --auth antigravity  # Google Antigravity CLI
./run_agent.sh --auth codex     # Codex CLI
./run_agent.sh --auth gh        # GitHub CLI (optional)
```

Credentials are stored in `./config/`. Authenticate only the agents you use.

**GitHub access (optional).** `--auth gh` logs the GitHub CLI in. `git`
inside the container then pushes and pulls `https://github.com/...` URLs with
the same login; SSH keys are not available. For headless servers set
`GH_TOKEN` in `.env` instead. Agents run without permission prompts and can
use the token, so create a fine-grained token limited to the repositories the
agent should touch. Set `GIT_AUTHOR_NAME` and `GIT_AUTHOR_EMAIL` in `.env`
for commit identity.

### 5. Run

```bash
# Start the persistent container instance
./run_agent.sh start

# Attach agents (each in a separate terminal); they start in PROJECT_DIR
./run_agent.sh claude
./run_agent.sh codex
./run_agent.sh copilot
./run_agent.sh antigravity
./run_agent.sh shell       # bash; run agents inside screen

# Autonomous tasks
./run_agent.sh claude --task "Run FastQC on /mnt/ceph/454_data/run01/*.fastq.gz"

# Stop when done
./run_agent.sh stop
```

---

## Upgrading an existing checkout

For a checkout set up before December 2026 (image 4.x, software in
`./envs` with the old layout). Run in the hermit directory:

```bash
./run_agent.sh stop                    # 1. stop the instance
git pull                               # 2. update hermit
./run_agent.sh --pull-image           # 3. new image (old kept as *-previous.sif)
./run_agent.sh --migrate               # 4. once per store, old layout only
echo 'PROJECT_DIR=..' >> .env          # 5. optional: start in the project
./run_agent.sh start                   # 6. start; delete files it lists
```

**1. Stop.** Mounts and the image are fixed when an instance starts.
`--migrate` also refuses to run while an instance with this name, or one
using this checkout's image, is running.

**2. Update.** `git pull` brings the launcher, wrappers, hooks and agent
instructions. Your `.env`, `config/` (credentials), `envs/` and
`workspace/` are not tracked and stay as they are.

**3. Image.** `--pull-image` downloads the image of the latest release, or
of the checked-out tag, and renames the current image to
`bioinfo-agent-previous.sif`. Delete that once the new image works. To
build instead, see Quick Start step 1. Image 5.0 is based on Ubuntu 26.04;
see [Image Contents and Versions](#image-contents-and-versions).

**4. Migrate the store.** Old stores keep per-instance state inside
`./envs`; `start` refuses them until they are converted. `--migrate` moves
`home/` and `screens/` to `./envs-state/${INSTANCE_NAME}/`, moves the
Antigravity binary into the store, and writes a `STORE` marker. Installed
software stays in place. Run it once per store; a second run does nothing.
Do not use an older checkout of hermit on a converted store afterwards.

**5. Project directory (optional).** With `PROJECT_DIR=..` the shell and
agents start in the repository that contains hermit. See
[Typical: hermit inside a project repository](#typical-hermit-inside-a-project-repository).

**6. Start.** `start` lists leftover copies of `CLAUDE.md`, `AGENTS.md`,
`.claude/settings.json` and `.codex/config.toml` in `workspace/`. Older
versions mounted agent context there; the files are no longer used and
would load as outdated instructions. Delete them with the printed `rm`
command.

`--setup` and `--auth` are not needed again: agent CLIs stay in the store
and credentials in `config/`. Run `./run_agent.sh --auth gh` only to use
the new GitHub CLI support.

What may break:

- Tools compiled into `/envs/local` against Ubuntu 20.04 libraries may fail
  to load. Reinstall them. Conda envs and pip packages keep working.
- Each running instance on the host is upgraded separately, from its own
  checkout.

---

## Scenarios

### Typical: hermit inside a project repository

```
my_project/              PROJECT_DIR=..  (read-write, start directory)
├── CLAUDE.md            project instructions, loaded by Claude Code
├── src/ ...
└── hermit/              this repository (read-only inside the container)
    ├── .env
    └── workspace/       scratch (read-write)
```

```bash
cd my_project/hermit
./run_agent.sh start
./run_agent.sh shell     # opens in my_project/
claude --dangerously-skip-permissions
```

Claude Code reads both hermit's instructions and hooks and the project's
own `CLAUDE.md` and `.claude/settings.json`. Hermit's files are mounted at
the system-wide locations `/etc/claude-code/CLAUDE.md` and
`/etc/claude-code/managed-settings.json`, so they apply in any directory
and project settings cannot turn the hooks off. Codex reads hermit's
`AGENTS.md` from `~/.codex/AGENTS.md` and the project's `AGENTS.md` from
the project.

Inside the container the hermit directory is read-only, apart from
`workspace/`. The agent cannot change hermit's scripts, hooks or
instructions. A data directory inside the project (listed in `INPUT_DIRS`)
stays read-only.

Add `hermit/` to the project's `.gitignore`, or keep hermit as a git
submodule.

### Sharing software between instances

Two settings decide what instances share:

- `STORE_DIR` — installed software (conda envs, package cache, pip packages,
  agent CLIs), mounted at `/envs`. Instances with the same `STORE_DIR` share
  software. Default: `./envs` in the checkout.
- `INSTANCE_NAME` — name of the container instance. It also names the
  per-instance state directory `${STORE_DIR}-state/${INSTANCE_NAME}`
  (home, screen sockets, env file). Default: `hermit`.

Instances on the same host must have different `INSTANCE_NAME` values.
Data paths, credentials (`CONFIG_DIR`) and scratch (`WORKSPACE_DIR`) are set
independently of the store.

#### A. One project

Set nothing beyond the Quick Start. Software goes to `./envs`, state to
`./envs-state/hermit`.

#### B. Several projects, fully separate

Use one checkout per project. Each checkout has its own `.env`, its own
`./envs` and its own `./config`.

```
~/hermit-wheat/   .env: INSTANCE_NAME=wheat,  INPUT_DIRS=..., OUTPUT_DIR=...
~/hermit-pea/     .env: INSTANCE_NAME=pea,    INPUT_DIRS=..., OUTPUT_DIR=...
```

Run `--setup` and `--auth` in each checkout. Nothing is shared; a tool
installed in one project is not visible in the other. Use this when projects
need different tool versions or must stay reproducible independently.

To avoid authenticating in every checkout, point all of them at one
credentials directory with `CONFIG_DIR=/home/yourname/hermit-config`.

#### C. Several projects, shared software

Use one checkout per project, as in B, and set the same `STORE_DIR` in each
`.env`:

```bash
# ~/hermit-wheat/.env
INSTANCE_NAME=wheat
STORE_DIR=/mnt/data/hermit-store
INPUT_DIRS=/mnt/ceph/wheat_raw
OUTPUT_DIR=/mnt/ceph/users/yourname/wheat

# ~/hermit-pea/.env
INSTANCE_NAME=pea
STORE_DIR=/mnt/data/hermit-store
INPUT_DIRS=/mnt/ceph/pea_raw
OUTPUT_DIR=/mnt/ceph/users/yourname/pea
```

Run `--setup` once per store, not once per checkout. A tool installed in
one instance is available in the other without reinstalling, and each
package is downloaded and stored once. `./run_agent.sh status` lists the
running instances on the store.

Rules in a shared store:

- Installs wait for each other. An agent may print
  `hlock: waiting for store lock` while another instance installs.
- Existing conda envs are not recreated or replaced. `mamba create` onto an
  existing env is refused; agents create a new env under a new name.
- `/envs/pip` is one prefix. Projects that need conflicting versions of one
  pip package belong in separate stores (scenario B).
- Keep the store on one local filesystem. Conda hardlinks env files from
  the package cache; on a filesystem without hardlinks it copies them and
  the disk saving is lost.
- A store is used by one Unix user. Collaborators each keep their own store.

#### D. Mixed

Combine B and C: routine projects share `/mnt/data/hermit-store`, a project
that must stay isolated keeps the default `./envs` in its own checkout.

#### Several instances from one checkout

Instances can also be started from one checkout with environment variables:

```bash
INSTANCE_NAME=qc  STORE_DIR=/mnt/data/hermit-store ./run_agent.sh start
INSTANCE_NAME=asm STORE_DIR=/mnt/data/hermit-store ./run_agent.sh start
```

`.env` is read after the calling environment and overrides it. Any variable
set in `.env` (including `INPUT_DIRS` and `OUTPUT_DIR`) is the same for every
instance started from that checkout. For projects with different data,
separate checkouts (B, C) are simpler.

---

## Development Mode (install bypass)

By default, software installs are restricted to `htool` (bare `pip`,
`conda`, and `mamba install` are blocked) to keep analysis environments
reproducible. When you use the container to **develop software** rather
than analyse data, this is too restrictive. The `--dev` flag lifts the
guards for that session.

### Configure a writable source tree (optional)

Data dirs (`INPUT_DIRS`) stay read-only. For code you edit, set `PROJECT_DIR`
in `.env` (see Quick Start); it is mounted read-write and sessions start in
it:

```bash
# .env
PROJECT_DIR=/home/yourname/projects/my_server   # or .. if hermit is inside it
```

### Run with guards lifted

Pass `--dev` on the command that **launches the agent or shell** — not just
on `start`. Each attach regenerates the env file, so a plain `claude` after
`start --dev` would put the guards back on.

```bash
./run_agent.sh claude --dev        # Claude, installs unrestricted
./run_agent.sh shell --dev         # plain bash, installs unrestricted
./run_agent.sh codex --dev
```

The banner shows `Guards: OFF`. Inside, `echo $HERMIT_ALLOW_INSTALL` → `1`.
Now `uv`, `pip install`, and `conda/mamba install` all pass through:

```bash
cd /home/yourname/projects/my_server
uv venv && uv sync                 # .venv stays in the project → persists on host
uv add fastapi 'uvicorn[standard]' sqlalchemy alembic
mamba create -p /envs/conda/envs/pg postgresql   # persists in /envs
npm install -g @jbrowse/cli        # npm is never guarded
```

`uv` is baked into the image (rebuild required); until then, bootstrap it
in `--dev` with `pip install uv`.

### What else changes in `--dev`

- **Python environment variables are dropped.** Analysis mode sets
  `PIP_TARGET=/envs/pip` and `PYTHONPATH=/envs/pip` so that pip installs land
  in the persistent prefix. Both are omitted in `--dev`: `PIP_TARGET` would
  redirect an install made inside an active venv to `/envs/pip`, and
  `PYTHONPATH` precedes venv site-packages, so `/envs/pip` copies would shadow
  what the venv provides. Without them, `pip install` goes to the active venv,
  or to `~/.local` when no venv is active. Packages installed by `htool`'s pip
  fallback are therefore not importable in a `--dev` session.
- **Direct installs are still logged.** `conda`, `mamba`, `pip`, and `pip3`
  record `install`/`create`/`remove`/`update` calls to `/envs/installed.log`
  with status `DEV`, including the arguments and working directory. `uv` and
  `npm` are unwrapped and leave no entry.
- **The agent is told which mode it is in.** `CLAUDE.md` and `AGENTS.md`
  instruct the agent to check `$HERMIT_ALLOW_INSTALL`, install into the
  project's own environment, and declare each new dependency in
  `pyproject.toml` / `environment.yml` in the same change.

### Notes

- **`--setup` and `--auth` do not need `--dev`.** They only run `npm install
  -g` (never guarded), so the flag has no effect there.
- **`--dev` is per-attach but instance-wide.** Once any command sets it, the
  running instance's env file carries it for all sessions. Stop and restart
  the instance to flip the state cleanly.
- **Docker stays out of the sandbox.** Singularity runs unprivileged with no
  daemon — author `compose.yml`/Dockerfiles here, run `docker compose` on the
  host. The in-container venv/conda envs are dev conveniences; the project's
  pinned `pyproject.toml`/`uv.lock` and compose files are the source of truth.

---

## Architecture

```
┌─────────────────────────────────────────────────────┐
│  Singularity Image (rebuilt rarely)                 │
│  ┌───────────────────────────────────────────┐      │
│  │ Ubuntu 26.04 + Miniforge + system tools   │      │
│  │ Node.js 26 + gh + build-essential         │      │
│  ├───────────────────────────────────────────┤      │
│  │ /opt/envs/biotools                        │      │
│  │   samtools, bcftools, bedtools, bwa, ...  │      │
│  ├───────────────────────────────────────────┤      │
│  │ /opt/envs/pydata                          │      │
│  │   pandas, numpy, scipy, pysam, cyvcf2 ... │      │
│  └───────────────────────────────────────────┘      │
└──────────────┬──────────────────────────────────────┘
               │ bind mounts (same paths as host)
               │
  /mnt/ceph/454_data:ro      ← input (read-only)
  /mnt/ceph/users/yourname:rw    ← output (writable)
  /mnt/ceph/references:ro    ← references (read-only)
  ./workspace:rw              ← local SSD scratch
  ./envs:/envs:rw             ← runtime software (shareable store)
  ./envs-state/NAME/screens:/state/screens:rw  ← per-instance
```

### Path Mapping

All data directories are mounted at their **original host paths**. No
`/input`→`/output` translation. Paths in logs, scripts, and agent output
are directly usable on the host.

### Persistent Instance + Screen

```bash
./run_agent.sh start          # Start container instance
./run_agent.sh shell          # Attach bash
  screen -S analyst1          # New screen session
  claude --dangerously-skip-permissions
  # Ctrl+A, D to detach
  screen -S analyst2          # Another agent in parallel
  codex --dangerously-bypass-approvals-and-sandbox
  # Ctrl+A, D to detach
  screen -r analyst1          # Reattach
./run_agent.sh stop           # Stop when done
```

### Software Layers

| Layer | Location | Persistence | Examples |
|-------|----------|-------------|----------|
| **biotools** (baked) | `/opt/envs/biotools` | Immutable | samtools, bwa, bcftools |
| **pydata** (baked) | `/opt/envs/pydata` | Immutable | pandas, pysam, matplotlib |
| Runtime conda envs | `/envs/conda/envs/` | Persistent | rstats, custom envs |
| Pip packages | `/envs/pip` | Persistent | any pip package |
| Compiled tools | `/envs/local` | Persistent | source builds |
| AI agents | `/envs/npm_global`, `/envs/local/bin` | Persistent | claude-code, codex, copilot, agy |

### Shared Software Store

Runtime software lives in a store (`STORE_DIR`, default `./envs`), mounted
at `/envs`. Per-instance state lives in `STATE_DIR`, by default
`${STORE_DIR}-state/${INSTANCE_NAME}`, and is never shared. Writes to the
store are serialised by `flock` on `/envs/.lock`. See [Scenarios](#scenarios)
for usage.

Design: `docs/design/shared-envs.md`.

---

## Authentication

| Auth mode      | Claude Code               | Codex CLI                    |
|----------------|---------------------------|------------------------------|
| Subscription   | Pro/Max plan ($20-200/mo) | ChatGPT Plus/Pro/Team        |
| API key        | ANTHROPIC_API_KEY         | OPENAI_API_KEY               |

Credentials stored in `./config/`. For headless servers, use API keys in `.env`.

---

## Usage Examples

### Interactive exploration

```bash
./run_agent.sh start
./run_agent.sh claude

You: List all files in /mnt/ceph/454_data and categorize them
You: Run samtools flagstat on each BAM and summarize
You: Sample_03 has low mapping rate. Investigate and save to /mnt/ceph/users/yourname/results/
```

### Autonomous tasks

```bash
./run_agent.sh claude --task "
  Find all .fastq.gz in /mnt/ceph/454_data/experiment_42/.
  Run FastQC + MultiQC. Flag samples with >30% bases below Q20.
  Save to /mnt/ceph/users/yourname/results.
"
```

### Multiple agents in parallel

```bash
./run_agent.sh start
./run_agent.sh shell
# Inside:
screen -S qc
claude --dangerously-skip-permissions
# "Run QC on batch A"
# Ctrl+A, D

screen -S variants
claude --dangerously-skip-permissions
# "Call variants on batch B"
# Ctrl+A, D

screen -ls                    # List sessions
screen -r qc                  # Reattach
```

---

## Image Contents and Versions

The image is based on Ubuntu 26.04 LTS. Pinned components:

| Component | Version | Location |
|---|---|---|
| Ubuntu | 26.04 (`resolute-20261123`) | base |
| Miniforge (conda, mamba) | 26.9.4-2 | `/opt/conda` |
| Node.js | 26.14.0 LTS | `/opt/node` |
| GitHub CLI | 2.106.1 | `/opt/gh` |

System tools: git, gh, zip, unzip, pigz, zstd, xz, bzip2, rsync, ssh,
parallel, jq, curl, wget, vim, nano, screen, build-essential, cmake.

The `biotools` and `pydata` envs are resolved at build time. Their exact
package versions are in `/opt/envs/*.lock.txt` inside the image and are
attached to each GitHub release. `/opt/hermit-image.txt` records the build.

To move an existing checkout to this image, see
[Upgrading an existing checkout](#upgrading-an-existing-checkout).

Design: `docs/design/base-image.md`.

## Deploying to a New Server

```bash
rsync -av --exclude config/ --exclude .env hermit/ newserver:hermit/
ssh newserver
cd hermit
cp env.template .env && vim .env   # data paths for this server
ln -sfn /local/ssd/scratch ./workspace   # Optional
./run_agent.sh start && ./run_agent.sh claude
```

`config/` and `.env` hold credentials and API keys; the command above
does not copy them. Run `--auth` again on the new server. Collaborators
should clone the repository instead (Quick Start step 1) and use their own
credentials.

Released images are x86_64. On another architecture, build the image:
```bash
sudo singularity build bioinfo-agent.sif bioinfo-agent.def
```

## Maintenance

```bash
./run_agent.sh shell
npm update -g @anthropic-ai/claude-code
npm update -g @openai/codex
npm update -g @github/copilot
# Antigravity updates when ./run_agent.sh --setup is run again.

# New image
./run_agent.sh --pull-image
```

### Releasing a new image

Images are built by GitHub Actions (`.github/workflows/release-image.yml`)
when a version tag is pushed:

```bash
git tag v5.1.0 && git push origin v5.1.0
```

The workflow builds the image with `HERMIT_VERSION=5.1.0`, checks that the
main tools run, and publishes:

* GitHub release `v5.1.0` with `bioinfo-agent.sif`, `bioinfo-agent.sif.sha256`,
  `biotools.lock.txt`, `pydata.lock.txt` and `hermit-image.txt`.
* `oras://ghcr.io/kavonrtep/hermit:5.1.0` and `:latest`.

The build takes about 15 minutes. To rebuild an existing tag, run the workflow
by hand (Actions → Release image → Run workflow) with that tag.

---

## Security Model

1. **`:ro` mounts are kernel-enforced** — even root cannot write
2. **Singularity runs as your user** — no privilege escalation
3. **`--no-home`** — host home directory is not visible
4. **Network is shared** — agents can reach APIs and package repos

This protects against a **confused AI agent**, not a malicious attacker.

---

## Alternative: Claude Code in bubblewrap (without hermit)

For short work on a workstation, such as editing code in one repository with
tools already installed on the host, a hermit instance is not required.
`extras/claude-bwrap.sh` runs Claude Code under bubblewrap (`bwrap`), the
unprivileged sandbox used by Flatpak. No image, store or setup step is
involved.

Inside the sandbox:

| Path | Access |
|---|---|
| `/usr`, `/etc` | read-only |
| directories given with `-r` | read-only |
| project directory given with `-p` | read-write, working directory |
| `~/.claude`, `~/.claude.json` | read-write (login, settings, history) |
| rest of `$HOME`, `/mnt`, `/home`, other paths | not visible |
| `/tmp` | empty, private to the sandbox |
| network | shared with the host |

The limits apply to the whole Claude process, including its Read, Edit and
Write tools, so they hold with `--dangerously-skip-permissions`.

### Installation (Ubuntu)

```bash
sudo apt install bubblewrap git ripgrep
curl -fsSL https://claude.ai/install.sh | bash    # Claude Code, native installer
claude                                            # log in once, outside the sandbox
```

Check that unprivileged sandboxes are allowed:

```bash
bwrap --ro-bind / / true && echo ok
```

If this fails with `setting up uid map: Permission denied`, AppArmor blocks
unprivileged user namespaces (default since Ubuntu 24.04). Ubuntu ships the
AppArmor profile `bwrap-userns-restrict` for `bwrap`; check that it is loaded
with `sudo aa-status | grep bwrap`.

### Usage

```bash
extras/claude-bwrap.sh -p PROJECT_DIR [-r RO_DIR]... [-- CLAUDE_ARGS...]
```

Example: two read-only data directories and one writable project:

```bash
extras/claude-bwrap.sh \
    -p ~/projects/wheat_analysis \
    -r /mnt/ceph/wheat_raw \
    -r /mnt/ceph/references \
    -- --dangerously-skip-permissions
```

Claude starts in `~/projects/wheat_analysis`. It can read
`/mnt/ceph/wheat_raw` and `/mnt/ceph/references`; writes there fail with
`Read-only file system`. Results go to the project directory, or add a
writable output directory by editing the script (`--bind DIR DIR`).

### Notes

- **Software.** Only host programs under `/usr` are available. A conda or
  pixi installation in `$HOME` is hidden; add `--ro-bind ~/miniforge3
  ~/miniforge3` to the script to use its envs read-only.
- **Git.** `~/.gitconfig` and `~/.ssh` are hidden, so commits have no
  identity and SSH remotes fail. Set `GIT_AUTHOR_NAME`/`GIT_AUTHOR_EMAIL`
  (add `--setenv`), or bind `~/.gitconfig` read-only. Do not bind `~/.ssh`.
- **Updates.** The auto-updater is disabled inside the sandbox, because the
  install directory is read-only. Run `claude update` outside it.
- **Other agents.** The same pattern works for Codex or Copilot: bind their
  binary and their config directory (`~/.codex`, `~/.copilot`) instead.
- **When to use hermit instead:** reproducible software (image, locks,
  install log), agents that install tools, several long-running agents,
  MetaCentrum, or a setup shared with collaborators.
