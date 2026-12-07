---
title: Rebuild the environment when the system Python changes under it
description: Why a distribution upgrade breaks murmly.service with "No module named 'murmly'", why setup.sh upgrade cannot repair it, and the one command that does
trigger: No module named 'murmly', ModuleNotFoundError, murmly.service auto-restart, scripts/rebuild-environment.sh, uv sync --python, Fedora upgrade, python3.15

depends_on: scripts/rebuild-environment.sh, setup.sh, uv.lock, src/murmly/environment.py
recorded: 2026-12-07
verified_on: Fedora 45, system Python 3.15.2, uv 0.13.10, uv's own CPython 3.14.10
---

## Symptom

`murmly.service` never comes up. `systemctl --user status murmly.service` shows
it stuck in `activating (auto-restart)` with a restart count that keeps
climbing, and every attempt logs:

```text
ModuleNotFoundError: No module named 'murmly'
```

## Cause

An environment made with the system Python links `.venv/bin/python` to
`/usr/bin/python3`. A distribution upgrade that moves `/usr/bin/python3` to a
new minor version (Fedora 45 moved it from 3.14 to 3.15) changes the
environment's interpreter without touching the environment. The new
interpreter looks for packages under `.venv/lib/python3.15/`, finds nothing,
and the console script cannot import murmly.

## Why `setup.sh upgrade` does not repair it

`setup.sh` creates the environment only when `.venv` is missing. When it
exists, it goes straight to `murmly sync` through `uv run --no-sync`, which
runs the broken environment as it is. Deleting `.venv` and running
`setup.sh upgrade` instead loses what `murmly sync` reads from the old
environment (the `cuda` extra and the GPU build of ONNX Runtime), and on a new
Python the first `uv sync --locked` can fail outright (next section).

## Fix

```bash
scripts/rebuild-environment.sh
```

It reads what the old environment had from its folders, checks with a dry run
that `uv.lock` installs on the chosen Python before changing anything, stops
the service, moves the old `.venv` aside to `.venv.py314-<date>`, runs the same
`uv sync --locked` and `murmly sync` an install runs (naming `--cuda` and
`--no-tts` as the old environment had them), restores the GPU build of ONNX
Runtime if the old environment had it, then restarts the service and watches
it for 30 seconds. `--check` does only the dry run and the report.

On a terminal, `murmly sync` asks whether to run synthesis on the GPU, and
that answer stands. With nothing attached to answer, `murmly sync` declines,
so the script restores the GPU build itself when the old environment had it.
It tries that build with a dry run first, and keeps the CPU build when the GPU
one has no build for the chosen Python.

The new environment uses uv's own build of Python (`--managed-python`), kept
under uv's data folder rather than `/usr/bin`, so the next distribution
upgrade does not change it. uv downloads that build if the machine has none.

The hotkeys and the service unit start `.venv/bin/murmly` by path, which is
the same after the rebuild, so neither is rebound. The speech and speaker
models live outside the repository and are not touched.

The old environment is never deleted. Remove it yourself once murmly works.

## Why 3.14 and not 3.15

On 2026-12-07 two locked packages had no build for Python 3.15:
`onnxruntime` 1.31.0 and `ctranslate2` 4.8.1. Neither publishes a source
distribution either, so `uv sync --locked` on 3.15 stops with:

```text
error: Distribution `onnxruntime==1.31.0 @ registry+https://pypi.org/simple` can't be installed because it doesn't have a source distribution or wheel for the current platform

hint: You're using CPython 3.15 (`cp315`), but `onnxruntime` (v1.31.0) only has wheels with the following Python ABI tags: `cp312`, `cp313`, `cp313t`, `cp314`, `cp314t`
```

The GPU build, `onnxruntime-gpu` 1.24.4, is pinned for CUDA 12 (see
`onnxruntime-gpu-cuda-version.md`) and has no 3.15 build either. So the script
defaults to 3.14, the newest Python every locked package installs on.

Checked on PyPI the same day: `ctranslate2` 4.9.2 has 3.15 wheels for Linux
x86_64, but no release of `onnxruntime` (newest 1.32.0) or `onnxruntime-gpu`
does. ONNX Runtime is what holds murmly on 3.14.

## Moving to 3.15 later

1. Wait for `onnxruntime`, and `onnxruntime-gpu` at the pinned version or a
   CUDA 12 one after it, to publish `cp315` wheels for Linux x86_64.
2. Update `uv.lock` to those versions in a pull request, and add 3.15 to the
   test matrix in `.github/workflows/tests.yml` (and the ruleset's required
   checks, see `AGENTS.md`).
3. Run `scripts/rebuild-environment.sh --python 3.15 --check`. When it passes,
   run it without `--check`, and change the default in the script.
