#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# run_agent.sh - Launch AI coding agents in a sandboxed Singularity container
#
# Usage:
#   ./run_agent.sh --setup                        # Install agent CLIs
#   ./run_agent.sh --auth claude                  # Authenticate
#   ./run_agent.sh --auth gh                      # GitHub CLI (optional)
#   ./run_agent.sh start                          # Start persistent instance
#   ./run_agent.sh stop                           # Stop instance
#   ./run_agent.sh claude                         # Attach Claude Code
#   ./run_agent.sh codex                          # Attach Codex CLI
#   ./run_agent.sh copilot                        # Attach GitHub Copilot CLI
#   ./run_agent.sh antigravity                    # Attach Antigravity CLI
#   ./run_agent.sh shell                          # Attach bash
#   ./run_agent.sh claude --task "prompt"         # Autonomous task
#   ./run_agent.sh status                         # Show instance status
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTANCE_NAME="${INSTANCE_NAME:-hermit}"

# --- Configuration -----------------------------------------------------------
# Load .env FIRST so it can override all defaults below
[[ -f "${SCRIPT_DIR}/.env" ]] && source "${SCRIPT_DIR}/.env"

SIF_IMAGE="${SIF_IMAGE:-${SCRIPT_DIR}/bioinfo-agent.sif}"
# GitHub repository whose releases carry the image (--pull-image)
HERMIT_REPO="${HERMIT_REPO:-kavonrtep/hermit}"

# DATA PATHS (external — these vary per server/project):
#   Mounted at their ORIGINAL host paths inside the container (no renaming).
#   INPUT_DIRS: comma-separated list of read-only data directories.
#   OUTPUT_DIR: writable results directory (ideally same drive as input).
INPUT_DIRS="${INPUT_DIRS:-}"
OUTPUT_DIR="${OUTPUT_DIR:-}"
REFS_DIR="${REFS_DIR:-}"

