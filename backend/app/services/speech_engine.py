"""Lifecycle, prewarming and generation every speech engine shares."""

from __future__ import annotations

import asyncio
import concurrent.futures
import functools
import subprocess
import time
from collections import OrderedDict
from collections.abc import AsyncGenerator, AsyncIterator, Callable, Sequence
from contextlib import aclosing
from typing import Any, ClassVar

import numpy as np

from app.core.logging import get_logger
from app.services.delivery import Delivery
from app.services.engine_errors import EngineWorkerError
from app.services.pronunciation import EMPTY_RULES, PronunciationRules
from app.services.speech_pipeline import (
    EngineCapabilities,
    SpeechRequest,
    speak_segments,
)
from app.services.speech_segments import split_segments
from app.services.voices import VoiceSpec, voice_spec

log = get_logger(__name__)

IDLE_POLL_SECONDS = 60


@functools.cache
def performance_cores() -> int:
    """Physical performance cores; efficiency cores slow parallel inference."""
    try:
        found = subprocess.run(
            ["/usr/sbin/sysctl", "-n", "hw.perflevel0.physicalcpu"],
            capture_output=True,
            text=True,
            timeout=5,
            stdin=subprocess.DEVNULL,
        )
        return max(1, int(found.stdout))
    except (OSError, ValueError, subprocess.SubprocessError):
        return 4


class SpeechEngine:
    LOG_NAME: ClassVar[str]
    LOAD_FAILED_MESSAGE: ClassVar[str]
    CAPABILITIES: ClassVar[EngineCapabilities] = EngineCapabilities()

    _IDLE_TIMEOUT: float = 300.0
    _MAX_CACHE_ENTRIES: int = 10
    _is_initializing: bool = False
    _last_request_time: float = 0.0
    _active_generations: int = 0
    _load_event: asyncio.Event
    _lookahead_cache: OrderedDict[tuple, np.ndarray]
    _prewarming: dict[tuple, asyncio.Task]

    def __init_subclass__(cls, **kwargs: Any) -> None:
        super().__init_subclass__(**kwargs)
        cls._load_event = asyncio.Event()
        cls._lookahead_cache = OrderedDict()
        cls._prewarming = {}

    @classmethod
    def is_loaded(cls) -> bool:
        raise NotImplementedError

    @classmethod
    async def load(cls) -> None:
        raise NotImplementedError

    @classmethod
    def unload(cls) -> None:
        raise NotImplementedError

    @classmethod
    async def shutdown(cls) -> None:
        cls.unload()

    @classmethod
    async def warm_voice(cls, spec: VoiceSpec) -> None:
        """Do any per-voice work ahead of the first request."""

    @classmethod
    def resolve(cls, request: SpeechRequest, text: str) -> SpeechRequest:
        raise NotImplementedError

    @classmethod
    def segments(cls, text: str, request: SpeechRequest) -> list[str]:
        return split_segments(text, lang=request.lang)

    @classmethod
    async def prepare(cls, segment: str, request: SpeechRequest) -> Any | None:
        raise NotImplementedError

    @classmethod
    def synthesize(
        cls, prepared: Any, request: SpeechRequest
    ) -> AsyncIterator[np.ndarray]:
        raise NotImplementedError

    @classmethod
    def touch(cls) -> None:
        cls._last_request_time = time.monotonic()

    @classmethod
    def is_busy(cls) -> bool:
        return cls._is_initializing or cls._active_generations > 0

    @classmethod
    async def ensure_loaded(cls) -> None:
        """Load the engine if needed; concurrent callers share one load."""
        if cls._is_initializing:
            await cls._load_event.wait()
            if not cls.is_loaded():
                raise EngineWorkerError(cls.LOAD_FAILED_MESSAGE)
            return
        if cls.is_loaded():
            return
        cls._is_initializing = True
        cls._load_event.clear()
        await cls._run_load()

    @classmethod
    async def _run_load(cls) -> None:
        try:
            log.info(f"{cls.LOG_NAME}.cold_start")
            await cls.load()
        finally:
            cls._is_initializing = False
            cls._load_event.set()

    @classmethod
    async def idle_watcher(cls) -> None:
        while True:
            await asyncio.sleep(IDLE_POLL_SECONDS)
            if not cls.is_loaded() or cls.is_busy() or cls._last_request_time == 0:
                continue
            if time.monotonic() - cls._last_request_time > cls._IDLE_TIMEOUT:
                cls.unload()

    @classmethod
    def _lookahead_key(cls, segment: str, request: SpeechRequest) -> tuple:
        return (
            segment,
            request.voice.cache_tag,
            round(request.speed, 2),
            request.lang,
            request.rules.version,
            request.delivery and request.delivery.model_dump_json(),
        )

    @classmethod
    async def _render_segment(cls, segment: str, request: SpeechRequest) -> None:
        prepared = await cls.prepare(segment, request)
        if prepared is None:
            return
        parts = [samples async for samples in cls.synthesize(prepared, request)]
        if not parts:
            return
        cls._lookahead_cache[cls._lookahead_key(segment, request)] = np.concatenate(
            parts
        )
        while len(cls._lookahead_cache) > cls._MAX_CACHE_ENTRIES:
            cls._lookahead_cache.popitem(last=False)
        log.info(
            f"{cls.LOG_NAME}.lookahead_stored", extra={"segment_chars": len(segment)}
        )

    @classmethod
    async def prewarmed(cls, segment: str, request: SpeechRequest) -> np.ndarray | None:
        key = cls._lookahead_key(segment, request)
        running = cls._prewarming.get(key)
        if running is not None:
            await asyncio.wait({running})
        return cls._lookahead_cache.pop(key, None)

    @classmethod
    async def prewarm(cls, text: str, request: SpeechRequest) -> None:
        """Render the opening segment so the next matching request starts at once."""
        if not cls.is_loaded():
            return
        request = cls.resolve(request, text)
        segments = cls.segments(text, request)
        if not segments:
            return
        key = cls._lookahead_key(segments[0], request)
        if key in cls._lookahead_cache:
            cls._lookahead_cache.move_to_end(key)
            return
        if key in cls._prewarming:
            return
        cls.touch()
        task = asyncio.create_task(cls._render_segment(segments[0], request))
        cls._prewarming[key] = task
        cls._active_generations += 1
        try:
            await task
        except Exception:
            log.warning(
                f"{cls.LOG_NAME}.lookahead_error",
                extra={"failure_code": "lookahead_generation_failed"},
                exc_info=True,
            )
        finally:
            cls._active_generations -= 1
            cls._prewarming.pop(key, None)

    @classmethod
    async def render(
        cls,
        segments: Sequence[str],
        request: SpeechRequest,
        failed_segments: list[str] | None = None,
    ) -> AsyncGenerator[tuple[int, np.ndarray], None]:
        cls._active_generations += 1
        try:
            async with aclosing(
                speak_segments(cls, segments, request, failed_segments)
            ) as chunks:
                async for index, samples in chunks:
                    yield index, samples
        finally:
            cls._active_generations -= 1

    @classmethod
    async def generate(
        cls,
        text: str,
        voice: str | VoiceSpec,
        speed: float,
        lang: str | None = None,
        failed_segments: list[str] | None = None,
        *,
        pause_scale: float = 1.0,
        pronunciation: PronunciationRules | None = None,
        delivery: Delivery | None = None,
    ) -> AsyncGenerator[np.ndarray, None]:
        await cls.ensure_loaded()
        request = cls.resolve(
            SpeechRequest(
                voice=voice_spec(voice),
                speed=speed,
                lang=lang or "",
                pause_scale=pause_scale,
                rules=pronunciation or EMPTY_RULES,
                delivery=delivery,
            ),
            text,
        )
        segments = cls.segments(text, request)
        async with aclosing(cls.render(segments, request, failed_segments)) as chunks:
            async for _, samples in chunks:
                yield samples


