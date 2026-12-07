#!/usr/bin/env bash
#
# Rebuild the project environment (`.venv`) from nothing, on uv's own build of
# a chosen Python, and keep what the old environment had: the `cuda` extra, the
# GPU build of ONNX Runtime, and speech output. Then restart murmly.service if
# it runs from this checkout. Linux only.
#
#   scripts/rebuild-environment.sh                  # Python 3.14
#   scripts/rebuild-environment.sh --python 3.15    # once uv.lock installs there
#   scripts/rebuild-environment.sh --check          # report only, change nothing
#
# This is the repair for an environment whose interpreter changed under it: a
# distribution upgrade that replaces `/usr/bin/python3` leaves `.venv` pointing
# at the new version, which cannot see the old version's packages, and the
# service fails with "No module named 'murmly'". `setup.sh upgrade` cannot
# repair that, because it reuses an existing `.venv` as it is. Why, and why the
# default is 3.14: docs/agent-notes/rebuilding-the-environment-after-a-python-upgrade.md
#
# The old environment is moved aside to `.venv.py<version>-<date>`, never
# deleted, so it is still there if the rebuild fails; the script then says what
# it left and how to run again. Remove it yourself once murmly works again.

set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO
readonly VENV="$REPO/.venv"
readonly UNIT="murmly.service"

PYTHON_REQUEST="3.14"
CHECK_ONLY=0
WATCH_SECONDS=30

# Where the old environment went once it has been moved, and whether the
# service was stopped. Read by the exit trap, so a failure part way through
# still says what state it left.
ASIDE=""
SERVICE_STOPPED=0

# ---------------------------------------------------------------- output ----

if [ -t 1 ]; then
    BOLD=$'\e[1m'; DIM=$'\e[2m'; RED=$'\e[31m'; YELLOW=$'\e[33m'; RESET=$'\e[0m'
else
    BOLD=''; DIM=''; RED=''; YELLOW=''; RESET=''
fi

step() { printf '\n%s==>%s %s\n' "$BOLD" "$RESET" "$*"; }
info() { printf '    %s\n' "$*"; }
note() { printf '    %s%s%s\n' "$DIM" "$*" "$RESET"; }
warn() { printf '    %sWarning:%s %s\n' "$YELLOW" "$RESET" "$*" >&2; }
fail() { printf '\n%sError:%s %s\n' "$RED" "$RESET" "$*" >&2; exit 1; }

usage() {
    cat <<'USAGE'
Usage: scripts/rebuild-environment.sh [options]

Move the project environment aside and build a new one on uv's own Python,
keeping the GPU runtime, the GPU build of ONNX Runtime, and speech output if
the old environment had them. Restarts murmly.service when it runs from this
checkout.

Options:
      --python VERSION   The Python to build on. Default: 3.14. uv downloads
                         its own build of it if this machine has none.
      --check            Only check that the locked packages install on that
                         Python, and say what would be kept. Changes nothing.
      --watch SECONDS    How long to watch the service after the restart.
                         Default: 30.
  -h, --help             This message.
USAGE
}

# ------------------------------------------------------------ discovery -----

have() { command -v "$1" >/dev/null 2>&1; }

murmly() { uv run --no-sync --project "$REPO" murmly "$@"; }

#: Whether the old environment holds the distribution `$1`, spelled as its
#: dist-info folder spells it (lower case, underscores). Read from disk rather
#: than with `uv pip show`, because the old environment's interpreter is
#: usually the thing that broke.
old_has() {
    local match
    for match in "$VENV"/lib/python*/site-packages/"$1"-*.dist-info; do
        if [ -d "$match" ]; then
            return 0
        fi
    done
    return 1
}

#: The old environment's Python as `py314`, from its `pyvenv.cfg`. uv writes
#: `version_info`, `python -m venv` writes `version`.
old_python_tag() {
    local version
    version="$(sed -n -E 's/^version(_info)? *= *([0-9]+)\.([0-9]+).*/\2\3/p' "$VENV/pyvenv.cfg" 2>/dev/null | head -n 1 || true)"
    printf 'py%s' "${version:-unknown}"
}

#: A name next to `.venv` that is not taken yet.
aside_path() {
    local base candidate counter=2
    base="$VENV.$(old_python_tag)-$(date -u +%Y-%m-%d)"
    candidate="$base"
    while [ -e "$candidate" ]; do
        candidate="$base-$counter"
        counter=$((counter + 1))
    done
    printf '%s' "$candidate"
}

#: The single place the GPU build's version is named is
#: `src/murmly/environment.py`. Read it from there rather than repeat it.
gpu_onnxruntime_version() {
    sed -n 's/^ONNXRUNTIME_GPU_VERSION = "\([^"]*\)"$/\1/p' "$REPO/src/murmly/environment.py"
}

#: Whether murmly.service exists and starts this checkout's environment.
service_runs_here() {
    have systemctl || return 1
    local exec_start
    exec_start="$(systemctl --user show --property=ExecStart --value "$UNIT" 2>/dev/null || true)"
    case "$exec_start" in
        *"path=$VENV/bin/murmly "*) return 0 ;;
    esac
    return 1
}

