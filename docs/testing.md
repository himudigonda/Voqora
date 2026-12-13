# Testing Voqora

The backend suite is fast and headless. Swift tests start a macOS test-host app,
and running several Xcode test commands at once starts several hosts and uses a lot
of CPU. The Makefile keeps that cost explicit.

## Choose the smallest useful check

| Change | Command | What it runs |
| --- | --- | --- |
| Python or API change | `make test` | Backend tests only (`pytest -q --no-cov` in `backend/`). No Mac app host. |
| Formatting or static checks | `make lint` | Ruff check, Black `--check`, SwiftLint `--strict`, SwiftFormat `--lint`. Exits 2 if SwiftLint or SwiftFormat is missing. |
| Routine pre-commit check | `make verify` | `make lint` and `make test-backend`. |
| Swift UI or service change | `make test-swift` | One serial `xcodebuild test` on the macOS arm64 destination, with code signing disabled. |
| Release-script change | `make test-release-scripts` | The six guard scripts listed below. |
| Chromium extension change | `make test-extension` | `npm test` in `extensions/chromium` (`node --test test/*.test.js`). No dependencies to install. |
| Ming runtime change | `make test-ming-real` | The real Ming worker test. Needs the three `VOQORA_MING_*` paths. Fails with exit 2 when they are missing. |
| Full local proof | `make test-ci` | The full local release gate: `test-backend`, `test-release-scripts`, `test-extension`, then `test-swift`. |

## Make targets

Durations are from the run recorded on 2026-12-07 where one is given. Others were
not timed.

| Target | What it runs | Time |
| --- | --- | --- |
| `make setup` | `uv sync` in `backend/`, checks Xcode, sets `core.hooksPath` to `.githooks` | not timed |
| `make backend` | `scripts/compile_backend.sh` (frozen backend archive) | not timed |
| `make app` | Release `xcodebuild` with `CODE_SIGN_STYLE=Manual`, the local signing identity, and `codesign --verify --strict` | not timed |
| `make run` | `script/build_and_run.sh run` | not timed |
| `make clean` | Removes backend and build outputs, generated server archive, `__pycache__` | seconds |
| `make clean-build` | Deregisters stray `Voqora.app` copies, deletes Voqora DerivedData, runs `make app` | not timed |
| `make nuke` | Deletes `~/Library/Application Support/com.himudigonda.Voqora` and resets the Accessibility grant. Prompts unless `CI=1`. Destroys local data. | not timed |
| `make lint` | See above | 1.3 s wall on the recorded run, exit 0 |
| `make format` | Ruff `--fix`, Black, SwiftFormat. Rewrites files. | not timed |
| `make benchmark` | `backend/benchmarks/deep_profiler.py`, then `scripts/visualize_vitals.py`, `scripts/generate_vitals_table.py`, and last `scripts/check_bench_budgets.py` (see below) | not timed |
| `make benchmark-engines` | `backend/benchmarks/engine_bench.py`: cold load, time to first audio, synth/audio ratio, sentence gap, stalls, offline throughput and peak memory for a Kokoro voice, a blend, Supertonic, Ming and a cloned Ming voice. Skips engines that are not installed. Options go in `ENGINE_BENCH_ARGS`: `--cases`, `--out`, `--before` (prints a before/after table) and `--audio-dir` (saves the audio). | about 4 min with every engine |
| `make test` | Same as `make test-backend` | see below |
| `make test-backend` | `pytest -q --no-cov` in `backend/` | 90 s pytest run on the recorded run |
| `make test-swift` | Serial `xcodebuild test` under a lock in `build/.swift-test.lock`. Refuses to start if another `xcodebuild` is running. | about 5 min on the last recorded run |
| `make test-frozen-backend` | `scripts/test_frozen_backend.py`: starts the sealed backend through its inherited listener | not timed |
| `make test-release-scripts` | See below | 2.6 s wall on the recorded run, exit 0 |
| `make test-extension` | `npm test` in `extensions/chromium`: `node --test test/*.test.js`. Node 20 or newer. | not timed |
| `make test-ming-real` | `backend/tests/test_ming_integration.py` against the real Ming worker. Requires `VOQORA_MING_RUNTIME`, `VOQORA_MING_CODE` (directory) and `VOQORA_MING_MODEL` (directory). Exits 2 with a message when any is missing or not installed, instead of skipping. Not part of `test-ci`. | not timed |
| `make test-smoke` | `scripts/test_app_smoke.py`: launches the built app and waits for a live backend. Needs `make app` first. Opens a window. `SMOKE_ARGS=--use-real-home` checks the real home. | minutes; not run here |
| `make test-ci` | The full local release gate: `test-backend`, `test-release-scripts`, `test-extension`, `test-swift` | not run here |
| `make verify` | `lint` and `test-backend` | see above |
| `make test-coverage` | `pytest --cov=app` with `--cov-fail-under=74`, HTML in `backend/.coverage_html` | not timed |
| `make test-mutation` | `mutmut run` then `mutmut results` on the privacy modules. Never fails the build (`|| true`). | not timed |
| `make check-version` | Requires `VERSION=` | instant |
| `make release VERSION=x.y.z` | Source validation, `make backend`, `make test-frozen-backend`, DMG build, DMG validation | not run here |
| `make appcast VERSION=x.y.z` | `scripts/create_appcast.sh` | not run here |
| `make ship VERSION=x.y.z` | `scripts/ship.sh`: uploads a release. Never rebuilds. | production; not run here |
| `make help` | Prints the target summary | instant |