# PROJECT_DIR (optional): the project the agent works on, e.g. the repository
#   hermit is cloned into (PROJECT_DIR=..). Mounted read-write at its original
#   host path; shell and agents start in it. A relative path is taken from the
#   hermit directory. Without it, they start in WORKSPACE_DIR.
PROJECT_DIR="${PROJECT_DIR:-}"
if [[ -n "$PROJECT_DIR" ]]; then
    [[ "$PROJECT_DIR" == /* ]] || PROJECT_DIR="${SCRIPT_DIR}/${PROJECT_DIR}"
    PROJECT_DIR="$(realpath -m -s "$PROJECT_DIR")"
fi

# INTERNAL PATHS (self-contained — travel with the project):
WORKSPACE_DIR="${WORKSPACE_DIR:-${SCRIPT_DIR}/workspace}"
CONFIG_DIR="${CONFIG_DIR:-${SCRIPT_DIR}/config}"

# STORE_DIR: installed software, mounted at /envs. Instances that point at the
#   same store share software; a store of its own isolates an instance.
#   ENVS_DIR is the old name and is still accepted.
# STATE_DIR: per-instance runtime state (home, screen sockets, env file).
#   Never shared. Defaults to a sibling of the store.
#   See docs/design/shared-envs.md.
if [[ -n "${STORE_DIR:-}" && -n "${ENVS_DIR:-}" ]] && \
   [[ "$(realpath -m -s "$STORE_DIR")" != "$(realpath -m -s "$ENVS_DIR")" ]]; then
    echo "Error: STORE_DIR ($STORE_DIR) and ENVS_DIR ($ENVS_DIR) differ." >&2
    echo "  ENVS_DIR is the old name for STORE_DIR; set only STORE_DIR." >&2
    exit 1
fi
STORE_DIR="$(realpath -m -s "${STORE_DIR:-${ENVS_DIR:-${SCRIPT_DIR}/envs}}")"
STATE_DIR="$(realpath -m -s "${STATE_DIR:-${STORE_DIR}-state/${INSTANCE_NAME}}")"

# Credential directories (inside CONFIG_DIR by default)
CLAUDE_CONFIG_DIR="${CLAUDE_CONFIG_DIR:-${CONFIG_DIR}/claude}"
CODEX_CONFIG_DIR="${CODEX_CONFIG_DIR:-${CONFIG_DIR}/codex}"
OPENAI_CONFIG_DIR="${OPENAI_CONFIG_DIR:-${CONFIG_DIR}/openai}"
COPILOT_CONFIG_DIR="${COPILOT_CONFIG_DIR:-${CONFIG_DIR}/copilot}"
ANTIGRAVITY_CONFIG_DIR="${ANTIGRAVITY_CONFIG_DIR:-${CONFIG_DIR}/antigravity}"
GH_CONFIG_DIR="${GH_CONFIG_DIR:-${CONFIG_DIR}/gh}"

# --- End configuration -------------------------------------------------------

print_banner() {
    cat <<'BANNER'
        ╭─────╮
       ╱ A══T  ╲
      │  T══A   │
      │   G══C  │    𝗛 𝗘 𝗥 𝗠 𝗜 𝗧
      │  C══G   │    bioinformatics in a shell
      │   A══T  │
       ╲  T══A ╱
        ╰─────╯
      ╭┘       └╮
     ◉))       ((◉
BANNER
}

print_help() {
    cat <<'EOF'
Usage: run_agent.sh [OPTIONS] <COMMAND> [--task "prompt"]

INSTANCE COMMANDS:
  start             Start a persistent container instance
  stop              Stop the running instance
  status            Show instance status and active screen sessions

AGENT COMMANDS (instance must be running):
  claude            Attach interactive Claude Code session
  codex             Attach interactive Codex CLI session
  copilot           Attach interactive GitHub Copilot CLI session
  antigravity       Attach interactive Antigravity CLI session
  shell             Attach plain bash shell

SETUP COMMANDS (no instance needed):
  --setup           First-time setup: install agent CLIs into the store
  --auth AGENT      Authenticate an agent (opens browser); AGENT is
                    claude, codex, copilot, antigravity or gh (GitHub CLI)
  --migrate         Convert an old-layout ENVS_DIR to store + state
  --pull-image [TAG]
                    Download the image from a GitHub release and verify it.
                    TAG: a release tag (v5.0.0) or 'latest'. Default: the tag
                    of this checkout if it is on one, else the latest release.

OPTIONS:
  --task "..."      Run autonomous task (non-interactive)
  --task-id ID      Custom task ID for output directory naming
  --cpus N          Limit CPU cores (default: auto-detect)
  --memory NG       Limit memory in GB (default: auto-detect)
  --no-refs         Skip mounting references
  --dev             Development mode: lift the install guards for this run.
                    Sets HERMIT_ALLOW_INSTALL=1 so bare pip/conda/mamba
                    install (and htool) pass through. Use when developing
                    software in the container rather than analysing data.
  --dry-run         Show the singularity command without executing
  -h, --help        Show this help

ENVIRONMENT VARIABLES (data paths — set in .env):
  INPUT_DIRS          Comma-separated read-only data dirs    [REQUIRED]
  OUTPUT_DIR          Writable results directory              [REQUIRED]
  REFS_DIR            Reference genomes (read-only)           [optional]
  PROJECT_DIR         Project to work on: writable, start dir [optional]

ENVIRONMENT VARIABLES (internal — default to project subdirectories):
  WORKSPACE_DIR       Scratch/temp storage                    [./workspace]
  STORE_DIR           Installed software, shareable (/envs)   [./envs]
  STATE_DIR           Per-instance state  [${STORE_DIR}-state/${INSTANCE_NAME}]
  CONFIG_DIR          Agent credentials                       [./config]
  INSTANCE_NAME       Container instance name                 [hermit]

SHARED SOFTWARE:
  Instances with the same STORE_DIR share conda envs, pip packages and agent
  CLIs. Give an instance its own STORE_DIR to isolate it.
    INSTANCE_NAME=qc       STORE_DIR=/mnt/data/hermit-store ./run_agent.sh start
    INSTANCE_NAME=variants STORE_DIR=/mnt/data/hermit-store ./run_agent.sh start

PATH MAPPING:
  All directories are mounted at their ORIGINAL host paths inside the
  container. This means paths in logs, scripts, and output match the host
  exactly. Read-only protection is still kernel-enforced via :ro mounts.

  Example .env:
    INPUT_DIRS=/mnt/ceph/454_data,/mnt/ceph/shared_refs
    OUTPUT_DIR=/mnt/ceph/users/petr/results

  Inside container:
    /mnt/ceph/454_data          ← same path, read-only
    /mnt/ceph/users/petr/results ← same path, writable

MULTI-AGENT WORKFLOW:
  ./run_agent.sh start                    # Start instance
  ./run_agent.sh shell                    # Open bash, use screen inside
    screen -S agent1                      # New screen window
    claude --dangerously-skip-permissions # Run agent
    # Ctrl+A, C → new window
    screen -S agent2                      # Another agent
  ./run_agent.sh claude                   # Or attach directly
  ./run_agent.sh stop                     # When done

EXAMPLES:
  ./run_agent.sh start
  ./run_agent.sh claude
  ./run_agent.sh claude --cpus 4 --memory 32G
  ./run_agent.sh claude --task "Run FastQC on /mnt/ceph/454_data/run01/"
  ./run_agent.sh stop
EOF
}

# --- Parse arguments ---------------------------------------------------------
AGENT=""
MODE=""
TASK_PROMPT=""
TASK_ID=""
MOUNT_REFS=true
DRY_RUN=false
USER_CPUS=""
USER_MEMORY=""
ALLOW_INSTALL=false

while [[ $# -gt 0 ]]; do
    case $1 in
        start)
            MODE="start"; shift ;;
        stop)
            MODE="stop"; shift ;;
        status)
            MODE="status"; shift ;;
        claude|codex|copilot|antigravity|shell)
            MODE="interactive"; AGENT="$1"; shift ;;
        --setup)
            MODE="setup"; shift ;;
        --auth)
            MODE="auth"; AGENT="$2"; shift 2 ;;
        --migrate)
            MODE="migrate"; shift ;;
        --pull-image)
            MODE="pull-image"; shift
            if [[ $# -gt 0 && "$1" != -* ]]; then PULL_TAG="$1"; shift; fi ;;
        --task)
            MODE="autonomous"; TASK_PROMPT="$2"; shift 2 ;;
        --task-id)
            TASK_ID="$2"; shift 2 ;;
        --cpus)
            USER_CPUS="$2"; shift 2 ;;
        --memory)
            USER_MEMORY="$2"; shift 2 ;;
        --no-refs)
            MOUNT_REFS=false; shift ;;
        --dev)
            ALLOW_INSTALL=true; shift ;;
        --dry-run)
            DRY_RUN=true; shift ;;
        -h|--help)
            print_help; exit 0 ;;
        *)
            echo "Unknown option: $1"; print_help; exit 1 ;;
    esac
done

[[ -z "$MODE" ]] && { print_help; exit 1; }

# --- Resource detection ------------------------------------------------------
detect_resources() {
    local detected_cpus detected_mem_gb

    detected_cpus=$(nproc 2>/dev/null || echo 8)
    detected_mem_gb=$(awk '/MemTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo 2>/dev/null || echo 64)

    if [[ -n "$USER_CPUS" ]]; then
        AGENT_CPUS=$((USER_CPUS < detected_cpus ? USER_CPUS : detected_cpus))
    else
        AGENT_CPUS=$detected_cpus
    fi

    if [[ -n "$USER_MEMORY" ]]; then
        local req_mem
        req_mem=$(echo "$USER_MEMORY" | sed 's/[gGbB]*$//')
        AGENT_MEMORY=$((req_mem < detected_mem_gb ? req_mem : detected_mem_gb))
    else
        AGENT_MEMORY=$detected_mem_gb
    fi

    export AGENT_CPUS AGENT_MEMORY
}

# --- Helpers -----------------------------------------------------------------
check_data_paths() {
    if [[ -z "$INPUT_DIRS" ]]; then
        echo "Error: INPUT_DIRS is not set. Configure it in .env or environment."
        echo "  Example: INPUT_DIRS=/mnt/ceph/454_data"
        exit 1
    fi
    if [[ -z "$OUTPUT_DIR" ]]; then
        echo "Error: OUTPUT_DIR is not set. Configure it in .env or environment."
        echo "  Example: OUTPUT_DIR=/mnt/ceph/users/petr/results"
        exit 1
    fi
    if [[ -n "$PROJECT_DIR" && ! -d "$PROJECT_DIR" ]]; then
        echo "Error: PROJECT_DIR does not exist: $PROJECT_DIR"
        exit 1
    fi
    # Validate each input dir exists
    IFS=',' read -ra DIRS <<< "$INPUT_DIRS"
    for dir in "${DIRS[@]}"; do
        dir=$(echo "$dir" | xargs)  # trim whitespace
        if [[ ! -d "$dir" ]]; then
            echo "Error: INPUT_DIR does not exist: $dir"
            exit 1
        fi
    done
}

STORE_LAYOUT=2

store_is_legacy() {
    # Old layout: per-instance state lived inside ENVS_DIR, with no marker.
    [[ ! -f "${STORE_DIR}/STORE" ]] && {
        [[ -d "${STORE_DIR}/home" ]] || [[ -d "${STORE_DIR}/screens" ]] ||
        [[ -f "${STORE_DIR}/hermit.env" ]]
    }
}

check_store_layout() {
    if store_is_legacy; then
        echo "Error: store ${STORE_DIR} uses the old layout." >&2
        echo "  Run: ./run_agent.sh --migrate" >&2
        exit 1
    fi
}

ensure_dirs() {
    check_store_layout
    mkdir -p "$WORKSPACE_DIR" "$STORE_DIR" "$STATE_DIR" "$CONFIG_DIR"
    mkdir -p "${STORE_DIR}/conda/envs" "${STORE_DIR}/conda/pkgs" "${STORE_DIR}/pip"
    mkdir -p "${STORE_DIR}/local/bin" "${STORE_DIR}/local/lib" "${STORE_DIR}/local/include"
    mkdir -p "${STORE_DIR}/npm_global" "${STORE_DIR}/.instances"
    [[ -f "${STORE_DIR}/STORE" ]] || write_store_marker
    mkdir -p "${STATE_DIR}/screens" && chmod 700 "${STATE_DIR}/screens"
    mkdir -p "${STATE_DIR}/home"
    mkdir -p "$CLAUDE_CONFIG_DIR" "$CODEX_CONFIG_DIR" "$OPENAI_CONFIG_DIR"
    mkdir -p "$COPILOT_CONFIG_DIR" "$ANTIGRAVITY_CONFIG_DIR" "$GH_CONFIG_DIR"
    # Mount point for hermit's AGENTS.md inside the bound Codex home
    [[ -e "${CODEX_CONFIG_DIR}/AGENTS.md" ]] || touch "${CODEX_CONFIG_DIR}/AGENTS.md"
    [[ -n "$OUTPUT_DIR" ]] && mkdir -p "$OUTPUT_DIR"
    warn_workspace_leftovers
}

warn_workspace_leftovers() {
    # Before agent context moved to /etc/claude-code and ~/.codex, it was
    # mounted into the workspace. Stale copies there would load twice.
    local f found=()
    for f in CLAUDE.md AGENTS.md .claude/settings.json .codex/config.toml; do
        [[ -e "${WORKSPACE_DIR}/${f}" ]] && found+=("${WORKSPACE_DIR}/${f}")
    done
    if [[ ${#found[@]} -gt 0 ]]; then
        echo "Note: leftover agent files from an older hermit version in the workspace."
        echo "  They are no longer used and may load as outdated instructions. Remove:"
        printf '    rm %s\n' "${found[@]}"
    fi
}

write_store_marker() {
    {
        echo "layout=${STORE_LAYOUT}"
        echo "created=$(date -u +%Y-%m-%dT%H:%M:%S)"
    } > "${STORE_DIR}/STORE"
}

running_instances() {
    singularity instance list 2>/dev/null | awk 'NR > 1 {print $1}'
}

store_users() {
    # Running instances registered on this store. The registry is written at
    # start; entries of stopped instances are ignored, not removed.
    local name
    for entry in "${STORE_DIR}/.instances/"*; do
        [[ -f "$entry" ]] || continue
        name=$(basename "$entry")
        running_instances | grep -qxF "$name" && echo "$name"
    done
    return 0
}

build_binds() {
    local task_output="${1:-}"
    local fake_home="${STATE_DIR}/home"
    local binds=""

    # Project — same path, WRITABLE. Mounted first: later mounts (read-only
    # data, hermit directory) take precedence for paths inside it.
    if [[ -n "${PROJECT_DIR:-}" ]] && [[ -d "$PROJECT_DIR" ]]; then
        binds+="${PROJECT_DIR}:${PROJECT_DIR}:rw"
        # hermit cloned inside the project: keep its scripts, hooks and
        # agent instructions read-only. Workspace and state are re-mounted
        # writable below.
        if [[ "$SCRIPT_DIR/" == "$PROJECT_DIR"/* ]]; then
            binds+=",${SCRIPT_DIR}:${SCRIPT_DIR}:ro"
        fi
    fi

    # Data mounts — same path inside and outside container
    if [[ -n "$INPUT_DIRS" ]]; then
        IFS=',' read -ra DIRS <<< "$INPUT_DIRS"
        for dir in "${DIRS[@]}"; do
            dir=$(echo "$dir" | xargs)
            [[ -n "$binds" ]] && binds+=","
            binds+="${dir}:${dir}:ro"
        done
    fi

    # Output — same path, writable
    if [[ -n "$task_output" ]]; then
        [[ -n "$binds" ]] && binds+=","
        binds+="${task_output}:${task_output}:rw"
    elif [[ -n "$OUTPUT_DIR" ]]; then
        [[ -n "$binds" ]] && binds+=","
        binds+="${OUTPUT_DIR}:${OUTPUT_DIR}:rw"
    fi

    # Workspace — same path
    [[ -n "$binds" ]] && binds+=","
    binds+="${WORKSPACE_DIR}:${WORKSPACE_DIR}:rw"

    # Persistent software (possibly shared) and per-instance screen sockets
    binds+=",${STORE_DIR}:/envs:rw"
    binds+=",${STATE_DIR}/screens:/state/screens:rw"

    # Reference genomes — same path, read-only
    if [[ "$MOUNT_REFS" == true ]] && [[ -n "${REFS_DIR:-}" ]] && [[ -d "$REFS_DIR" ]]; then
        binds+=",${REFS_DIR}:${REFS_DIR}:ro"
    fi

    # Fake home again, in case the hermit directory (read-only above) holds it
    binds+=",${fake_home}:${fake_home}:rw"

    # Agent credentials — mounted into the fake home
    binds+=",${CLAUDE_CONFIG_DIR}:${fake_home}/.claude:rw"
    binds+=",${CODEX_CONFIG_DIR}:${fake_home}/.codex:rw"
    binds+=",${OPENAI_CONFIG_DIR}:${fake_home}/.config/openai:rw"
    binds+=",${COPILOT_CONFIG_DIR}:${fake_home}/.copilot:rw"
    binds+=",${ANTIGRAVITY_CONFIG_DIR}:${fake_home}/.gemini:rw"
    binds+=",${GH_CONFIG_DIR}:${fake_home}/.config/gh:rw"

    # Agent context and settings, mounted at system-wide locations so they
    # apply whatever directory the agent starts in (see
    # docs/design/project-start-dir.md). Claude Code reads /etc/claude-code;
    # Codex reads /etc/codex/config.toml and $CODEX_HOME/AGENTS.md.
    [[ -f "${SCRIPT_DIR}/CLAUDE.md" ]] && \
        binds+=",${SCRIPT_DIR}/CLAUDE.md:/etc/claude-code/CLAUDE.md:ro"
    [[ -f "${SCRIPT_DIR}/AGENTS.md" ]] && \
        binds+=",${SCRIPT_DIR}/AGENTS.md:${fake_home}/.codex/AGENTS.md:ro"

    # Agent wrapper scripts and hooks
    local agent_dir="${SCRIPT_DIR}/agent"
    if [[ -d "$agent_dir" ]]; then
        binds+=",${agent_dir}/bin:/opt/hermit/bin:ro"
        binds+=",${agent_dir}/hooks:/opt/hermit/hooks:ro"
        [[ -f "${agent_dir}/settings.json" ]] && \
            binds+=",${agent_dir}/settings.json:/etc/claude-code/managed-settings.json:ro"
        [[ -f "${agent_dir}/codex-config.toml" ]] && \
            binds+=",${agent_dir}/codex-config.toml:/etc/codex/config.toml:ro"
    fi

    echo "$binds"
}

write_env_file() {
    # Write runtime environment as a simple KEY=VAL file.
    # Used with singularity --env-file for reliable env injection.
    # Lives in STATE_DIR, which is not mounted: it may hold API keys.
    local env_file="${STATE_DIR}/hermit.env"

    # Write line by line to avoid heredoc expansion issues with set -euo pipefail
    : > "$env_file"
    chmod 600 "$env_file"
    echo "HERMIT_INSTANCE=${INSTANCE_NAME}"              >> "$env_file"
    echo "AGENT_CPUS=${AGENT_CPUS:-8}"                  >> "$env_file"
    echo "AGENT_MEMORY=${AGENT_MEMORY:-64}"              >> "$env_file"
    echo "DATA_INPUT_DIRS=${INPUT_DIRS:-}"               >> "$env_file"
    echo "DATA_OUTPUT_DIR=${OUTPUT_DIR:-}"                >> "$env_file"
    echo "DATA_REFS_DIR=${REFS_DIR:-}"                    >> "$env_file"
    echo "HERMIT_WORKSPACE=${WORKSPACE_DIR}"              >> "$env_file"
    echo "HERMIT_PROJECT_DIR=${PROJECT_DIR:-}"            >> "$env_file"
    echo "CONDA_ENVS_PATH=/envs/conda/envs"              >> "$env_file"
    echo "CONDA_PKGS_DIRS=/envs/conda/pkgs"              >> "$env_file"
    echo "LD_LIBRARY_PATH=/envs/local/lib"                >> "$env_file"
    echo "NPM_CONFIG_PREFIX=/envs/npm_global"             >> "$env_file"
    echo "SCREENDIR=/state/screens"                        >> "$env_file"
    echo "PATH=/opt/hermit/bin:/envs/npm_global/bin:/envs/local/bin:/opt/node/bin:/opt/envs/pydata/bin:/opt/envs/biotools/bin:/envs/pip/bin:/opt/conda/bin:/usr/local/bin:/usr/bin:/bin" >> "$env_file"
    echo "TERM=${TERM:-xterm-256color}"                   >> "$env_file"
    echo "LANG=C.UTF-8"                                   >> "$env_file"
    echo "LC_ALL=C.UTF-8"                                 >> "$env_file"

    # Development mode: lift install guards (--dev). Both the Claude PreToolUse
    # hook and the conda/pip/mamba shell wrappers honour this variable.
    #
    # PIP_TARGET/PYTHONPATH pin pip to the persistent /envs/pip prefix, which is
    # what analysis mode wants. In dev mode they break venv workflows:
    # PIP_TARGET redirects installs made inside an active venv to /envs/pip, and
    # PYTHONPATH precedes venv site-packages, so /envs/pip copies shadow them.
    # Without them, pip installs into the active venv (or ~/.local if none).
    if [[ "${ALLOW_INSTALL:-false}" == true ]]; then
        echo "HERMIT_ALLOW_INSTALL=1"                     >> "$env_file"
    else
        echo "PIP_TARGET=/envs/pip"                       >> "$env_file"
        echo "PYTHONPATH=/envs/pip"                       >> "$env_file"
    fi

    # API keys (only if set)
    [[ -n "${ANTHROPIC_API_KEY:-}" ]] && \
        echo "ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY}" >> "$env_file"
    [[ -n "${OPENAI_API_KEY:-}" ]] && \
        echo "OPENAI_API_KEY=${OPENAI_API_KEY}" >> "$env_file"
    [[ -n "${GH_TOKEN:-}" ]] && \
        echo "GH_TOKEN=${GH_TOKEN}" >> "$env_file"

    # git over HTTPS authenticates through gh (login from --auth gh or
    # GH_TOKEN). Set by environment so no .gitconfig is written per instance.
    echo "GIT_CONFIG_COUNT=1"                             >> "$env_file"
    echo "GIT_CONFIG_KEY_0=credential.https://github.com.helper" >> "$env_file"
    echo "GIT_CONFIG_VALUE_0='!gh auth git-credential'"   >> "$env_file"

    # Commit identity (optional). Quoted: names contain spaces.
    if [[ -n "${GIT_AUTHOR_NAME:-}" ]]; then
        echo "GIT_AUTHOR_NAME='${GIT_AUTHOR_NAME}'"       >> "$env_file"
        echo "GIT_COMMITTER_NAME='${GIT_AUTHOR_NAME}'"    >> "$env_file"
    fi
    if [[ -n "${GIT_AUTHOR_EMAIL:-}" ]]; then
        echo "GIT_AUTHOR_EMAIL=${GIT_AUTHOR_EMAIL}"       >> "$env_file"
        echo "GIT_COMMITTER_EMAIL=${GIT_AUTHOR_EMAIL}"    >> "$env_file"
    fi

    echo "  Env file written: $env_file ($(wc -l < "$env_file") lines)"
}

start_dir() {
    # Where shell and agents start: the project if set, else the workspace.
    echo "${PROJECT_DIR:-$WORKSPACE_DIR}"
}

instance_running() {
    # Exact match: 'hermit' must not match 'hermit-asm'
    running_instances | grep -qxF "$INSTANCE_NAME"
}

run_in_instance() {
    # Execute a command inside the running instance
    "$@"
}

# --- Modes -------------------------------------------------------------------

do_start() {
    if instance_running; then
        echo "Instance '$INSTANCE_NAME' is already running."
        echo "Use './run_agent.sh claude' to attach, or './run_agent.sh stop' first."
        exit 0
    fi
    echo "Preparing to start instance '$INSTANCE_NAME'..."
    check_data_paths
    echo "Data paths validated."
    ensure_dirs
    echo "Required directories ensured."
    detect_resources
    echo "Resources detected: ${AGENT_CPUS} CPUs, ${AGENT_MEMORY} GB RAM."


    local binds
    echo "Building bind mounts..."
    binds=$(build_binds "")
    echo "Writing environment file..."
    write_env_file

    echo "Environment file written to ${STATE_DIR}/hermit.env"

    local fake_home="${STATE_DIR}/home"

    echo "=== Starting instance: $INSTANCE_NAME ==="
    echo "Input:      $INPUT_DIRS (READ-ONLY, same paths inside)"
    echo "Output:     $OUTPUT_DIR (same path inside)"
    echo "Workspace:  $(readlink -f "$WORKSPACE_DIR")"
    echo "Software:   ${STORE_DIR} → /envs"
    echo "State:      ${STATE_DIR}"
    local others
    others=$(store_users | grep -vxF "$INSTANCE_NAME" | paste -sd' ' -) || true
    [[ -n "$others" ]] && echo "            store shared with running: $others"
    echo "Config:     $(readlink -f "$CONFIG_DIR")"
    [[ "$MOUNT_REFS" == true ]] && [[ -n "${REFS_DIR:-}" ]] && [[ -d "$REFS_DIR" ]] && \
        echo "References: $REFS_DIR (READ-ONLY, same path inside)"
    [[ -n "${PROJECT_DIR:-}" ]] && [[ -d "$PROJECT_DIR" ]] && \
        echo "Project:    $PROJECT_DIR (WRITABLE, same path inside)"
    echo "Resources:  ${AGENT_CPUS} CPUs, ${AGENT_MEMORY} GB RAM"
    [[ "${ALLOW_INSTALL:-false}" == true ]] && \
        echo "Guards:     OFF — install guards lifted (--dev); installs are unrestricted"
    echo ""

    local env_file="${STATE_DIR}/hermit.env"
    local cmd=(singularity instance start
        --cleanenv
        --env-file "$env_file"
        --no-home
        --home "$fake_home"
        --bind "$binds"
        "$SIF_IMAGE" "$INSTANCE_NAME")

    echo "Image:      $SIF_IMAGE"
    echo "Env file:   ${env_file}"
    echo "Bind mounts:"
    IFS=',' read -ra MOUNTS <<< "$binds"
    for m in "${MOUNTS[@]}"; do
        echo "  $m"
    done
    echo ""

    if [[ "$DRY_RUN" == true ]]; then
        echo "DRY RUN:"
        echo "${cmd[@]}"
        return 0
    fi

    echo "Starting singularity instance..."
    if ! "${cmd[@]}" 2>&1; then
        echo ""
        echo "ERROR: Failed to start instance '$INSTANCE_NAME'."
        echo ""
        echo "Troubleshooting:"
        echo "  - Check that the image exists: ls -l $SIF_IMAGE"
        echo "  - Check that all bind paths exist"
        echo "  - Try: singularity instance list"
        echo "  - Try running directly: singularity exec --bind \"$binds\" $SIF_IMAGE echo ok"
        exit 1
    fi

    # Verify instance is actually running
    if ! instance_running; then
        echo ""
        echo "ERROR: Instance started but is not running. It may have exited immediately."
        echo "Try running manually to see the error:"
        echo "  singularity exec --bind \"$binds\" $SIF_IMAGE bash"
        exit 1
    fi

    # Register on the store so 'status' and '--migrate' can find store users
    {
        echo "state=${STATE_DIR}"
        echo "image=$(realpath "$SIF_IMAGE")"
        echo "started=$(date -u +%Y-%m-%dT%H:%M:%S)"
    } > "${STORE_DIR}/.instances/${INSTANCE_NAME}"

    echo "Instance '$INSTANCE_NAME' started successfully."
    echo ""
    echo "Next steps:"
    echo "  ./run_agent.sh claude          # Attach Claude Code"
    echo "  ./run_agent.sh codex           # Attach Codex CLI"
    echo "  ./run_agent.sh copilot         # Attach GitHub Copilot CLI"
    echo "  ./run_agent.sh antigravity     # Attach Antigravity CLI"
    echo "  ./run_agent.sh shell           # Attach bash (use screen inside)"
    echo "  ./run_agent.sh stop            # Stop instance"
}

do_stop() {
    if ! instance_running; then
        echo "Instance '$INSTANCE_NAME' is not running."
        exit 0
    fi
    echo "Stopping instance '$INSTANCE_NAME'..."
    singularity instance stop "$INSTANCE_NAME"
    echo "Stopped."
}

do_status() {
    echo "=== Singularity instances ==="
    singularity instance list 2>/dev/null || echo "  (none)"
    echo ""
    echo "=== Store ==="
    echo "Store:  ${STORE_DIR}"
    echo "State:  ${STATE_DIR}"
    if store_is_legacy; then
        echo "Layout: old (run ./run_agent.sh --migrate)"
    else
        echo "Running instances on this store: $(store_users | paste -sd' ' -)"
    fi
    echo ""
    if instance_running; then
        echo "=== Screen sessions inside $INSTANCE_NAME ==="
        singularity exec --env-file "${STATE_DIR}/hermit.env" \
            "instance://${INSTANCE_NAME}" screen -ls 2>/dev/null || echo "  (none)"
    fi
}

do_setup() {
    echo "=== First-time setup: agent CLIs ==="
    ensure_dirs
    detect_resources

    local fake_home="${STATE_DIR}/home"
    # Bind fake_home at its own path so HOME resolves inside the container.
    # Without this, --home sets HOME to a nonexistent path and npm fails
    # trying to mkdir '/home/petr' while creating its cache.
    local binds="${STORE_DIR}:/envs:rw,${fake_home}:${fake_home}:rw"
    write_env_file

    local env_file="${STATE_DIR}/hermit.env"
    singularity exec \
        --cleanenv \
        --env-file "$env_file" \
        --no-home --home "$fake_home" \
        --bind "$binds" \
        "$SIF_IMAGE" \
        bash -c '
        set -e

        echo "--- Installing Claude Code ---"
        npm install -g @anthropic-ai/claude-code
        echo "Claude Code: $(claude --version 2>/dev/null || echo installed)"

        echo ""
        echo "--- Installing Codex CLI ---"
        npm install -g @openai/codex
        echo "Codex CLI: $(codex --version 2>/dev/null || echo installed)"

        echo ""
        echo "--- Installing GitHub Copilot CLI ---"
        npm install -g @github/copilot
        echo "GitHub Copilot CLI: $(copilot --version 2>/dev/null || echo installed)"

        echo ""
        echo "--- Installing Antigravity CLI ---"
        # agy is a single binary; install it into the store, not into $HOME,
        # so every instance on the store finds it on PATH.
        curl -fsSL https://antigravity.google/cli/install.sh \
            | bash -s -- --dir /envs/local/bin
        echo "Antigravity CLI: $(agy --version 2>/dev/null || echo installed)"

        echo ""
        echo "--- Creating persistent directories ---"
        mkdir -p /envs/conda/envs /envs/conda/pkgs /envs/pip /envs/R_libs
        mkdir -p /envs/local/bin /envs/local/lib /envs/local/include

        echo ""
        echo "========================================="
        echo "  Setup complete!"
        echo "  Next steps:"
        echo "    ./run_agent.sh --auth claude"
        echo "    ./run_agent.sh --auth codex"
        echo "    ./run_agent.sh --auth copilot"
        echo "    ./run_agent.sh --auth antigravity"
        echo "    ./run_agent.sh --auth gh        # optional, GitHub CLI"
        echo "========================================="
    '
}

do_auth() {
    echo "=== Authenticating: $AGENT ==="
    echo ""
    echo "This will open a browser on the host for OAuth login."
    echo "Credentials are stored in: $CONFIG_DIR"
    echo ""
    ensure_dirs
    detect_resources

    local binds="${STORE_DIR}:/envs:rw"
    local fake_home="${STATE_DIR}/home"
    binds+=",${CLAUDE_CONFIG_DIR}:${fake_home}/.claude:rw"
    binds+=",${CODEX_CONFIG_DIR}:${fake_home}/.codex:rw"
    binds+=",${OPENAI_CONFIG_DIR}:${fake_home}/.config/openai:rw"
    binds+=",${COPILOT_CONFIG_DIR}:${fake_home}/.copilot:rw"
    binds+=",${ANTIGRAVITY_CONFIG_DIR}:${fake_home}/.gemini:rw"
    binds+=",${GH_CONFIG_DIR}:${fake_home}/.config/gh:rw"
    write_env_file
    local env_file="${STATE_DIR}/hermit.env"

    case $AGENT in
        claude)
            echo "Running: claude login"
            echo "Select 'Claude account with subscription' when prompted."
            echo ""
            singularity exec --cleanenv --env-file "$env_file" --no-home --home "$fake_home" --bind "$binds" "$SIF_IMAGE" claude
            ;;
        codex)
            echo "Running: codex (will prompt for ChatGPT login)"
            echo "Select 'Sign in with ChatGPT' when prompted."
            echo ""
            singularity exec --cleanenv --env-file "$env_file" --no-home --home "$fake_home" --bind "$binds" "$SIF_IMAGE" codex
            ;;
        copilot)
            echo "Running: copilot login"
            echo "Complete the device-code flow when prompted."
            echo ""
            singularity exec --cleanenv --env-file "$env_file" --no-home --home "$fake_home" --bind "$binds" "$SIF_IMAGE" copilot login
            ;;
        antigravity)
            echo "Running: agy"
            echo "Open the URL shown in the terminal and complete the sign-in flow."
            echo ""
            singularity exec --cleanenv --env-file "$env_file" --no-home --home "$fake_home" --bind "$binds" "$SIF_IMAGE" agy
            ;;
        gh|github)
            echo "Running: gh auth login"
            echo "Choose HTTPS when asked for the git protocol. Prefer a"
            echo "fine-grained token limited to the repositories the agent needs."
            echo ""
            singularity exec --cleanenv --env-file "$env_file" --no-home --home "$fake_home" --bind "$binds" "$SIF_IMAGE" \
                gh auth login --hostname github.com --git-protocol https
            ;;
        *)
            echo "Unknown agent: $AGENT (use 'claude', 'codex', 'copilot', 'antigravity', or 'gh')"
            exit 1
            ;;
    esac
}

do_migrate() {
    # Convert an old-layout ENVS_DIR: move per-instance state (home, screens)
    # out of the store into STATE_DIR. See docs/design/shared-envs.md.
    if ! store_is_legacy; then
        echo "Store ${STORE_DIR} already uses the current layout. Nothing to do."
        return 0
    fi

    # Old stores have no instance registry. Any running instance started from
    # this checkout's image, or under this name, may have the store mounted.
    local image busy
    image=$(realpath "$SIF_IMAGE")
    busy=$(singularity instance list 2>/dev/null | \
        awk -v img="$image" -v name="$INSTANCE_NAME" \
            'NR > 1 && ($1 == name || $NF == img) {print $1}' | paste -sd' ' -)
    if [[ -n "$busy" ]]; then
        echo "Error: stop these instances before migrating: $busy" >&2
        exit 1
    fi

    local d
    for d in home screens; do
        if [[ -d "${STORE_DIR}/${d}" && -e "${STATE_DIR}/${d}" ]]; then
            echo "Error: both ${STORE_DIR}/${d} and ${STATE_DIR}/${d} exist." >&2
            echo "  Resolve by hand, then rerun --migrate." >&2
            exit 1
        fi
    done

    echo "Migrating ${STORE_DIR}"
    echo "  state → ${STATE_DIR}"
    mkdir -p "$STATE_DIR"
    for d in home screens; do
        if [[ -d "${STORE_DIR}/${d}" ]]; then
            mv "${STORE_DIR}/${d}" "${STATE_DIR}/${d}"
            echo "  moved ${d}/"
        fi
    done
    if [[ -f "${STORE_DIR}/hermit.env" ]]; then
        rm -f "${STORE_DIR}/hermit.env"
        echo "  removed hermit.env (regenerated at start)"
    fi

    # Old setup installed agy under $HOME/.local/bin and symlinked it from the
    # store; move the binary into the store so other instances can run it.
    local agy_old="${STATE_DIR}/home/.local/bin/agy"
    if [[ -f "$agy_old" && ! -L "$agy_old" ]]; then
        rm -f "${STORE_DIR}/local/bin/agy"
        mv "$agy_old" "${STORE_DIR}/local/bin/agy"
        echo "  moved agy into ${STORE_DIR}/local/bin"
    fi

    mkdir -p "${STORE_DIR}/.instances"
    write_store_marker
    echo "Done. Start with: ./run_agent.sh start"
}

do_pull_image() {
    # Download bioinfo-agent.sif from a GitHub release, check its SHA-256,
    # keep the current image as *-previous.sif. See docs/design/release-image.md.
    local tag="${PULL_TAG:-}"
    if [[ -z "$tag" ]]; then
        tag=$(git -C "$SCRIPT_DIR" describe --tags --exact-match 2>/dev/null || true)
        [[ -n "$tag" ]] && echo "Checkout is at tag $tag."
    fi
    if [[ -z "$tag" || "$tag" == latest ]]; then
        tag=$(curl -fsSL "https://api.github.com/repos/${HERMIT_REPO}/releases/latest" \
            | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1) || true
        if [[ -z "$tag" ]]; then
            echo "Error: could not find a release of ${HERMIT_REPO}." >&2
            exit 1
        fi
        echo "Latest release: $tag"
    fi

    local base="https://github.com/${HERMIT_REPO}/releases/download/${tag}"
    local part="${SIF_IMAGE}.part"
    local expected actual
    expected=$(curl -fsSL "${base}/bioinfo-agent.sif.sha256" | awk '{print $1}') || true
    if [[ -z "$expected" ]]; then
        echo "Error: release ${tag} has no bioinfo-agent.sif.sha256." >&2
        echo "  Releases: https://github.com/${HERMIT_REPO}/releases" >&2
        exit 1
    fi

    echo "Downloading ${base}/bioinfo-agent.sif"
    # -C - resumes an interrupted download; the checksum catches a stale part.
    curl -fL --retry 3 -C - --progress-bar -o "$part" "${base}/bioinfo-agent.sif"
    actual=$(sha256sum "$part" | awk '{print $1}')
    if [[ "$actual" != "$expected" ]]; then
        echo "Error: checksum mismatch; removed the download. Run again." >&2
        rm -f "$part"
        exit 1
    fi
    echo "Checksum OK."

    if [[ -f "$SIF_IMAGE" ]]; then
        mv "$SIF_IMAGE" "${SIF_IMAGE%.sif}-previous.sif"
        echo "Previous image kept as ${SIF_IMAGE%.sif}-previous.sif"
    fi
    mv "$part" "$SIF_IMAGE"
    singularity exec "$SIF_IMAGE" cat /opt/hermit-image.txt 2>/dev/null || true
    if instance_running; then
        echo "Instance '$INSTANCE_NAME' still runs the previous image."
        echo "  Restart it: ./run_agent.sh stop && ./run_agent.sh start"
    fi
}

do_interactive() {
    check_store_layout
    if ! instance_running; then
        echo "Instance '$INSTANCE_NAME' is not running. Starting it first..."
        do_start
        echo ""
    fi

    # Ensure env file is up to date for exec calls
    detect_resources
    write_env_file
    local env_file="${STATE_DIR}/hermit.env"

    [[ "${ALLOW_INSTALL:-false}" == true ]] && \
        echo "Dev mode: install guards are OFF (HERMIT_ALLOW_INSTALL=1)."

    case ${AGENT:-shell} in
        claude)
            echo "Attaching Claude Code to instance '$INSTANCE_NAME'..."
            echo "=================================================="
            singularity exec --cleanenv --env-file "$env_file" \
                --pwd "$(start_dir)" \
                "instance://${INSTANCE_NAME}" \
                claude --dangerously-skip-permissions
            ;;
        codex)
            echo "Attaching Codex CLI to instance '$INSTANCE_NAME'..."
            echo "=================================================="
            singularity exec --cleanenv --env-file "$env_file" \
                --pwd "$(start_dir)" \
                "instance://${INSTANCE_NAME}" \
                codex-wrapper --dangerously-bypass-approvals-and-sandbox
            ;;
        copilot)
            echo "Attaching GitHub Copilot CLI to instance '$INSTANCE_NAME'..."
            echo "=================================================="
            singularity exec --cleanenv --env-file "$env_file" \
                --pwd "$(start_dir)" \
                "instance://${INSTANCE_NAME}" \
                copilot
            ;;
        antigravity)
            echo "Attaching Antigravity CLI to instance '$INSTANCE_NAME'..."
            echo "=================================================="
            singularity exec --cleanenv --env-file "$env_file" \
                --pwd "$(start_dir)" \
                "instance://${INSTANCE_NAME}" \
                agy
            ;;
        shell)
            echo "Attaching bash to instance '$INSTANCE_NAME'..."
            echo "Use 'screen' to manage multiple agents."
            echo "  screen -S myagent          # New screen session"
            echo "  claude --dangerously-skip-permissions"
            echo "  Ctrl+A, D                  # Detach"
            echo "  screen -r myagent          # Reattach"
            echo "=================================================="
            singularity exec --cleanenv --env-file "$env_file" \
                --pwd "$(start_dir)" \
                "instance://${INSTANCE_NAME}" \
                bash
            ;;
    esac
}

do_autonomous() {
    [[ -z "$AGENT" ]] && { echo "Error: specify agent (claude or codex)"; exit 1; }
    [[ -z "$TASK_PROMPT" ]] && { echo "Error: --task requires a prompt"; exit 1; }
    check_store_layout

    if ! instance_running; then
        echo "Instance '$INSTANCE_NAME' is not running. Starting it first..."
        do_start
        echo ""
    fi

    detect_resources
    write_env_file
    local env_file="${STATE_DIR}/hermit.env"

    # Create task-specific output directory
    [[ -z "$TASK_ID" ]] && TASK_ID="task_$(date +%Y%m%d_%H%M%S)_${AGENT}"
    TASK_OUTPUT_DIR="${OUTPUT_DIR}/${TASK_ID}"
    mkdir -p "$TASK_OUTPUT_DIR"

    LOG_FILE="${TASK_OUTPUT_DIR}/session.log"

    echo "=== Autonomous task: $TASK_ID ==="
    echo "Agent:     $AGENT"
    echo "Prompt:    $TASK_PROMPT"
    echo "Output:    $TASK_OUTPUT_DIR"
    echo "Resources: ${AGENT_CPUS} CPUs, ${AGENT_MEMORY} GB RAM"
    echo "Log:       $LOG_FILE"
    echo ""

    FULL_PROMPT="$(agent_context)

TASK:
${TASK_PROMPT}"

    case $AGENT in
        claude)
            singularity exec --cleanenv --env-file "$env_file" \
                --pwd "$(start_dir)" \
                "instance://${INSTANCE_NAME}" \
                claude --dangerously-skip-permissions \
                -p "$(printf '%s' "$FULL_PROMPT")" \
                2>&1 | tee "$LOG_FILE"
            ;;
        codex)
            singularity exec --cleanenv --env-file "$env_file" \
                --pwd "$(start_dir)" \
                "instance://${INSTANCE_NAME}" \
                codex-wrapper --dangerously-bypass-approvals-and-sandbox \
                --quiet "$(printf '%s' "$FULL_PROMPT")" \
                2>&1 | tee "$LOG_FILE"
            ;;
        *)
            echo "Unknown agent: $AGENT"; exit 1 ;;
    esac

    echo ""
    echo "=== Task $TASK_ID complete ==="
    echo "Results: $TASK_OUTPUT_DIR"
    [[ -f "${TASK_OUTPUT_DIR}/SUMMARY.md" ]] && {
        echo ""
        echo "--- Summary ---"
        cat "${TASK_OUTPUT_DIR}/SUMMARY.md"
    }
}

# Context prompt for autonomous tasks
agent_context() {
    cat <<CONTEXT
You are running inside a sandboxed Singularity container as a bioinformatics data analyst.

RESOURCE BUDGET:
  CPUs:   ${AGENT_CPUS}
  Memory: ${AGENT_MEMORY} GB
  Leave 1 CPU and ~25% memory for the system.

DATA PATHS (same as host — logs and scripts are portable):
  Input (READ-ONLY):  ${INPUT_DIRS}
  Output (writable):  ${OUTPUT_DIR}
  References (ro):    ${REFS_DIR:-not mounted}
  Workspace:          ${WORKSPACE_DIR}

I/O STRATEGY:
  Input and output are on the same physical drive — avoid unnecessary copies.
  Use ${WORKSPACE_DIR} ONLY for temporary intermediates (sorting, scratch).
  Write final results directly to ${OUTPUT_DIR}.

SOFTWARE:
  Baked-in: samtools, bcftools, bedtools, bwa, minimap2, fastqc, multiqc, trimmomatic
  Python:   pandas, numpy, scipy, scikit-learn, matplotlib, seaborn, pysam, cyvcf2
  Run 'henv' for full inventory with versions.

  To find or install a tool:  htool <name>
  To log an analysis step:    hlog "description" "command"
  To list environments:       henv
  To generate summary:        hsummary

  Do NOT use bare conda/pip/mamba install — use htool instead.
  Exception: mamba create -p /envs/conda/envs/NAME for multi-package envs.
  /envs may be shared with other instances: never recreate or modify an
  existing env; create one under a new name instead.

RULES:
  1. NEVER write to input or reference directories (kernel-enforced read-only)
  2. All final results go to ${OUTPUT_DIR}
  3. Clean up ${WORKSPACE_DIR} when done
  4. Write ${OUTPUT_DIR}/SUMMARY.md when finished
CONTEXT
}

# --- Main --------------------------------------------------------------------
print_banner
echo ""

case $MODE in
    start)       do_start ;;
    stop)        do_stop ;;
    status)      do_status ;;
    setup)       do_setup ;;
    auth)        do_auth ;;
    migrate)     do_migrate ;;
    pull-image)  do_pull_image ;;
    interactive) do_interactive ;;
    autonomous)  do_autonomous ;;
esac
