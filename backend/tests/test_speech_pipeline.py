import asyncio
import subprocess
import sys
import time
from contextlib import aclosing

import numpy as np
import pytest

from app.core.config import settings
from app.services import ming_engine, speech_engine, speech_pipeline
from app.services.ming_engine import MingEngine
from app.services.ming_installer import MingInstaller
from app.services.speech_engine import PooledEngine, SpeechEngine
from app.services.speech_pipeline import (
    EdgeTrimmer,
    EngineCapabilities,
    SpeechRequest,
    speak_segments,
)
from app.services.speech_segments import split_segments
from app.services.supertonic_engine import SupertonicEngine
from app.services.tts import TTSEngine
from app.services.voices import voice_spec

RATE = settings.AUDIO_SAMPLE_RATE
MARGIN = int(speech_pipeline.MAX_EDGE_SILENCE_SECONDS * RATE)
TONE = np.full(2400, 0.5, dtype=np.float32)


def request(**options):
    return SpeechRequest(voice=voice_spec("af_bella"), speed=1.0, **options)


def engine_class(workers=2, offline_workers=4, streams=False):
    class FakeEngine(SpeechEngine):
        LOG_NAME = "fake"
        LOAD_FAILED_MESSAGE = "no"
        CAPABILITIES = EngineCapabilities(workers, offline_workers, streams)
        started: list[str] = []
        finished: list[str] = []
        cancelled: list[str] = []
        running = 0
        most_running = 0
        delays: dict[str, float] = {}

        @classmethod
        def is_loaded(cls):
            return True

        @classmethod
        def resolve(cls, speech, text):
            return speech

        @classmethod
        async def prepare(cls, segment, speech):
            return segment

        @classmethod
        async def synthesize(cls, prepared, speech):
            cls.started.append(prepared)
            cls.running += 1
            cls.most_running = max(cls.most_running, cls.running)
            try:
                await asyncio.sleep(cls.delays.get(prepared, 0.001))
                if "broken" in prepared:
                    raise ValueError(prepared)
                yield np.tile(TONE, 5)[: RATE // 2] if streams else TONE
                if streams:
                    await asyncio.sleep(0.2)
                    yield TONE
                cls.finished.append(prepared)
            except asyncio.CancelledError:
                cls.cancelled.append(prepared)
                raise
            finally:
                cls.running -= 1

    return FakeEngine


async def spoken_order(engine, segments, speech, failed=None):
    return [
        index async for index, _ in speak_segments(engine, segments, speech, failed)
    ]


@pytest.mark.asyncio
async def test_segments_arrive_in_reading_order_whatever_finishes_first():
    engine = engine_class()
    engine.delays = {"One.": 0.05, "Two.": 0.03, "Three.": 0.001}
    order = await spoken_order(
        engine, ["One.", "Two.", "Three."], request(interactive=False)
    )
    assert order == [0, 1, 2]
    assert engine.finished == ["Three.", "Two.", "One."]


@pytest.mark.asyncio
@pytest.mark.parametrize(("interactive", "expected"), [(True, 2), (False, 4)])
async def test_each_kind_of_speech_uses_its_own_number_of_workers(
    interactive, expected
):
    engine = engine_class()
    segments = [f"Segment {index}." for index in range(20)]
    engine.delays = dict.fromkeys(segments, 0.01)
    await spoken_order(engine, segments, request(interactive=interactive))
    assert engine.most_running == expected


@pytest.mark.asyncio
async def test_the_opening_renders_alone_and_lookahead_is_bounded():
    engine = engine_class()
    segments = [f"Segment {index}." for index in range(20)]
    stream = speak_segments(engine, segments, request())
    await anext(stream)
    assert engine.started == segments[:1]
    await anext(stream)
    await asyncio.sleep(0.1)
    assert len(engine.started) <= 2 + 2 * speech_pipeline.LOOKAHEAD_PER_WORKER
    await stream.aclose()


@pytest.mark.asyncio
async def test_stopping_cancels_the_segments_in_flight():
    engine = engine_class()
    segments = ["One.", "Two.", "Three.", "Four."]
    engine.delays = {"Two.": 5, "Three.": 5}
    stream = speak_segments(engine, segments, request())
    await anext(stream)
    waiting = asyncio.create_task(anext(stream))
    await asyncio.sleep(0.05)
    waiting.cancel()
    with pytest.raises(asyncio.CancelledError):
        await waiting
    assert sorted(engine.cancelled) == ["Three.", "Two."]
    assert engine.running == 0
    assert "Four." not in engine.started


@pytest.mark.asyncio
async def test_failed_segments_are_reported_in_reading_order():
    engine = engine_class()
    segments = ["A broken one.", "Fine.", "Also broken."]
    engine.delays = {"A broken one.": 0.05}
    failed: list[str] = []
    order = await spoken_order(engine, segments, request(interactive=False), failed)
    assert order == [1]
    assert failed == ["A broken one.", "Also broken."]


@pytest.mark.asyncio
async def test_background_speech_starts_nothing_while_someone_is_listening(
    monkeypatch,
):
    listening = asyncio.Lock()
    monkeypatch.setattr(speech_pipeline, "interactive_tts_lock", listening)
    engine = engine_class(offline_workers=1)
    segments = [f"Segment {index}." for index in range(4)]
    stream = speak_segments(engine, segments, request(interactive=False))
    await anext(stream)
    async with listening:
        await asyncio.sleep(0.05)
        started = len(engine.started)
        await asyncio.sleep(0.1)
        assert len(engine.started) == started < len(segments)
    assert [index async for index, _ in stream] == [1, 2, 3]


@pytest.mark.asyncio
async def test_a_streaming_engine_is_heard_before_its_segment_is_finished():
    engine = engine_class(workers=1, streams=True)
    stream = speak_segments(engine, ["One."], request())
    _, first = await anext(stream)
    assert first.size
    assert engine.finished == []
    await stream.aclose()
    assert engine.cancelled == ["One."]


@pytest.mark.parametrize("chunk", [160, 2400, 48000])
def test_edge_silence_is_limited_however_the_audio_arrives(chunk):
    quiet = np.full(RATE // 2, 0.012, dtype=np.float32)
    inner = np.zeros(RATE // 4, dtype=np.float32)
    audio = np.concatenate([quiet, TONE, inner, TONE, quiet])
    trimmer = EdgeTrimmer()
    parts = [
        trimmer.feed(audio[start : start + chunk])
        for start in range(0, audio.size, chunk)
    ]
    heard = np.concatenate([*parts, trimmer.finish()])
    assert heard.size == 2 * TONE.size + inner.size + 2 * MARGIN
    assert np.flatnonzero(heard > 0.1)[0] == MARGIN


@pytest.mark.asyncio
@pytest.mark.parametrize("scale", [1.0, 2.0])
async def test_one_pause_policy_follows_every_sentence(scale):
    engine = engine_class()
    audio = [
        samples
        async for _, samples in speak_segments(
            engine, ["A whole sentence here."], request(pause_scale=scale)
        )
    ]
    silence = sum(len(part) for part in audio) - TONE.size
    assert silence == pytest.approx(0.35 * scale * RATE, abs=2)


@pytest.mark.parametrize(
    ("text", "lang", "opening"),
    [
        (
            "The quick brown fox jumps over the lazy dog near the old river bank.",
            "en-us",
            "The quick brown fox jumps",
        ),
        (
            "In the morning, the sun rose over the hills.",
            "en-us",
            "In the morning,",
        ),
        ("Hello there everyone.", "en-us", "Hello there everyone."),
        ("Der schnelle braune Fuchs springt hoch.", "de", None),
    ],
)
def test_short_texts_open_with_a_short_phrase(text, lang, opening):
    segments = split_segments(text, lang=lang)
    assert segments[0] == (opening or text)
    assert " ".join(segments) == text
    assert split_segments(text, lang=lang, ramp=False) == [text]


def test_early_segments_grow_no_faster_than_the_speech_that_covers_them():
    text = (
        "We met at noon. Nobody expected the storm that arrived later that "
        "afternoon bringing wind and rain and a great deal of trouble for everyone "
        "living in the valley below."
    )
    sizes = [len(segment.split()) for segment in split_segments(text, lang="en-us")]
    assert sizes[0] <= 5
    assert sizes[1] <= 2 * sizes[0]
    assert sum(sizes) == len(text.split())


@pytest.mark.asyncio
async def test_a_request_waits_for_the_prewarm_already_rendering_its_opening():
    engine = engine_class()
    engine.delays = {"Hello there.": 0.05}
    warming = asyncio.create_task(engine.prewarm("Hello there.", request()))
    await asyncio.sleep(0.01)
    chunks = [
        samples async for samples in engine.generate("Hello there.", "af_bella", 1.0)
    ]
    await warming
    assert chunks
    assert engine.started == ["Hello there."]


@pytest.mark.asyncio
async def test_a_different_speed_does_not_reuse_prewarmed_audio():
    engine = engine_class()
    await engine.prewarm("Hello there.", request())
    async for _ in engine.generate("Hello there.", "af_bella", 1.5):
        pass
    assert engine.started == ["Hello there."] * 2


@pytest.mark.asyncio
async def test_text_work_never_overlaps_because_espeak_is_not_thread_safe():
    class Pooled(PooledEngine):
        LOG_NAME = "pooled"
        LOAD_FAILED_MESSAGE = "no"

    running = []
    overlaps = []

    def phonemize():
        import time

        running.append(1)
        overlaps.append(len(running))
        time.sleep(0.005)
        running.pop()

    try:
        await asyncio.gather(*(Pooled.in_order(phonemize) for _ in range(8)))
    finally:
        Pooled.stop_executors()
    assert overlaps == [1] * 8


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("engine", "unloads"),
    [(TTSEngine, False), (SupertonicEngine, False), (MingEngine, True)],
)
async def test_ten_idle_minutes_unload_only_the_large_engine(
    monkeypatch, engine, unloads
):
    unloaded = asyncio.Event()
    monkeypatch.setattr(speech_engine, "IDLE_POLL_SECONDS", 0)
    monkeypatch.setattr(engine, "is_loaded", classmethod(lambda cls: True))
    monkeypatch.setattr(engine, "is_busy", classmethod(lambda cls: False))
    monkeypatch.setattr(engine, "unload", classmethod(lambda cls: unloaded.set()))
    monkeypatch.setattr(engine, "_last_request_time", time.monotonic() - 600)
    watcher = asyncio.create_task(engine.idle_watcher())
    for _ in range(5):
        await asyncio.sleep(0)
    watcher.cancel()
    assert unloaded.is_set() is unloads


def test_ming_worker_leaves_no_cache_inside_the_verified_app_files(
    monkeypatch, tmp_path
):
    monkeypatch.setattr(
        MingInstaller, "install_dir", classmethod(lambda cls: tmp_path / "ming")
    )
    command = MingEngine.command()
    bundle = tmp_path / "bundle"
    bundle.mkdir()
    (bundle / "helper.py").write_text("")
    script = bundle / "worker.py"
    script.write_text(
        "import os, sys\n"
        "sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))\n"
        "import helper\n"
    )
    flags = command[1 : command.index(str(ming_engine.WORKER_PATH))]
    subprocess.run([sys.executable, *flags, str(script)], check=True)
    assert sorted(path.name for path in bundle.iterdir()) == ["helper.py", "worker.py"]


@pytest.mark.asyncio
@pytest.mark.parametrize(("opening_delay", "held"), [(0.001, False), (0.5, True)])
async def test_a_slow_opening_waits_until_the_next_segment_can_follow_it(
    opening_delay, held
):
    engine = engine_class()
    engine.delays = {"open.": opening_delay, "next.": 0.2}
    async with aclosing(
        speak_segments(engine, ["open.", "next.", "last."], request())
    ) as chunks:
        await anext(chunks)
        assert ("next." in engine.finished) is held