`make all` is `make run`.

## Release-script tests

`make test-release-scripts` runs these in order:

- `scripts/test_ship_modes.sh`: release channel guards.
- `scripts/test_validate_release.sh`: release preflight guards.
- `scripts/test_appcast.sh`: appcast signature guards.
- `scripts/test_backend_archive_safety.py`: backend archive checks.
- `scripts/test_launch_contracts.py`: launch-critical build and source contracts.
- `scripts/test_check_bench_budgets.py`: the benchmark budget gate, against temporary result files.

## Benchmark budgets

`make benchmark` ends by running `scripts/check_bench_budgets.py` on
`backend/benchmarks/results.json`. Each scenario must meet both budgets:

- `ttfa` (time to first audio, ms) at most 1500.
- `rtf` (wall time divided by audio duration) at most 0.6. Lower is faster.

The budgets are the `BUDGETS` dict at the top of the script. A scenario over budget,
a missing or non-numeric value, or an empty or unreadable results file exits 1 and
names the scenario and metric on stderr. The check only reads the file. It does not
rerun the benchmark. `make test-release-scripts` covers the gate logic.

## Chromium extension and Ming tests

`make test-extension` runs the extension's `node --test` suite. It is part of
`make test-ci` and of the `extension` job in `test.yml`. `make test-ming-real` is
kept out of `test-ci` because it needs a local Ming install.

The recorded run passed the guards. Its preflight output reported 9 passed and 1
skipped; the skip is the ad-hoc signature check that needs a writable mount point
at `/Volumes/*`.

## Why the Swift target is explicit

`make test-swift` takes a lock directory and refuses to start while `xcodebuild` is
running. It disables parallel testing. A Swift run that looks unhealthy should be
stopped once, then diagnosed. Starting another `xcodebuild test` on top of it adds
more app hosts.

Local builds and the Swift test run use four Xcode build jobs by default
(`XCODE_JOBS`, set to 4). Swift still runs some internal compiler workers, so the
cap is not a thermal guarantee. Use `make test-swift XCODE_JOBS=6` only when the
machine is reserved for the run.

## CI

Workflows live in `.github/workflows/`. The committed definitions are:

- **`test.yml`** (on push to `main` and on pull requests):
  - `backend`, on Ubuntu: `uv sync --frozen`, Ruff and Black, `pytest -q`, a
    locked-dependency audit with `pip-audit`, `scripts/test_ship_modes.sh`, and
    `pytest --cov=app --cov-fail-under=74`.
  - `extension`, on Ubuntu: `npm test` in `extensions/chromium`.
