import argparse
import asyncio
import json
import os
import subprocess
import sys
import threading
import time
from pathlib import Path

import numpy as np
import psutil
import soundfile as sf

from app.services.engine_manager import EngineManager
from app.services.ming_voices import ming_voices
from app.services.voices import KOKORO_ENGINE, VoiceSpec, voice_spec

RATE = 24000
SILENCE_LEVEL = 0.005
MIN_GAP_SECONDS = 0.12
WARMUP_TEXT = "This short sentence warms the engine up."
SENTENCES = (
    "Voqora reads anything on your Mac aloud and keeps it private.",
    "It splits long passages into sentences so the first words arrive quickly.",
    "Each sentence is made while the one before it is still playing.",
    "You hear a gap when the model is slower than speech.",
    "That gap is what we are measuring today.",
)
SHORT_TEXT = "The quick brown fox jumps over the lazy dog near the old river bank."
OFFLINE_REPEATS = 3
BLEND = VoiceSpec(
    id="blend:bench", lang="en-us", components=(("af_bella", 0.6), ("am_michael", 0.4))
)
BASELINE_KEYS = (
    ("cold_load_s", "Load s"),
    ("cold_first_audio_s", "First audio, first read s"),
    ("first_audio_s", "First audio s"),
    ("short_first_audio_s", "First audio, short text s"),
    ("synth_per_audio", "Synth/audio"),
    ("leading_silence_s", "Leading silence s"),
    ("gap_median_s", "Sentence gap s"),
    ("gap_max_s", "Longest gap s"),
    ("stall_s", "Stall s"),
    ("offline_x_realtime", "Offline x real time"),
    ("peak_rss_mb", "Peak RSS MB"),
)


def cloned_voice() -> str | None:
    return next((v.id for v in ming_voices.list() if v.kind == "cloned"), None)


CASES = {
    "kokoro-builtin": lambda: "af_bella",
    "kokoro-blend": lambda: BLEND,
    "supertonic-builtin": lambda: "supertonic:F1",
    "ming-builtin": lambda: EngineManager.default_voice("ming"),
    "ming-cloned": cloned_voice,
}


class PeakMemory:
    def __init__(self) -> None:
        self.peak = 0
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._watch, daemon=True)

    def _watch(self) -> None:
        root = psutil.Process(os.getpid())
        while not self._stop.wait(0.05):
            total = 0
            for process in (root, *root.children(recursive=True)):
                try:
                    total += process.memory_info().rss
                except psutil.Error:
                    continue
            self.peak = max(self.peak, total)

    def __enter__(self):
        self._thread.start()
        return self

    def __exit__(self, *_):
        self._stop.set()
        self._thread.join()


def silent_runs(audio: np.ndarray) -> tuple[float, list[tuple[float, float]]]:
    loud = np.flatnonzero(np.abs(audio) > SILENCE_LEVEL)
    if not loud.size:
        return len(audio) / RATE, []
    steps = np.diff(loud)
    breaks = np.flatnonzero(steps > MIN_GAP_SECONDS * RATE)
    return loud[0] / RATE, [(loud[i] / RATE, steps[i] / RATE) for i in breaks]


def play_back(arrivals: list[tuple[float, int]]) -> list[tuple[float, float]]:
    clock = arrivals[0][0]
    position = 0.0
    stalls = []
    for arrived, samples in arrivals:
        if arrived > clock:
            stalls.append((position, arrived - clock))
            clock = arrived
        clock += samples / RATE
        position += samples / RATE
    return stalls


async def read_aloud(text: str, voice) -> dict:
    started = time.perf_counter()
    arrivals, chunks = [], []
    async for chunk in EngineManager.generate(text, voice, 1.0):
        arrivals.append((time.perf_counter() - started, len(chunk)))
        chunks.append(chunk)
    if not chunks:
        raise RuntimeError("no audio")
    audio = np.concatenate(chunks)
    leading, runs = silent_runs(audio)
    stalls = play_back(arrivals)
    sentence_count = max(1, text.count(". ") + 1)
    longest = sorted(runs, key=lambda run: run[1], reverse=True)[: sentence_count - 1]
    heard = [
        gap
        + sum(s for at, s in stalls if position - 0.05 <= at <= position + gap + 0.05)
        for position, gap in longest
    ]
    return {
        "audio": audio,
        "first_audio_s": arrivals[0][0],
        "synth_per_audio": arrivals[-1][0] / (len(audio) / RATE),
        "leading_silence_s": leading,
        "gap_median_s": float(np.median(heard)) if heard else 0.0,
        "gap_max_s": max(heard, default=0.0),
        "stall_s": sum(s for _, s in stalls),
    }


