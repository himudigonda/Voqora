"""One path from text segments to ordered audio, shared by every engine."""

from __future__ import annotations

import asyncio
import time
from collections import deque
from collections.abc import AsyncGenerator, AsyncIterator, Callable, Sequence
from contextlib import aclosing
from dataclasses import dataclass
from typing import Any, Protocol

import numpy as np

from app.core.config import settings
from app.core.logging import get_logger
from app.services.audio import AudioService
from app.services.delivery import Delivery
from app.services.pronunciation import EMPTY_RULES, PronunciationRules
from app.services.speech_segments import pause_after
from app.services.voices import VoiceSpec

log = get_logger(__name__)

MAX_EDGE_SILENCE_SECONDS = 0.04
AUDIBLE_LEVEL = 0.015
STREAM_OPENING_SECONDS = 0.4
LOOKAHEAD_PER_WORKER = 2

interactive_tts_lock: asyncio.Lock = asyncio.Lock()


@dataclass(frozen=True)
class EngineCapabilities:
    workers: int = 1
    offline_workers: int = 1
    streams: bool = False


@dataclass(frozen=True)
class SpeechRequest:
    voice: VoiceSpec
    speed: float
    lang: str = ""
    pause_scale: float = 1.0
    rules: PronunciationRules = EMPTY_RULES
    delivery: Delivery | None = None
    interactive: bool = True
    model: Any = None


class PipelineEngine(Protocol):
    LOG_NAME: str
    CAPABILITIES: EngineCapabilities

    @classmethod
    def touch(cls) -> None: ...

    @classmethod
    async def prewarmed(
        cls, segment: str, request: SpeechRequest
    ) -> np.ndarray | None: ...

    @classmethod
    async def prepare(cls, segment: str, request: SpeechRequest) -> Any | None: ...

    @classmethod
    def synthesize(
        cls, prepared: Any, request: SpeechRequest
    ) -> AsyncIterator[np.ndarray]: ...


class EdgeTrimmer:
    """Limits the silence before the first and after the last audible sample."""

    def __init__(self) -> None:
        self._margin = int(MAX_EDGE_SILENCE_SECONDS * settings.AUDIO_SAMPLE_RATE)
        self._held = np.zeros(0, dtype=np.float32)
        self._started = False

    def feed(self, samples: np.ndarray) -> np.ndarray:
        audio = np.concatenate([self._held, samples]) if self._held.size else samples
        audible = np.flatnonzero(np.abs(audio) > AUDIBLE_LEVEL)
        if not audible.size:
            self._held = audio if self._started else audio[-self._margin :]
            return audio[:0]
        start = 0 if self._started else max(0, int(audible[0]) - self._margin)
        end = int(audible[-1]) + 1
        self._started = True
        self._held = audio[end:]
        return audio[start:end]

    def finish(self) -> np.ndarray:
        tail, self._held = self._held[: self._margin], self._held[:0]
        return tail