- **`test-macos.yml`** (manual, `workflow_dispatch`):
  - `swift`, on `macos-26`: SwiftLint and SwiftFormat, `scripts/test_launch_contracts.py`,
    a sealed backend fixture, one serial `xcodebuild test` with code signing
    disabled, and `scripts/validate_release.sh` on the version in `backend/pyproject.toml`.
  - `packaged-backend`, on `macos-26`: builds the frozen backend from the lockfile,
    verifies the sealed archive and rebuild receipt, and runs
    `scripts/test_frozen_backend.py`.
- **`pages.yml`** publishes the update feed. It is not a test job.

In the working tree at the time of this edit, `test.yml` and `test-macos.yml` are
commented out with the header `WORKFLOW DISABLED`, as uncommitted changes. The list
above is the committed content. Check `git status` before relying on CI behaviour.

## Current counts

Counted on 2026-12-07:

- Backend: 2,968 tests collected by `pytest --collect-only`.
- Swift: 1,791 `func test` declarations in `frontend/Voqora/VoqoraTests` (a grep
  count, not an `xcodebuild` count).

Recorded backend run for `make test-backend`: 2,965 passed, 2 skipped, 1 failed.
The failure was `tests/test_speech_fidelity.py::test_pathological_runs_normalize_in_linear_time`,
which asserts a wall-clock time under 0.5 s and is sensitive to machine load.
Re-running `tests/test_speech_fidelity.py` alone passed: 483 passed in 6 s. Treat a
failure of this test as a timing problem first and check the machine's load before
changing the code.

Re-run only the smallest relevant command while you iterate. Run the full release
matrix once at the release gate.

## Snapshot harness

`frontend/Voqora/Voqora/Utilities/SnapshotHarness.swift` is compiled only in
`DEBUG` builds. It starts when `VOQORA_SNAPSHOT_DIR` is set, and writes one PNG per
screen and page into that directory.

| Variable | Meaning |
| --- | --- |
| `VOQORA_SNAPSHOT_DIR` | Output directory. Required. |
| `VOQORA_SNAPSHOT_TABS` | Comma-separated `TabKey` values, for example `home,books,settings.speech`. Default: every tab. |
| `VOQORA_SNAPSHOT_SIZES` | Comma-separated window sizes, for example `800x600,1280x820`. Default: `1280x820`. |
| `VOQORA_SNAPSHOT_THEMES` | Comma-separated themes to capture. |
| `VOQORA_SNAPSHOT_CACHED` | `1` renders the window's cached view bitmap instead of reading the screen with ScreenCaptureKit. Use it when the screen cannot be read. It cannot draw the sidebar or title bar, so those come out blank. |
| `VOQORA_STATS_DEMO` | Loads demo data for the Stats pages (`UsageStatsDemo.swift`). |

Local builds are signed with the identity in the Makefile (`LOCAL_SIGN_IDENTITY`).
Screen capture reads the window's region of the display, so Stage Manager does
not shrink it. It needs Screen Recording permission for the build that runs it
(System Settings -> Privacy & Security -> Screen & System Audio Recording). Without
the permission the harness falls back to the cached bitmap, and `done.txt` names the
reason, for example `snapshot capture unavailable: ... declined TCCs`.

## Evaluation harnesses

These are not part of `make test`. They measure quality or speed.

- **Benchmarks**: `backend/benchmarks/` holds `engine_bench.py` (run by `make benchmark-engines`),
  `deep_profiler.py` (run by `make benchmark`),
  `micro_profiler.py`, `thread_tuner.py`, and `test_bench_*.py`. The `test_bench_*`
  files are not collected by `make test` because pytest `testpaths` is `tests`.
  `scripts/benchmark_all.py`, `benchmark_api.sh` and `benchmark_stream.py` are run
  by hand.
- **Dictation replay and word error rate**:
  - `scripts/dictation_bench/run.sh` builds a SpeechAnalyzer app and a legacy
    SFSpeechRecognizer app, replays the `*.say.txt` clips through them, and scores
    the output with `score.py`. The legacy recognizer needs Speech Recognition
    permission granted for its app bundle.
  - `scripts/dictation_bench/engines/run.sh` creates a `uv` environment, downloads
    the clips (`prep.py`), runs `asrbench`, and scores word error rate with `jiwer`.
- **Spoken-form golden corpus**: `backend/tests/test_speech_fidelity.py` checks text
  normalization against a table of expected spoken forms. It runs in `make test`.
