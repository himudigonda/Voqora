import atexit
import functools
import os
import shutil
import tempfile
import time
from collections import OrderedDict
from collections.abc import AsyncGenerator
from dataclasses import dataclass, replace

import espeakng_loader
import numpy as np
import onnxruntime as ort
from kokoro_onnx import Kokoro
from kokoro_onnx.config import EspeakConfig

from app.core.config import settings
from app.core.logging import get_logger
from app.services.languages import DEFAULT_VOICE
from app.services.speech_engine import PooledEngine, performance_cores
from app.services.speech_normalizer import normalize_for_speech
from app.services.speech_pipeline import EngineCapabilities, SpeechRequest
from app.services.voice_blends import blend_styles
from app.services.voices import VoiceSpec, builtin_spec

log = get_logger(__name__)

# espeak-ng exits the process if its data path reaches 160 bytes.
_ESPEAK_PATH_HOME_LIMIT = 159

_espeak_short_data_path: str | None = None


def _espeak_visible_length(path: str) -> int:
    """Bytes espeak-ng will actually store for `path`.

    phonemizer runs the configured directory through `pathlib.Path.resolve()`
    before calling `espeak_Initialize()`, so a symlink is useless here — only
    the fully resolved path counts against espeak-ng's buffer.
    """
    return len(os.fsencode(os.path.realpath(path)))


def _resolve_espeak_data_path() -> str:
    """Return an espeak-ng data directory short enough for its 160-byte buffer.

    The bundled directory is used as-is whenever it fits. When it does not, it
    is mirrored into a private temporary directory, which is always far
    shorter, so espeak-ng keeps the path we gave it instead of silently falling
    back to a compiled-in default that does not exist. The mirror is built from
    hard links, so it costs a few hundred directory entries rather than a copy
    of the ~19 MB of voice data; a real copy is the fallback when the temporary
    directory turns out to be on another filesystem.
    """
    global _espeak_short_data_path

    real_path = espeakng_loader.get_data_path()
    if _espeak_visible_length(real_path) <= _ESPEAK_PATH_HOME_LIMIT:
        return real_path

    if _espeak_short_data_path is not None:
        return _espeak_short_data_path

    for directory in (None, "/tmp"):
        holder = None
        try:
            holder = tempfile.mkdtemp(prefix="voqora-espeak-", dir=directory)
            mirror = os.path.join(holder, "espeak-ng-data")
            if _espeak_visible_length(holder) + len(b"/espeak-ng-data") > (
                _ESPEAK_PATH_HOME_LIMIT
            ):
                raise OSError("temporary directory is itself too long")
            try:
                shutil.copytree(real_path, mirror, copy_function=os.link)
            except (OSError, shutil.Error):
                shutil.rmtree(mirror, ignore_errors=True)
                shutil.copytree(real_path, mirror)
        except (OSError, shutil.Error):
            if holder is not None:
                shutil.rmtree(holder, ignore_errors=True)
            continue

        atexit.register(shutil.rmtree, holder, True)
        _espeak_short_data_path = mirror
        log.info(
            "tts.espeak_data_path_shortened",
            extra={
                "original_bytes": _espeak_visible_length(real_path),
                "shortened_bytes": _espeak_visible_length(mirror),
            },
        )
        return mirror

    log.error(
        "tts.espeak_data_path_too_long",
        extra={
            "failure_code": "espeak_data_path_too_long",
            "original_bytes": _espeak_visible_length(real_path),
            "limit_bytes": _ESPEAK_PATH_HOME_LIMIT,
        },
    )
    return real_path


LOAD_FAILED_MESSAGE = "Kokoro failed to load. Try again."
MAX_PHONEMES = 470
INTERACTIVE_WORKERS = 2
OFFLINE_WORKERS = 4


@dataclass(frozen=True)
class KokoroSegment:
    phonemes: list[str]
    voice: str | np.ndarray