async def narrate_offline(voice) -> float:
    from app.services.audiobook_service import AudiobookService

    text = " ".join(SENTENCES * OFFLINE_REPEATS)
    started = time.perf_counter()
    samples, _ = await AudiobookService._generate_full_page("bench", text, voice, 1.0)
    return len(samples) / RATE / (time.perf_counter() - started)


async def run_case(name: str, audio_dir: Path | None, offline: bool) -> dict:
    voice = CASES[name]()
    if voice is None:
        return {"case": name, "skipped": "no cloned voice on this Mac"}
    engine = voice_spec(voice).engine
    if not EngineManager.is_installed(engine):
        return {"case": name, "skipped": "engine not installed"}
    with PeakMemory() as memory:
        started = time.perf_counter()
        await EngineManager.ensure_loaded(engine)
        cold_load = time.perf_counter() - started
        cold = await read_aloud(WARMUP_TEXT, voice)
        short = await read_aloud(SHORT_TEXT, voice)
        runs = [await read_aloud(" ".join(SENTENCES), voice)]
        if engine == KOKORO_ENGINE or engine == "supertonic":
            runs += [await read_aloud(" ".join(SENTENCES), voice) for _ in range(2)]
            short_runs = [short] + [
                await read_aloud(SHORT_TEXT, voice) for _ in range(2)
            ]
            short = sorted(short_runs, key=lambda run: run["first_audio_s"])[1]
        result = sorted(runs, key=lambda run: run["synth_per_audio"])[len(runs) // 2]
        speed = await narrate_offline(voice) if offline else None
    if audio_dir is not None:
        audio_dir.mkdir(parents=True, exist_ok=True)
        sf.write(audio_dir / f"{name}.wav", result["audio"], RATE, subtype="PCM_16")
    result.pop("audio")
    if engine == "ming":
        from app.services.ming_engine import MingEngine

        await MingEngine.shutdown()
    return {
        "case": name,
        "cold_load_s": cold_load,
        "cold_first_audio_s": cold["first_audio_s"],
        "short_first_audio_s": short["first_audio_s"],
        **result,
        "offline_x_realtime": speed,
        "peak_rss_mb": memory.peak / 1024 / 1024,
    }


def run_isolated(name: str, arguments) -> dict:
    command = [sys.executable, "-m", "benchmarks.engine_bench", "--single", name]
    if arguments.audio_dir:
        command += ["--audio-dir", str(arguments.audio_dir)]
    if arguments.skip_offline:
        command.append("--skip-offline")
    finished = subprocess.run(command, capture_output=True, text=True)
    if finished.returncode != 0:
        sys.stderr.write(finished.stderr[-4000:])
        raise SystemExit(f"{name} failed")
    return json.loads(finished.stdout.strip().splitlines()[-1])


def table(results: list[dict], before: list[dict]) -> str:
    previous = {row["case"]: row for row in before}
    lines = [
        "| Case | " + " | ".join(label for _, label in BASELINE_KEYS) + " |",
        "|---" * (len(BASELINE_KEYS) + 1) + "|",
    ]
    for row in results:
        if "skipped" in row:
            lines.append(f"| {row['case']} | skipped: {row['skipped']} |")
            continue
        old = previous.get(row["case"], {})
        cells = []
        for key, _ in BASELINE_KEYS:
            value = row.get(key)
            shown = "-" if value is None else f"{value:.2f}".removesuffix(".00")
            if old.get(key) is not None:
                shown = f"{old[key]:.2f} → {shown}"
            cells.append(shown)
        lines.append(f"| {row['case']} | " + " | ".join(cells) + " |")
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", nargs="+", choices=CASES, default=list(CASES))
    parser.add_argument("--single", choices=CASES)
    parser.add_argument("--out", type=Path, default=Path("benchmarks/engines.json"))
    parser.add_argument("--before", type=Path)
    parser.add_argument("--audio-dir", type=Path)
    parser.add_argument("--skip-offline", action="store_true")
    arguments = parser.parse_args()
    if arguments.single:
        row = asyncio.run(
            run_case(arguments.single, arguments.audio_dir, not arguments.skip_offline)
        )
        print(json.dumps(row))
        return
    results = []
    for name in arguments.cases:
        print(f"Measuring {name}...", file=sys.stderr)
        results.append(run_isolated(name, arguments))
    arguments.out.write_text(json.dumps(results, indent=2) + "\n")
    before = json.loads(arguments.before.read_text()) if arguments.before else []
    print(table(results, before))


if __name__ == "__main__":
    main()