class PooledEngine(SpeechEngine):
    """An engine whose model runs in this process on a thread pool."""

    _IDLE_TIMEOUT: float = 900.0
    _executor: concurrent.futures.ThreadPoolExecutor | None = None
    _text_executor: concurrent.futures.ThreadPoolExecutor | None = None
    _loading: asyncio.Task | None = None

    @classmethod
    def initialize(cls) -> None:
        raise NotImplementedError

    @classmethod
    async def _run_load(cls) -> None:
        """Outlive a cancelled caller: the loading thread cannot be stopped."""
        cls._loading = asyncio.create_task(super()._run_load())
        cls._loading.add_done_callback(
            lambda task: task.cancelled() or task.exception()
        )
        await asyncio.shield(cls._loading)

    @classmethod
    async def load(cls) -> None:
        await asyncio.get_running_loop().run_in_executor(None, cls.initialize)

    @classmethod
    def start_executors(cls) -> None:
        if cls._executor is None:
            cls._executor = concurrent.futures.ThreadPoolExecutor(
                cls.CAPABILITIES.offline_workers + cls.CAPABILITIES.workers
            )
        if cls._text_executor is None:
            cls._text_executor = concurrent.futures.ThreadPoolExecutor(1)

    @classmethod
    def stop_executors(cls) -> None:
        for executor in (cls._executor, cls._text_executor):
            if executor is not None:
                executor.shutdown(wait=False, cancel_futures=True)
        cls._executor = None
        cls._text_executor = None

    @classmethod
    async def in_order(cls, function: Callable, *arguments: Any) -> Any:
        """Run text work on one thread, because espeak-ng is not thread safe."""
        cls.start_executors()
        return await asyncio.get_running_loop().run_in_executor(
            cls._text_executor, function, *arguments
        )

    @classmethod
    async def in_pool(cls, function: Callable, *arguments: Any) -> Any:
        cls.start_executors()
        return await asyncio.get_running_loop().run_in_executor(
            cls._executor, function, *arguments
        )
