# Project start directory

Status: implemented

## Problem

Shell and agents started in `workspace/`. Hermit's agent instructions
(`CLAUDE.md`, `AGENTS.md`) and Claude Code hooks (`.claude/settings.json`)
were mounted only there. The usual layout is hermit cloned inside a project
repository; users changed to the project root (`cd ../..`) and started the
agent there. Claude Code then loaded neither hermit's instructions nor its
hooks: no install guard hook, no command log, no notebook.

## Design

- `PROJECT_DIR` is the start directory of `shell`, the agent commands and
  `--task` runs. Without it, they start in `WORKSPACE_DIR` as before.
- A relative `PROJECT_DIR` is resolved against the hermit directory, so
  `PROJECT_DIR=..` names the repository hermit is cloned into. `start`
  exits with an error if the directory does not exist.
- Agent context moves to system-wide locations that apply in any directory:

  | Source | Mounted at |
  |---|---|
  | `CLAUDE.md` | `/etc/claude-code/CLAUDE.md` |
  | `agent/settings.json` | `/etc/claude-code/managed-settings.json` |
  | `AGENTS.md` | `~/.codex/AGENTS.md` |
  | `agent/codex-config.toml` | `/etc/codex/config.toml` |

  Claude Code loads the project's own `CLAUDE.md` and settings in
  addition. Managed settings cannot be overridden by project settings.
  `~/.codex` is the bound `CODEX_CONFIG_DIR`; an empty `AGENTS.md` is
  created there on the host as the mount point.
- Mount order: the project is mounted first. When hermit is inside the
  project, the hermit directory is mounted read-only over it. Data, output,
  workspace, store and the instance home (`STATE_DIR/home`) follow, so a
  data directory inside the project stays read-only and the workspace stays
  writable.
- `hermit.env` exports `HERMIT_PROJECT_DIR` and `HERMIT_WORKSPACE`, so the
  agent can find the workspace from the project directory.
- `start` lists stale copies in `workspace/` from the old mounts.

## Validation

2026-12-09, Claude Code 2.1.339, test project with a hermit copy inside
(`PROJECT_DIR=..`), data directory inside the project:

- Shell starts in the project. Project, output, workspace and home are
  writable; the data directory, hermit's `CLAUDE.md` and
  `agent/settings.json` are read-only.
- `claude -p` started in the project: hermit instructions loaded from
  `/etc/claude-code/CLAUDE.md`; the install hook blocked `pip install`;
  the Stop hook wrote `NOTEBOOK.md`.
- The project's `CLAUDE.md` loaded alongside it for a project under
  `$HOME`. Claude Code does not load `CLAUDE.md` from directories under
  its own `/tmp/claude-*` temporary path; this is unrelated to hermit.
- Codex: `/etc/codex/config.toml` and `~/.codex/AGENTS.md` are present in
  the instance. Not tested with a logged-in Codex session.
- `workspace/` as a symlink to another directory, with hermit inside the
  project: the workspace stays writable.

## Limitations

- Without `PROJECT_DIR`, a project outside the mounted paths is not visible.
