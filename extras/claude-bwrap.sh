#!/usr/bin/env bash
# Run Claude Code in a bubblewrap sandbox: system files and data directories
# read-only, one project directory writable, host home hidden.
#
# Usage: claude-bwrap.sh -p PROJECT_DIR [-r RO_DIR]... [-- CLAUDE_ARGS...]
# Example:
#   claude-bwrap.sh -p ~/projects/wheat -r /mnt/ceph/wheat_raw \
#       -r /mnt/ceph/references -- --dangerously-skip-permissions
set -euo pipefail

usage() { sed -n '5,9p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

project=""
ro_args=()
while [[ $# -gt 0 ]]; do
    case $1 in
        -p) project=$(realpath "$2"); shift 2 ;;
        -r) d=$(realpath "$2"); ro_args+=(--ro-bind "$d" "$d"); shift 2 ;;
        --) shift; break ;;
        -h|--help) usage ;;
        *) usage ;;
    esac
done
[[ -n "$project" && -d "$project" ]] || usage

claude_bin=$(command -v claude) || { echo "claude not found on PATH" >&2; exit 1; }

# Claude Code state must stay writable: login, settings, session history.
mkdir -p "$HOME/.claude"
touch "$HOME/.claude.json"

# Native installer puts versions in ~/.local/share/claude; an npm install
# under /usr is already covered by the /usr bind.
install_args=()
[[ -d "$HOME/.local/share/claude" ]] && \
    install_args+=(--ro-bind "$HOME/.local/share/claude" "$HOME/.local/share/claude")

exec bwrap \
    --ro-bind /usr /usr \
    --symlink usr/bin /bin \
    --symlink usr/sbin /sbin \
    --symlink usr/lib /lib \
    --symlink usr/lib64 /lib64 \
    --ro-bind /etc /etc \
    --ro-bind-try /run/systemd/resolve /run/systemd/resolve \
    --proc /proc \
    --dev /dev \
    --tmpfs /tmp \
    --tmpfs "$HOME" \
    "${install_args[@]}" \
    --ro-bind "$claude_bin" "$HOME/.local/bin/claude" \
    --bind "$HOME/.claude" "$HOME/.claude" \
    --bind "$HOME/.claude.json" "$HOME/.claude.json" \
    "${ro_args[@]}" \
    --bind "$project" "$project" \
    --chdir "$project" \
    --unshare-pid --unshare-ipc --unshare-uts \
    --die-with-parent \
    --setenv PATH "$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin" \
    --setenv DISABLE_AUTOUPDATER 1 \
    "$HOME/.local/bin/claude" "$@"