class TTSEngine(PooledEngine):
    LOG_NAME = "tts"
    LOAD_FAILED_MESSAGE = LOAD_FAILED_MESSAGE
    CAPABILITIES = EngineCapabilities(
        workers=INTERACTIVE_WORKERS, offline_workers=OFFLINE_WORKERS
    )

    _model: Kokoro = None
    _style_cache: OrderedDict[str, np.ndarray] = OrderedDict()
    _MAX_STYLE_ENTRIES: int = 8

    @classmethod
    def is_loaded(cls) -> bool:
        return cls._model is not None

    @classmethod
    def unload(cls) -> None:
        """Drop the ONNX session and executors to free the model's memory."""
        if cls._model is None:
            return
        idle = time.monotonic() - cls._last_request_time
        cls._model = None
        cls.stop_executors()
        cls._lookahead_cache.clear()
        cls._style_cache.clear()
        log.info("tts.model_unloaded", extra={"idle_seconds": round(idle, 1)})

    @classmethod
    def initialize(cls) -> None:
        """Loads the ONNX model with optimized session and warms up inference."""
        cls.start_executors()
        if cls._model is None:
            log.info("tts.model_load_start", extra={"model_source": "bundled"})
            try:
                sess_options = ort.SessionOptions()
                sess_options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
                sess_options.graph_optimization_level = (
                    ort.GraphOptimizationLevel.ORT_ENABLE_ALL
                )
                sess_options.intra_op_num_threads = performance_cores()
                sess_options.add_session_config_entry(
                    "session.intra_op.allow_spinning", "0"
                )
                session = ort.InferenceSession(
                    settings.ACTIVE_MODEL_PATH,
                    sess_options,
                    providers=["CPUExecutionProvider"],
                )
                model = Kokoro.from_session(
                    session,
                    settings.VOICES_PATH,
                    espeak_config=EspeakConfig(data_path=_resolve_espeak_data_path()),
                )
                log.info("tts.model_loaded_warming")
                model.create("Hello.", "af_bella", 1.0, "en-us")
                cls._model = model
                log.info("tts.ready")
            except Exception:
                log.error(
                    "tts.fatal_error",
                    extra={"failure_code": "model_initialization_failed"},
                    exc_info=True,
                )
                raise
        cls.touch()

    @classmethod
    def resolve(cls, request: SpeechRequest, text: str) -> SpeechRequest:
        spec = request.voice
        lang = request.lang or spec.lang
        if not all(voice in cls._model.voices for voice, _ in spec.components):
            log.warning(
                "tts.unknown_voice_fallback",
                extra={"requested": spec.id, "fallback": DEFAULT_VOICE},
            )
            spec = builtin_spec(DEFAULT_VOICE)
            lang = spec.lang
        return replace(request, voice=spec, lang=lang, model=cls._model)

    @classmethod
    def _voice_input(cls, model: Kokoro, spec: VoiceSpec) -> str | np.ndarray:
        if not spec.is_blend:
            return spec.id
        cached = cls._style_cache.get(spec.cache_tag)
        if cached is not None:
            cls._style_cache.move_to_end(spec.cache_tag)
            return cached
        style = blend_styles(
            [model.get_voice_style(voice) for voice, _ in spec.components],
            [weight for _, weight in spec.components],
        )
        cls._style_cache[spec.cache_tag] = style
        while len(cls._style_cache) > cls._MAX_STYLE_ENTRIES:
            cls._style_cache.popitem(last=False)
        return style

    @classmethod
    def _phonemize(cls, model: Kokoro, text: str, lang: str) -> list[str]:
        """Phonemes for `text`, split at word boundaries to fit the model window."""
        phonemes = model.tokenizer.phonemize(text, lang)
        if len(phonemes) <= MAX_PHONEMES:
            return [phonemes]
        words = text.split()
        if len(words) > 1:
            mid = len(words) // 2
            halves = [" ".join(words[:mid]), " ".join(words[mid:])]
        else:
            mid = len(text) // 2
            halves = [text[:mid], text[mid:]]
        return [
            part
            for half in halves
            if half.strip()
            for part in cls._phonemize(model, half, lang)
        ]

    @classmethod
    def _prepare_text(
        cls, segment: str, request: SpeechRequest
    ) -> KokoroSegment | None:
        spoken, _ = request.rules.speakable(segment)
        if spoken is None:
            return None
        spoken = normalize_for_speech(spoken, request.lang)
        if not spoken.strip():
            return None
        phonemes = [
            part
            for part in cls._phonemize(request.model, spoken, request.lang)
            if part.strip()
        ]
        if not phonemes:
            return None
        return KokoroSegment(phonemes, cls._voice_input(request.model, request.voice))

    @classmethod
    async def prepare(
        cls, segment: str, request: SpeechRequest
    ) -> KokoroSegment | None:
        return await cls.in_order(cls._prepare_text, segment, request)

    @classmethod
    async def synthesize(
        cls, prepared: KokoroSegment, request: SpeechRequest
    ) -> AsyncGenerator[np.ndarray, None]:
        for phonemes in prepared.phonemes:
            audio, _ = await cls.in_pool(
                functools.partial(
                    request.model.create,
                    phonemes,
                    prepared.voice,
                    request.speed,
                    request.lang,
                    is_phonemes=True,
                )
            )
            yield audio
