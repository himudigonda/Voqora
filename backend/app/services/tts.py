import asyncio
import atexit
import concurrent.futures
import os
import re
import shutil
import tempfile
import time
from collections import OrderedDict
from collections.abc import AsyncGenerator

import espeakng_loader
import numpy as np
import onnxruntime as ort
from kokoro_onnx import Kokoro
from kokoro_onnx.config import EspeakConfig

from app.core.config import settings
from app.core.logging import get_logger
from app.services.audio import AudioService
from app.services.engine_errors import EngineWorkerError
from app.services.languages import DEFAULT_VOICE
from app.services.pronunciation import EMPTY_RULES, PronunciationRules
from app.services.speech_normalizer import normalize_for_speech
from app.services.voice_blends import blend_styles
from app.services.voices import VoiceSpec, builtin_spec, voice_spec

log = get_logger(__name__)

SEGMENT_PAUSE_SECONDS = {
    ".": 0.35,
    "!": 0.35,
    "?": 0.35,
    ":": 0.2,
    ";": 0.2,
    ",": 0.06,
    "\u2014": 0.15,
    "\u2013": 0.15,
}
ELLIPSIS_PAUSE_SECONDS = 0.55
DEFAULT_SEGMENT_PAUSE_SECONDS = 0.1
_SHORT_SEGMENT_WORDS = 2
_SHORT_SEGMENT_PAUSE_FACTOR = 0.7
_CLOSERS = "\"'\u201d\u2019)]"


def segment_pause_seconds(segment: str) -> float:
    """Base (unscaled, speed-1) silence to place after `segment`."""
    stripped = segment.rstrip(_CLOSERS)
    if not stripped:
        return DEFAULT_SEGMENT_PAUSE_SECONDS
    if stripped.endswith(("...", "\u2026")):
        return ELLIPSIS_PAUSE_SECONDS
    pause = SEGMENT_PAUSE_SECONDS.get(stripped[-1], DEFAULT_SEGMENT_PAUSE_SECONDS)
    if pause >= 0.3 and len(segment.split()) <= _SHORT_SEGMENT_WORDS:
        pause *= _SHORT_SEGMENT_PAUSE_FACTOR
    return pause


MIN_PAUSE_SCALE = 0.5
MAX_PAUSE_SCALE = 2.0

_NO_BREAK_AFTER_RE = re.compile(
    r"^\(?\d{1,3}[.)]$|(?:^|\s)"
    r"(?:[Mm]rs?|[Mm]s|[Dd]r|[Pp]rof|[Ss]r|[Jj]r|[Ss]t|[Vv]s|[Cc]f|al|[Ff]ig|[Aa]pprox"
    r"|e\.g|i\.e)\.$"
)
_REFERENCE_ABBR_RE = re.compile(
    r"(?:^|\s)(?:figs?|nos?|pp?|vols?|eqs?|secs?|ch|chap|art|para|pt|ex|ref|approx)\.$",
    re.IGNORECASE,
)
_ELLIPSIS_END_RE = re.compile(r"(?:\.\.\.|\u2026)[\"'\u201d\u2019)\]]*$")
_ABBREVIATION_WINDOW = 32


def _continues_sentence(previous: str, following: str) -> bool:
    """Whether a period at the end of `previous` is an abbreviation, not a stop.

    Segments are split before normalization, so a false sentence break both
    speaks a full stop mid-sentence and hides the number an abbreviation rule
    needs ("See Fig." | "3 and ..."). English sentences don't start lowercase,
    so a lowercase next word means the period belonged to an abbreviation
    ("5 p.m. tomorrow", "Apple Inc. announced"). An ellipsis keeps its pause.
    """
    tail = max(0, len(previous) - _ABBREVIATION_WINDOW)
    if _NO_BREAK_AFTER_RE.search(previous, tail):
        return True
    if not previous.endswith(".") or _ELLIPSIS_END_RE.search(previous, tail):
        return False
    first = following[:1]
    if first.islower():
        return True
    return first.isdigit() and bool(_REFERENCE_ABBR_RE.search(previous, tail))