on_exit() {
    local status=$?
    if [ "$status" -eq 0 ]; then
        return 0
    fi
    if [ -n "$ASIDE" ]; then
        warn "Stopped before the end. The old environment is kept at $ASIDE"
        note "To run this again with what the old one had, move the new .venv out of the way, then:"
        note "    mv -- '$ASIDE' '$VENV'"
        note "    $REPO/scripts/rebuild-environment.sh"
    fi
    if [ "$SERVICE_STOPPED" -eq 1 ]; then
        warn "$UNIT is stopped. Once the environment works: systemctl --user start $UNIT"
    fi
}

# ----------------------------------------------------------------- steps ----

#: A dry run of the sync below, with `--extra cuda` when the old environment
#: had it (passed in as `$@`), so a Python the GPU wheels do not cover fails
#: here, before anything is moved. The `gui` extra is left out: its wheels are
#: abi3, so they do not depend on the Python version, and `murmly sync` drops
#: it by itself on a glibc too old for them.
check_lock_installs() {
    step "Checking that uv.lock installs on Python $PYTHON_REQUEST"
    local output
    if ! output="$(uv sync --project "$REPO" --locked --dry-run --managed-python --python "$PYTHON_REQUEST" "$@" 2>&1)"; then
        printf '%s\n' "$output" >&2
        fail "The locked packages do not install on Python $PYTHON_REQUEST, so the environment was left alone.
    A package above has no build for that Python. Pick another with --python,
    or move the lock to versions that have one first."
    fi
    info "They do."
}

rebuild() {
    local had_venv=0 had_cuda=0 had_gpu_onnxruntime=0 had_tts=0
    if [ -d "$VENV" ]; then
        had_venv=1
        if old_has nvidia_cublas_cu12; then had_cuda=1; fi
        if old_has onnxruntime_gpu; then had_gpu_onnxruntime=1; fi
        if old_has kokoro_onnx; then had_tts=1; fi
    fi

    step "What the old environment had"
    if [ "$had_venv" -eq 0 ]; then
        info "There is no environment yet. Building one with murmly's defaults."
    else
        info "Python:               $(old_python_tag)"
        info "GPU runtime (cuda):   $([ "$had_cuda" -eq 1 ] && echo yes || echo no)"
        info "GPU ONNX Runtime:     $([ "$had_gpu_onnxruntime" -eq 1 ] && echo yes || echo no)"
        info "Speech output:        $([ "$had_tts" -eq 1 ] && echo yes || echo no)"
    fi

    if [ "$had_cuda" -eq 1 ]; then
        check_lock_installs --extra cuda
    else
        check_lock_installs
    fi

    if [ "$CHECK_ONLY" -eq 1 ]; then
        step "Done"
        info "--check: nothing was changed."
        return 0
    fi

    local service=0
    if service_runs_here; then
        service=1
        # Stopped first, so a unit stuck restarting does not start the daemon
        # against a half-built environment every two seconds.
        step "Service"
        info "Stopping $UNIT while the environment is rebuilt"
        systemctl --user stop "$UNIT" || true
        SERVICE_STOPPED=1
    fi

    if [ "$had_venv" -eq 1 ]; then
        step "Old environment"
        ASIDE="$(aside_path)"
        mv -- "$VENV" "$ASIDE"
        info "Moved to $ASIDE"
    fi

    step "New environment on Python $PYTHON_REQUEST"
    # The same first, plain sync `setup.sh` runs on a checkout with no
    # environment, pinned to uv's own build of the Python so a distribution
    # upgrade cannot change it again.
    uv sync --project "$REPO" --locked --managed-python --python "$PYTHON_REQUEST"

    # `murmly sync` carries extras across from the environment it finds, and
    # the one it finds now is new and has none, so what the old one had is
    # named here.
    local -a arguments=(sync --project "$REPO")
    if [ "$had_venv" -eq 1 ]; then
        if [ "$had_cuda" -eq 1 ]; then
            arguments+=(--cuda)
        else
            arguments+=(--no-cuda)
        fi
        if [ "$had_tts" -eq 0 ]; then
            arguments+=(--no-tts)
        fi
    fi
    murmly "${arguments[@]}"

    if [ "$had_gpu_onnxruntime" -eq 1 ]; then
        if [ "$had_cuda" -eq 1 ] && [ "$had_tts" -eq 1 ]; then
            if ! restore_gpu_onnxruntime; then
                # The CPU build is already gone at this point. The same sync
                # again puts it back, so speech output still works.
                warn "The GPU build of ONNX Runtime did not install. Putting the CPU build back."
                murmly "${arguments[@]}"
            fi
        else
            warn "The old environment had the GPU build of ONNX Runtime without both the cuda extra and speech output, so it was not restored."
        fi
    fi

    if [ "$service" -eq 1 ]; then
        restart_service
    else
        note "murmly.service does not run from this checkout, so it was not restarted."
    fi

    step "Done"
    info "$("$VENV/bin/python" --version) at $VENV"
    if [ -n "$ASIDE" ]; then
        note "The old environment is kept at $ASIDE"
        note "Nothing uses it now. Remove it yourself once murmly works."
    fi
    note "What murmly found: uv run --no-sync murmly doctor"
}

