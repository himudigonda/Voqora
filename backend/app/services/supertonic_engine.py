from __future__ import annotations

import functools
import os
from collections import OrderedDict
from collections.abc import AsyncGenerator
from dataclasses import dataclass, replace
from typing import Any

import numpy as np
from supertonic import TTS
from supertonic.config import MAX_SPEED, MIN_SPEED

from app.core.config import settings
from app.core.logging import get_logger
from app.services.audio import resample
from app.services.engine_errors import EngineNotInstalledError
from app.services.speech_engine import PooledEngine
from app.services.speech_normalizer import normalize_for_speech
from app.services.speech_pipeline import EngineCapabilities, SpeechRequest
from app.services.supertonic_catalog import (
    ENGINE_ID,
    MODEL_NAME,
    resolve_language,
    style_name,
)
from app.services.supertonic_installer import SupertonicInstaller

log = get_logger(__name__)

WARMUP_TEXT = "Hello."
WARMUP_LANGUAGE = "en"
CHUNK_GAP_SECONDS = 0.1
INTERACTIVE_WORKERS = 2
OFFLINE_WORKERS = 4


def clamp_speed(speed: float) -> float:
    return min(max(speed, MIN_SPEED), MAX_SPEED)


@dataclass(frozen=True)
class SupertonicSegment:
    text: str
    style: Any


class SupertonicEngine(PooledEngine):
    LOG_NAME = "supertonic"
    LOAD_FAILED_MESSAGE = "Supertonic failed to load. Try again."
    CAPABILITIES = EngineCapabilities(
        workers=INTERACTIVE_WORKERS, offline_workers=OFFLINE_WORKERS
    )

    _model: Any = None
    _styles: OrderedDict[str, Any] = OrderedDict()
    _MAX_STYLES: int = 10

    @classmethod
    def is_loaded(cls) -> bool:
        return cls._model is not None

    @classmethod
    def initialize(cls) -> None:
        if not SupertonicInstaller.is_installed():
            raise EngineNotInstalledError(ENGINE_ID)
        cls.start_executors()
        if cls._model is None:
            try:
                model = TTS(
                    model=MODEL_NAME,
                    model_dir=SupertonicInstaller.model_dir(),
                    auto_download=False,
                    intra_op_num_threads=min(4, os.cpu_count() or 2),
                )
                model.synthesize(
                    WARMUP_TEXT,
                    model.get_voice_style("M1"),
                    lang=WARMUP_LANGUAGE,
                )
            except Exception:
                log.error(
                    "supertonic.fatal_error",
                    extra={"failure_code": "supertonic_initialization_failed"},
                    exc_info=True,
                )
                raise
            cls._model = model
            log.info("supertonic.ready")
        cls.touch()

    @classmethod
    def unload(cls) -> None:
        if cls._model is None and cls._executor is None:
            return
        cls._model = None
        cls.stop_executors()
        cls._lookahead_cache.clear()
        cls._styles.clear()
        log.info("supertonic.unloaded")

    @classmethod
    def resolve(cls, request: SpeechRequest, text: str) -> SpeechRequest:
        return replace(
            request,
            lang=resolve_language(request.lang or None, text),
            speed=clamp_speed(request.speed),
            model=cls._model,
        )

    @classmethod
    def _style(cls, model: Any, voice_id: str) -> Any:
        cached = cls._styles.get(voice_id)
        if cached is not None:
            cls._styles.move_to_end(voice_id)
            return cached
        style = model.get_voice_style(style_name(voice_id))
        cls._styles[voice_id] = style
        while len(cls._styles) > cls._MAX_STYLES:
            cls._styles.popitem(last=False)
        return style

    @classmethod
    def _prepare_text(
        cls, segment: str, request: SpeechRequest
    ) -> SupertonicSegment | None:
        spoken, _ = request.rules.speakable(segment)
        if spoken is None:
            return None
        spoken = normalize_for_speech(spoken, request.lang)
        _, unsupported = request.model.model.text_processor.validate_text(spoken)
        if unsupported:
            spoken = "".join(ch for ch in spoken if ch not in unsupported).strip()
        if not spoken:
            return None
        return SupertonicSegment(spoken, cls._style(request.model, request.voice.id))

    @classmethod
    async def prepare(
        cls, segment: str, request: SpeechRequest
    ) -> SupertonicSegment | None:
        return await cls.in_order(cls._prepare_text, segment, request)

    @classmethod
    async def synthesize(
        cls, prepared: SupertonicSegment, request: SpeechRequest
    ) -> AsyncGenerator[np.ndarray, None]:
        model = request.model
        wav, _ = await cls.in_pool(
            functools.partial(
                model.synthesize,
                prepared.text,
                prepared.style,
                speed=request.speed,
                lang=request.lang,
                silence_duration=CHUNK_GAP_SECONDS,
            )
        )
        audio = np.asarray(wav, dtype=np.float32).reshape(-1)
        yield resample(audio, model.sample_rate, settings.AUDIO_SAMPLE_RATE)