class SegmentJob:
    def __init__(
        self,
        engine: type[PipelineEngine],
        index: int,
        segment: str,
        request: SpeechRequest,
        slots: asyncio.Semaphore,
        continues: bool,
    ) -> None:
        self.index = index
        self.segment = segment
        self.failed = False
        self.seconds = 0.0
        self._engine = engine
        self._request = request
        self._slots = slots
        self._continues = continues
        self._chunks: asyncio.Queue[np.ndarray | None] = asyncio.Queue()
        self.task = asyncio.create_task(self._run())

    async def chunks(self) -> AsyncIterator[np.ndarray]:
        while (chunk := await self._chunks.get()) is not None:
            yield chunk

    async def _run(self) -> None:
        try:
            async with self._slots:
                if not self._request.interactive:
                    async with interactive_tts_lock:
                        pass
                self._engine.touch()
                await self._speak()
        except Exception as error:
            self.failed = True
            log.warning(
                f"{self._engine.LOG_NAME}.segment_error",
                extra={
                    "segment_chars": len(self.segment),
                    "error_type": type(error).__name__,
                },
                exc_info=True,
            )
        finally:
            self._chunks.put_nowait(None)

    async def _synthesize(self) -> AsyncIterator[np.ndarray]:
        request = self._request
        if self.index == 0 and request.interactive:
            opening = await self._engine.prewarmed(self.segment, request)
            if opening is not None:
                yield opening
                return
        prepared = await self._engine.prepare(self.segment, request)
        if prepared is None:
            return
        async with aclosing(self._engine.synthesize(prepared, request)) as chunks:
            async for samples in chunks:
                yield samples

    async def _speak(self) -> None:
        request = self._request
        trimmer = EdgeTrimmer()
        ready: list[np.ndarray] = []
        received = False
        wanted = int(STREAM_OPENING_SECONDS * settings.AUDIO_SAMPLE_RATE)
        async for samples in self._synthesize():
            received = received or samples.size > 0
            ready.append(trimmer.feed(samples))
            if self._engine.CAPABILITIES.streams and (
                sum(part.size for part in ready) >= wanted
            ):
                self._chunks.put_nowait(np.concatenate(ready))
                ready.clear()
                wanted = 1
        if not received:
            return
        pause = pause_after(self.segment, continues=self._continues)
        silence = AudioService.get_silence(pause * request.pause_scale / request.speed)
        spoken = np.concatenate([*ready, trimmer.finish(), silence])
        self.seconds = spoken.size / settings.AUDIO_SAMPLE_RATE
        self._chunks.put_nowait(spoken)


async def _await_safe_opening(
    jobs: deque[SegmentJob], look_ahead: Callable[[], None]
) -> None:
    """On a busy Mac, hold the opening until the segment after it is ready."""
    opening = jobs[0]
    started = time.monotonic()
    await asyncio.wait({opening.task})
    elapsed = time.monotonic() - started
    look_ahead()
    if len(jobs) < 2:
        return
    following = jobs[1]
    expected = elapsed * len(following.segment) / max(len(opening.segment), 1)
    if expected > opening.seconds:
        await asyncio.wait({following.task})


async def speak_segments(
    engine: type[PipelineEngine],
    segments: Sequence[str],
    request: SpeechRequest,
    failed_segments: list[str] | None = None,
) -> AsyncGenerator[tuple[int, np.ndarray], None]:
    """Yield `(segment index, samples)` in reading order.

    Interactive speech renders its first segment alone so nothing competes with
    the opening words, then keeps a bounded number of segments ahead of the
    reader. Background speech starts at full width but begins no segment while
    interactive speech is active.
    """
    capabilities = engine.CAPABILITIES
    workers = (
        capabilities.workers if request.interactive else capabilities.offline_workers
    )
    slots = asyncio.Semaphore(workers)
    waiting = iter(enumerate(segments))
    jobs: deque[SegmentJob] = deque()

    def look_ahead(limit: int) -> None:
        while len(jobs) < limit:
            following = next(waiting, None)
            if following is None:
                return
            index, segment = following
            continues = request.interactive and index + 1 < len(segments)
            jobs.append(
                SegmentJob(engine, index, segment.strip(), request, slots, continues)
            )

    width = workers * LOOKAHEAD_PER_WORKER
    look_ahead(1 if request.interactive else width)
    try:
        if jobs and request.interactive and not capabilities.streams:
            await _await_safe_opening(jobs, lambda: look_ahead(width))
        while jobs:
            job = jobs[0]
            async for samples in job.chunks():
                look_ahead(width)
                yield job.index, samples
            if job.failed and failed_segments is not None:
                failed_segments.append(job.segment)
            jobs.popleft()
            look_ahead(width)
    finally:
        for job in jobs:
            job.task.cancel()
        await asyncio.gather(*(job.task for job in jobs), return_exceptions=True)