#: The swap `murmly sync` offers on a terminal, run without asking because the
#: old environment had it. The same two steps as `swap_in_gpu_onnxruntime` in
#: `src/murmly/environment.py`, and `--reinstall` for the same reason.
#:
#: Aimed with `--python` rather than `--project`: `uv pip` finds its
#: environment from `VIRTUAL_ENV` or the current folder, not from `--project`.
#: `murmly sync` gets away with `--project` because `uv run` sets
#: `VIRTUAL_ENV`; this script may be run from any folder.
#:
#: Never leaves the environment with no ONNX Runtime at all: the GPU build is
#: tried with a dry run before the CPU build is removed, and when it has no
#: build for this Python the CPU build stays and the rebuild carries on. A
#: failed install after the removal returns nonzero, and the caller syncs the
#: CPU build back.
restore_gpu_onnxruntime() {
    step "GPU build of ONNX Runtime"
    local python="$VENV/bin/python"
    if uv pip show --python "$python" onnxruntime-gpu >/dev/null 2>&1; then
        info "Already installed."
        return 0
    fi
    # On a terminal `murmly sync` has just asked this question itself, and the
    # build is missing only because the person said no. That answer stands.
    if [ -t 0 ]; then
        note "Left on the CPU build, as answered above. murmly sync offers it again next time."
        return 0
    fi
    local version
    version="$(gpu_onnxruntime_version)"
    if [ -z "$version" ]; then
        fail "Could not read ONNXRUNTIME_GPU_VERSION from src/murmly/environment.py."
    fi
    if ! uv pip install --dry-run --python "$python" "onnxruntime-gpu==$version" >/dev/null 2>&1; then
        warn "onnxruntime-gpu==$version does not install on this Python, so speech output stays on the CPU build."
        return 0
    fi
    info "The old environment had it. Installing onnxruntime-gpu==$version"
    uv pip uninstall --python "$python" onnxruntime || true
    uv pip install --python "$python" --reinstall "onnxruntime-gpu==$version"
}

restart_service() {
    step "Service"
    # A unit left `failed` refuses to start until it is cleared.
    if [ "$(systemctl --user is-failed "$UNIT" 2>/dev/null || true)" = "failed" ]; then
        systemctl --user reset-failed "$UNIT" || true
    fi
    info "Starting $UNIT"
    systemctl --user restart "$UNIT"
    SERVICE_STOPPED=0

    local before after state elapsed=0
    before="$(systemctl --user show --property=NRestarts --value "$UNIT")"
    state="$(systemctl --user show --property=ActiveState --value "$UNIT")"
    info "Watching it for ${WATCH_SECONDS}s"
    while [ "$elapsed" -lt "$WATCH_SECONDS" ]; do
        sleep 2
        elapsed=$((elapsed + 2))
        state="$(systemctl --user show --property=ActiveState --value "$UNIT")"
        after="$(systemctl --user show --property=NRestarts --value "$UNIT")"
        if [ "$after" != "$before" ] || [ "$state" = "failed" ]; then
            fail "$UNIT restarted or failed after ${elapsed}s (state: $state). See: journalctl --user -u $UNIT -n 50"
        fi
    done
    if [ "$state" != "active" ]; then
        fail "$UNIT is $state, not active, after ${WATCH_SECONDS}s. See: journalctl --user -u $UNIT -n 50"
    fi
    info "Active, with no restarts in ${WATCH_SECONDS}s."
}

# ----------------------------------------------------------------- main -----

main() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --python)
                [ $# -ge 2 ] || fail "--python needs a version, such as 3.14."
                PYTHON_REQUEST="$2"
                shift
                ;;
            --python=*) PYTHON_REQUEST="${1#--python=}" ;;
            --check) CHECK_ONLY=1 ;;
            --watch)
                [ $# -ge 2 ] || fail "--watch needs a number of seconds."
                WATCH_SECONDS="$2"
                shift
                ;;
            --watch=*) WATCH_SECONDS="${1#--watch=}" ;;
            -h|--help) usage; return 0 ;;
            *) printf 'Unknown option: %s\n\n' "$1" >&2; usage >&2; return 2 ;;
        esac
        shift
    done

    [ -n "$PYTHON_REQUEST" ] || fail "--python needs a version, such as 3.14."
    case "$WATCH_SECONDS" in
        ''|*[!0-9]*) fail "--watch needs a whole number of seconds, not: $WATCH_SECONDS" ;;
    esac

    if [ "$(uname -s)" != "Linux" ]; then
        fail "This script is for Linux. On Windows, run: .\\bootstrap.ps1 upgrade"
    fi
    have uv || fail "uv is not installed. Run ./bootstrap.sh, or install it, then run this again."

    trap on_exit EXIT
    rebuild
}

# Guarded so the functions above can be sourced and exercised on their own,
# the same convention `setup.sh` uses.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