_SEGMENT_SENTENCE_END_RE = re.compile(
    r"[.!?\u3002\uff01\uff1f\u0964][\"'\u201d\u2019)\]]*$"
)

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


interactive_tts_lock: asyncio.Lock = asyncio.Lock()


LOAD_FAILED_MESSAGE = "Kokoro failed to load. Try again."


class TTSEngine:
    _instance = None
    _model: Kokoro = None
    _executor = None

    _is_initializing: bool = False
    _load_event: asyncio.Event = asyncio.Event()
    _last_request_time: float = 0.0
    _IDLE_TIMEOUT: float = 300.0
    _active_generations: int = 0

    _lookahead_cache: OrderedDict = OrderedDict()
    _MAX_CACHE_ENTRIES: int = 10

    _style_cache: OrderedDict[str, np.ndarray] = OrderedDict()
    _MAX_STYLE_ENTRIES: int = 8

    @staticmethod
    def _lookahead_key(
        segment: str,
        voice: VoiceSpec,
        speed: float,
        lang: str,
        dictionary_version: int = 0,
        pause_scale: float = 1.0,
    ) -> tuple[str, str, float, str, int, float]:
        return (
            segment,
            voice.cache_tag,
            round(speed, 2),
            lang,
            dictionary_version,
            round(pause_scale, 2),
        )

    @classmethod
    def _has_voices(cls, spec: VoiceSpec) -> bool:
        return all(voice in cls._model.voices for voice, _ in spec.components)

    @classmethod
    def _voice_input(cls, spec: VoiceSpec) -> str | np.ndarray:
        if not spec.is_blend:
            return spec.id
        cached = cls._style_cache.get(spec.cache_tag)
        if cached is not None:
            cls._style_cache.move_to_end(spec.cache_tag)
            return cached
        style = blend_styles(
            [cls._model.get_voice_style(voice) for voice, _ in spec.components],
            [weight for _, weight in spec.components],
        )
        cls._style_cache[spec.cache_tag] = style
        while len(cls._style_cache) > cls._MAX_STYLE_ENTRIES:
            cls._style_cache.popitem(last=False)
        return style

    @staticmethod
    def _pause_seconds(segment: str, speed: float, pause_scale: float) -> float:
        return segment_pause_seconds(segment) * pause_scale / speed

    _PHONEME_BUDGET = 470
    _PHONEME_CHECK_MIN_CHARS = 150

    @classmethod
    def _phoneme_count(cls, text: str, lang: str) -> int:
        tokenizer = getattr(cls._model, "tokenizer", None)
        if tokenizer is None:
            return 0
        return len(tokenizer.phonemize(text, lang))

    @classmethod
    def _create_bounded(
        cls, text: str, voice: object, speed: float, lang: str
    ) -> tuple[np.ndarray, int]:
        """`Kokoro.create`, split at word boundaries to fit the phoneme window.

        Runs on the single inference executor thread (it phonemizes).
        """
        short_plain = len(text) < cls._PHONEME_CHECK_MIN_CHARS and not any(
            c.isdigit() for c in text
        )
        if short_plain or cls._phoneme_count(text, lang) <= cls._PHONEME_BUDGET:
            return cls._model.create(text, voice, speed, lang)
        words = text.split()
        if len(words) > 1:
            mid = len(words) // 2
            halves = [" ".join(words[:mid]), " ".join(words[mid:])]
        else:
            mid = len(text) // 2
            halves = [text[:mid], text[mid:]]
        parts = [
            cls._create_bounded(half, voice, speed, lang)
            for half in halves
            if half.strip()
        ]
        return np.concatenate([audio for audio, _ in parts]), parts[0][1]

    @classmethod
    def touch(cls) -> None:
        """Reset the idle timer. Call at the start of every inference request."""
        cls._last_request_time = time.monotonic()

    @classmethod
    def is_loaded(cls) -> bool:
        return cls._model is not None

    @classmethod
    def is_busy(cls) -> bool:
        return cls._is_initializing or cls._active_generations > 0

    @classmethod
    async def ensure_loaded(cls) -> None:
        """Reload the model if it was unloaded by the idle watcher.

        Safe to call concurrently: if two requests arrive simultaneously while
        cold, only one load will happen (the second waits via the asyncio.Event
        rather than a polling sleep loop).
        asyncio's cooperative scheduling ensures no await between the flag check
        and the flag set, so there's no TOCTOU race.
        """
        if cls._model is not None:
            return
        if cls._is_initializing:
            await cls._load_event.wait()
            if not cls.is_loaded():
                raise EngineWorkerError(LOAD_FAILED_MESSAGE)
            return
        cls._is_initializing = True
        cls._load_event.clear()
        try:
            log.info("tts.cold_start")
            loop = asyncio.get_running_loop()
            await loop.run_in_executor(None, cls.initialize)
            log.info("tts.model_reloaded")
        finally:
            cls._is_initializing = False
            cls._load_event.set()

    @classmethod
    def unload(cls) -> None:
        """Drop the ONNX session and executor to free ~600 MB of RAM.

        Called by idle_watcher; never called while a request is in-flight
        because the idle check guards on _last_request_time and asyncio
        cooperative scheduling prevents interleaving with active generate() calls.
        """
        if cls._model is None:
            return
        idle = time.monotonic() - cls._last_request_time
        log.info("tts.model_unload", extra={"idle_seconds": round(idle, 1)})
        cls._model = None
        if cls._executor is not None:
            cls._executor.shutdown(wait=False, cancel_futures=True)
            cls._executor = None
        cls._lookahead_cache.clear()
        cls._style_cache.clear()
        log.info("tts.model_unloaded")

    @classmethod
    async def idle_watcher(cls) -> None:
        """Background asyncio task: unload model after IDLE_TIMEOUT of inactivity.

        Checks every 60 s. Skips unload if:
        - model is already unloaded
        - another coroutine is currently loading it
        - last request was within IDLE_TIMEOUT
        """
        while True:
            await asyncio.sleep(60)
            if cls._model is None or cls.is_busy():
                continue
            if cls._last_request_time == 0:
                continue
            if time.monotonic() - cls._last_request_time > cls._IDLE_TIMEOUT:
                cls.unload()

    @classmethod
    async def prewarm_with_lookahead(
        cls,
        text: str,
        voice: str | VoiceSpec,
        speed: float,
        lang: str = "en-us",
        *,
        pause_scale: float = 1.0,
        pronunciation: PronunciationRules | None = None,
    ) -> None:
        """Pre-run inference on the first segment and store the result in the cache.

        Called by /prewarm when the client sends clipboard text + voice + speed.
        The next /speak with the same first segment + settings will pop the cached
        audio and stream it immediately (cache-hit path: <20ms TTFA).

        Safe to call even when another request is in-flight — it queues behind
        the single-threaded executor so espeak-ng never runs concurrently.
        """
        if not cls._model or not cls._executor:
            return

        segments = cls._split_segments(text)
        if not segments:
            return

        first_seg = segments[0].strip()
        spec = voice_spec(voice)
        rules = pronunciation or EMPTY_RULES
        spoken, _ = rules.speakable(first_seg)
        if spoken is None:
            return
        spoken = normalize_for_speech(spoken, lang)
        key = cls._lookahead_key(
            first_seg, spec, speed, lang, rules.version, pause_scale
        )

        if key in cls._lookahead_cache:
            cls._lookahead_cache.move_to_end(key)
            log.debug("tts.lookahead_cached", extra={"segment_chars": len(first_seg)})
            return

        log.info("tts.lookahead_precompute", extra={"segment_chars": len(first_seg)})
        loop = asyncio.get_running_loop()
        try:
            audio, _ = await loop.run_in_executor(
                cls._executor,
                cls._create_bounded,
                spoken,
                cls._voice_input(spec),
                speed,
                lang,
            )
        except Exception:
            log.warning(
                "tts.lookahead_error",
                extra={"failure_code": "lookahead_generation_failed"},
                exc_info=True,
            )
            return

        if audio is None:
            return

        if len(cls._lookahead_cache) >= cls._MAX_CACHE_ENTRIES:
            cls._lookahead_cache.popitem(last=False)

        cls._lookahead_cache[key] = audio
        cls._lookahead_cache.move_to_end(key)
        log.info("tts.lookahead_stored", extra={"segment_chars": len(first_seg)})

    @classmethod
    def initialize(cls):
        """Loads the ONNX model with optimized session and warms up inference."""
        if cls._executor is None:
            cls._executor = concurrent.futures.ThreadPoolExecutor(max_workers=1)

        if cls._model is None:
            active_model_path = settings.ACTIVE_MODEL_PATH
            log.info("tts.model_load_start", extra={"model_source": "bundled"})
            try:
                sess_options = ort.SessionOptions()
                sess_options.enable_mem_pattern = True
                sess_options.enable_cpu_mem_arena = True
                sess_options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
                sess_options.graph_optimization_level = (
                    ort.GraphOptimizationLevel.ORT_ENABLE_ALL
                )
                sess_options.intra_op_num_threads = min(4, os.cpu_count() or 2)
                sess_options.add_session_config_entry(
                    "session.intra_op.allow_spinning", "0"
                )

                session = ort.InferenceSession(
                    active_model_path,
                    sess_options,
                    providers=["CPUExecutionProvider"],
                )

                cls._model = Kokoro.from_session(
                    session,
                    settings.VOICES_PATH,
                    espeak_config=EspeakConfig(data_path=_resolve_espeak_data_path()),
                )
                log.info("tts.model_loaded_warming")

                cls._model.create("Hello.", "af_bella", 1.0, "en-us")
                log.info("tts.ready")
            except Exception:
                log.error(
                    "tts.fatal_error",
                    extra={"failure_code": "model_initialization_failed"},
                    exc_info=True,
                )
                raise

        cls.touch()

    _MAX_SEG_WORDS = 30
    _MAX_SEG_CHARS = 300
    _RAMP_WORDS = (5, 14)
    _RAMP_MIN_TOTAL_WORDS = 40

    @classmethod
    def _split_long_part(cls, part: str) -> list[str]:
        words = part.split()
        if len(words) <= cls._MAX_SEG_WORDS and len(part) <= cls._MAX_SEG_CHARS:
            return [part]
        if len(words) < 2:
            return [part]
        chunks = max(
            -(-len(words) // cls._MAX_SEG_WORDS), -(-len(part) // cls._MAX_SEG_CHARS)
        )
        size = -(-len(words) // chunks)
        return [" ".join(words[i : i + size]) for i in range(0, len(words), size)]

    @classmethod
    def _split_segments(cls, text: str, *, ramp: bool = True) -> list[str]:
        """Split text into sentence-level segments for streaming inference.

        Segments end at sentence punctuation (.!?). A sentence that is too long
        for one utterance is split at clause punctuation (, ; :). Set
        `ramp=False` for offline callers (audiobooks) that have no latency
        budget; they always get pure sentence-level segments.
        """
        raw_text = text.replace("\n", " ").strip()
        if not raw_text:
            return []

        raw_parts = [
            s.strip()
            for s in re.split(
                r"(?:(?<=[.!?:;,])|(?<=[.!?][\"'\u201d\u2019)\]])) +"
                r"|(?<=[\u3002\uff01\uff1f\uff0c\uff1b\uff1a\u0964])\s*",
                raw_text,
            )
            if s.strip()
        ]

        if not raw_parts:
            return [raw_text]

        merged: list[str] = []
        for part in raw_parts:
            if merged and _continues_sentence(merged[-1], part):
                merged[-1] = f"{merged[-1]} {part}"
            else:
                merged.append(part)
        raw_parts = [piece for part in merged for piece in cls._split_long_part(part)]

        sentences: list[list[str]] = []
        current: list[str] = []
        for part in raw_parts:
            current.append(part)
            if _SEGMENT_SENTENCE_END_RE.search(part):
                sentences.append(current)
                current = []
        if current:
            sentences.append(current)

        use_ramp = ramp and len(raw_text.split()) > cls._RAMP_MIN_TOTAL_WORDS
        segments: list[str] = []
        for sentence in sentences:
            cur: list[str] = []
            cur_words = 0
            cur_chars = 0
            for part in sentence:
                words = len(part.split())
                ramp_idx = len(segments)
                if use_ramp and ramp_idx < len(cls._RAMP_WORDS):
                    cur.append(part)
                    cur_words += words
                    if cur_words >= cls._RAMP_WORDS[ramp_idx]:
                        segments.append(" ".join(cur))
                        cur, cur_words, cur_chars = [], 0, 0
                    continue
                if cur and (
                    cur_words + words > cls._MAX_SEG_WORDS
                    or cur_chars + len(part) > cls._MAX_SEG_CHARS
                ):
                    segments.append(" ".join(cur))
                    cur, cur_words, cur_chars = [], 0, 0
                cur.append(part)
                cur_words += words
                cur_chars += len(part) + 1
            if cur:
                segments.append(" ".join(cur))

        return segments

    @classmethod
    async def generate(
        cls,
        text: str,
        voice: str | VoiceSpec,
        speed: float,
        lang: str = "en-us",
        failed_segments: list[str] | None = None,
        *,
        pause_scale: float = 1.0,
        pronunciation: PronunciationRules | None = None,
    ) -> AsyncGenerator[np.ndarray, None]:
        if not cls._model or not cls._executor:
            raise RuntimeError("Model not initialized. Call initialize() first.")

        segments = cls._split_segments(text)

        if not segments:
            return

        spec = voice_spec(voice)
        if not cls._has_voices(spec):
            log.warning(
                "tts.unknown_voice_fallback",
                extra={"requested": spec.id, "fallback": DEFAULT_VOICE},
            )
            spec = builtin_spec(DEFAULT_VOICE)
            lang = spec.lang
        voice_input = cls._voice_input(spec)
        rules = pronunciation or EMPTY_RULES

        loop = asyncio.get_running_loop()

        cls._active_generations += 1
        try:
            for i, seg_text in enumerate(segments):
                cls.touch()
                seg_stripped = seg_text.strip()
                spoken, _ = rules.speakable(seg_stripped)
                if spoken is None:
                    continue
                spoken = normalize_for_speech(spoken, lang)
                audio = None

                if i == 0:
                    key = cls._lookahead_key(
                        seg_stripped, spec, speed, lang, rules.version, pause_scale
                    )
                    cached = cls._lookahead_cache.pop(key, None)
                    if cached is not None:
                        log.debug(
                            "tts.lookahead_hit",
                            extra={"segment_chars": len(seg_stripped)},
                        )
                        audio = cached

                if audio is None:
                    try:
                        audio, _ = await loop.run_in_executor(
                            cls._executor,
                            cls._create_bounded,
                            spoken,
                            voice_input,
                            speed,
                            lang,
                        )
                    except Exception as e:
                        log.warning(
                            "tts.segment_error",
                            extra={
                                "segment_chars": len(seg_text),
                                "error_type": type(e).__name__,
                            },
                            exc_info=True,
                        )
                        if failed_segments is not None:
                            failed_segments.append(seg_stripped)
                        continue

                if audio is None:
                    if failed_segments is not None:
                        failed_segments.append(seg_stripped)
                    continue

                silence = AudioService.get_silence(
                    cls._pause_seconds(seg_stripped, speed, pause_scale)
                )

                yield np.concatenate([audio, silence])
        finally:
            cls._active_generations -= 1
