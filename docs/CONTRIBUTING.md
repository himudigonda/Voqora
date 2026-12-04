# Contributing to Voqora

Thanks for improving Voqora. It is in early release, so bug reports, feature
ideas, and pull requests all help. Start with an
[issue](https://github.com/himudigonda/Voqora/issues) if you are unsure whether
a change fits. Keep changes small, product-led, and easy to verify.

## Local setup

You need an Apple-silicon Mac on macOS 14+, Xcode 26, Python 3.11+, `uv`, and
`brew install swiftlint swiftformat`.

```bash
git clone https://github.com/himudigonda/Voqora.git
cd Voqora
make setup
make run
```

The first backend build downloads the pinned model assets and verifies their
checksums. Those assets are intentionally ignored by Git.

## Where changes belong

| If you are changing… | Start in… |
| --- | --- |
| Native UI, shortcuts, playback, or Settings | `frontend/Voqora/Voqora/` |
| Speech API, local engine, or audiobook processing | `backend/app/` |
| Deterministic Python behavior | `backend/tests/` |
| Swift services or view models | `frontend/Voqora/VoqoraTests/` |
| DMG, backend packaging, or shipping | `scripts/` and `docs/release.md` |
| Public claims | `README.md`, `CHANGELOG.md`, and relevant docs together |

## Developer scripts

These run by hand and are not part of `make verify` or the release flow.

| Script | Use |
| --- | --- |
| `scripts/benchmark_all.py` | Kokoro latency and real-time factor across voices, speeds, and text lengths |
| `scripts/benchmark_api.sh` | Five timed `/speak` requests against a running backend |
| `scripts/benchmark_stream.py` | Time to the first streamed audio chunk from `/speak` |
| `backend/benchmarks/micro_profiler.py` | Times each phase inside one Kokoro generation |
| `scripts/gen_voice_samples.py` | Regenerates the bundled voice preview WAVs from the Kokoro model |
| `scripts/local_resign_dmg.sh` | Re-signs a local DMG with a self-signed certificate on a Mac with no Apple identity |

The API scripts need `VOQORA_BACKEND_URL` and `VOQORA_IPC_TOKEN` from a
development backend. Python scripts run from `backend/` with `uv run python`.

## Before a pull request

1. Explain the user-visible outcome in the pull request.
2. Add or update the smallest relevant deterministic test.
3. Run `make verify` for normal work.
4. Run `make test-swift` only when your change affects Swift behavior. It
   launches one serial macOS test host by design.
5. Update documentation when install behavior, a shortcut, or a
   release contract changes.

Do not commit model files, generated backend zips, DMGs, archives, logs, local
credentials, or user documents.

## Product and license boundary

The core user experience must remain understandable as: select text, use a
shortcut, listen. Do not add an account requirement to that flow casually.

Voqora is source-available under PolyForm Noncommercial 1.0.0. Contributions
are accepted under the repository license. Commercial use needs a separate
agreement; see [COMMERCIAL-LICENSE.md](../COMMERCIAL-LICENSE.md).
