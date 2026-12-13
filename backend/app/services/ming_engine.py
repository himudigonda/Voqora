from __future__ import annotations

import asyncio
import base64
import hashlib
import itertools
import json
import os
import re
import tempfile
from collections.abc import AsyncGenerator
from contextlib import aclosing
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any

import numpy as np
import soundfile as sf

from app.core.config import settings
from app.core.logging import get_logger
from app.services.audio import resample
from app.services.child_processes import SECRET_ENVIRONMENT_KEYS
from app.services.delivery import Delivery
from app.services.engine_errors import EngineNotInstalledError, EngineWorkerError
from app.services.ming_catalog import (
    DIALECT_CONTROLS,
    EMOTION_CONTROLS,
    ENGINE_ID,
    FAST_SPEED_LIMIT,
    PACE_CONTROLS,
    PARALINGUISTIC_TAG_RE,
    PITCH_CONTROLS,
    REFERENCE_SEED,
    REFERENCE_TEXTS,
    SAMPLE_RATE,
    SLOW_SPEED_LIMIT,
    invocation_name,
    ming_language,
    reference_language,
    roster_record,
)
from app.services.ming_installer import MingInstaller
from app.services.ming_voices import (
    DESIGN_SEEDS,
    expected_seconds,
    is_plausible_design,
    ming_voices,
)
from app.services.pronunciation import PronunciationRules
from app.services.speech_engine import SpeechEngine
from app.services.speech_pipeline import EngineCapabilities, SpeechRequest
from app.services.speech_segments import split_segments
from app.services.voices import VoiceSpec

log = get_logger(__name__)

WORKER_PATH = Path(settings.RESOURCE_PATH) / "app" / "engines" / "ming" / "worker.py"
LOAD_TIMEOUT_SECONDS = 600.0
REQUEST_TIMEOUT_SECONDS = 900.0
STDERR_CHUNK_BYTES = 64 * 1024
ERROR_LOG_CHARS = 100
WORKER_EXCEPTION_RE = re.compile(
    rb"^(?:\w+\.)*(\w+(?:Error|Exception))\b", re.MULTILINE
)
PROTOCOL_LINE_LIMIT = 1024 * 1024
MIN_SPEED = 0.5
MAX_SPEED = 2.0
WORKER_FAILED_MESSAGE = "Ming stopped before it finished. Try again."
DESIGN_FAILED_MESSAGE = (
    "Ming could not design a usable voice from that description. "
    "Try describing it differently."
)

TASK_TTS = "TTS"
TASK_BASIC = "BASIC"
TASK_EMOTION = "EMOTION"
TASK_DIALECT = "DIALECT"
TASK_FREEFORM = "FREEFORM"
NEUTRAL_EMOTION = "neutral"
RUNAWAY_FACTOR = 3.0
RUNAWAY_MIN_SECONDS = 4.0
RUNAWAY_FADE_SECONDS = 0.03
RUNAWAY_MARGIN_SECONDS = 0.5


@dataclass(frozen=True)
class TaskChoice:
    task: str
    controls: dict[str, str] | None = None
    instruction: str | None = None
    sends_language: bool = True


@dataclass(frozen=True)
class Reference:
    wav_path: Path
    text: str


@dataclass(frozen=True)
class MingSegment:
    text: str
    language: str
    reference: Reference
    choice: TaskChoice
    limit_seconds: float

    def payload(
        self, seed: int, reference_text: str | None, sample_rate: int
    ) -> dict[str, Any]:
        return {
            "op": "synthesize",
            "text": self.text,
            "language": self.language if self.choice.sends_language else None,
            "reference_wav": str(self.reference.wav_path),
            "reference_text": reference_text,
            "task": self.choice.task,
            "controls": self.choice.controls,
            "instruction": self.choice.instruction,
            "seed": seed,
            "sample_rate": sample_rate,
            "max_seconds": self.limit_seconds + RUNAWAY_MARGIN_SECONDS,
        }


def clamp_speed(speed: float) -> float:
    return min(max(speed, MIN_SPEED), MAX_SPEED)


def effective_pace(delivery: Delivery | None, speed: float) -> str | None:
    if delivery is not None and delivery.pace is not None:
        return delivery.pace
    if speed <= SLOW_SPEED_LIMIT:
        return "slow"
    if speed >= FAST_SPEED_LIMIT:
        return "fast"
    return None


def compose_instruction(
    emotion: str | None, pace: str | None, pitch: str | None, style: str | None
) -> str:
    parts = []
    if emotion is not None:
        article = "an" if emotion[0] in "aeiou" else "a"
        parts.append(f"Speak in {article} {emotion} tone.")
    if pace is not None:
        parts.append(f"Speak at a {pace} pace.")
    if pitch is not None:
        parts.append(f"Use a {pitch} pitch.")
    if style is not None:
        parts.append(style)
    return " ".join(parts)


def select_task(delivery: Delivery | None, speed: float) -> TaskChoice:
    if delivery is not None and delivery.dialect is not None:
        return TaskChoice(
            TASK_DIALECT,
            controls={"dialect": DIALECT_CONTROLS[delivery.dialect]},
            sends_language=False,
        )
    emotion = style = pitch = None
    if delivery is not None:
        emotion = None if delivery.emotion == NEUTRAL_EMOTION else delivery.emotion
        style = delivery.style
        pitch = delivery.pitch
    pace = effective_pace(delivery, speed)
    if emotion is not None or style is not None:
        pace = None if pace == "normal" else pace
        pitch = None if pitch == "normal" else pitch
    if style is None and (emotion is None or (pace is None and pitch is None)):
        if emotion is not None:
            return TaskChoice(
                TASK_EMOTION, controls={"emotion": EMOTION_CONTROLS[emotion]}
            )
        controls: dict[str, str] = {}
        if pace is not None:
            controls["speed"] = PACE_CONTROLS[pace]
        if pitch is not None:
            controls["pitch"] = PITCH_CONTROLS[pitch]
        if controls:
            return TaskChoice(TASK_BASIC, controls=controls)
        return TaskChoice(TASK_TTS)
    return TaskChoice(
        TASK_FREEFORM, instruction=compose_instruction(emotion, pace, pitch, style)
    )


def runaway_limit_seconds(text: str, language: str) -> float:
    return max(RUNAWAY_MIN_SECONDS, RUNAWAY_FACTOR * expected_seconds(text, language))


def truncate_runaway(audio: np.ndarray, samples: int) -> np.ndarray:
    clipped = audio[:samples].copy()
    fade = min(len(clipped), int(RUNAWAY_FADE_SECONDS * settings.AUDIO_SAMPLE_RATE))
    if fade:
        clipped[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)
    return clipped


def speakable_keeping_tags(rules: PronunciationRules, segment: str) -> str | None:
    pieces = PARALINGUISTIC_TAG_RE.split(segment)
    spoken = "".join(
        piece if index % 2 else rules.apply(piece) for index, piece in enumerate(pieces)
    )
    if spoken == segment or any(ch.isalnum() for ch in spoken):
        return spoken
    return None


def worker_environment() -> dict[str, str]:
    environment = {
        key: value
        for key, value in os.environ.items()
        if key not in {"PYTHONHOME", "PYTHONPATH", "VIRTUAL_ENV"}
        and key not in SECRET_ENVIRONMENT_KEYS
    }
    environment["PYTHONUNBUFFERED"] = "1"
    environment["HF_HUB_OFFLINE"] = "1"
    environment["TRANSFORMERS_OFFLINE"] = "1"
    environment["TOKENIZERS_PARALLELISM"] = "false"
    return environment


class MingEngine(SpeechEngine):
    LOG_NAME = "ming"
    LOAD_FAILED_MESSAGE = WORKER_FAILED_MESSAGE
    CAPABILITIES = EngineCapabilities(streams=True)

    _process: asyncio.subprocess.Process | None = None
    _starting: asyncio.subprocess.Process | None = None
    _stderr_task: asyncio.Task | None = None
    _reapers: set[asyncio.Task] = set()
    _lock: asyncio.Lock = asyncio.Lock()
    _reference_lock: asyncio.Lock = asyncio.Lock()
    _runtime_revision: str | None = None
    _request_ids = itertools.count(1)
    _unanswered: dict[int, str | None] = {}

    @classmethod
    def is_loaded(cls) -> bool:
        return cls._process is not None and cls._process.returncode is None

    @classmethod
    def command(cls) -> list[str]:
        return [
            str(MingInstaller.runtime_python()),
            "-I",
            # The app verifies its extracted files, so Python must not cache beside them.
            "-X",
            f"pycache_prefix={MingInstaller.install_dir() / 'pycache'}",
            str(WORKER_PATH),
            "--code",
            str(MingInstaller.code_dir()),
            "--model",
            str(MingInstaller.model_dir()),
        ]

    @classmethod
    async def load(cls) -> None:
        await cls.initialize()

    @classmethod
    async def ensure_loaded(cls) -> None:
        if (
            cls.is_loaded()
            and not cls.is_busy()
            and cls._runtime_revision != MingInstaller.runtime_revision()
        ):
            cls.unload()
        await super().ensure_loaded()

    @classmethod
    async def initialize(cls) -> None:
        if not MingInstaller.is_installed():
            raise EngineNotInstalledError(ENGINE_ID)
        if cls.is_loaded():
            cls.touch()
            return
        cls.unload()
        try:
            process = await asyncio.create_subprocess_exec(
                *cls.command(),
                stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE,
                env=worker_environment(),
                limit=PROTOCOL_LINE_LIMIT,
            )
        except OSError:
            log.error(
                "ming.fatal_error",
                extra={"failure_code": "ming_spawn_failed"},
                exc_info=True,
            )
            raise EngineWorkerError(WORKER_FAILED_MESSAGE) from None
        cls._starting = process
        cls._stderr_task = asyncio.create_task(cls._drain_stderr(process))
        try:
            ready = await cls._read_ready(process)
        except BaseException:
            cls.unload()
            raise
        if not ready:
            log.error(
                "ming.fatal_error",
                extra={"failure_code": "ming_initialization_failed"},
            )
            cls.unload()
            raise EngineWorkerError(WORKER_FAILED_MESSAGE)
        cls._starting = None
        cls._process = process
        cls._runtime_revision = MingInstaller.runtime_revision()
        cls.touch()
        log.info("ming.ready")

    @classmethod
    async def _read_ready(cls, process: asyncio.subprocess.Process) -> bool:
        try:
            line = await asyncio.wait_for(
                process.stdout.readline(), timeout=LOAD_TIMEOUT_SECONDS
            )
            message = json.loads(line) if line else {}
        except (TimeoutError, ValueError):
            return False
        return isinstance(message, dict) and bool(message.get("ready"))

    @classmethod
    async def _drain_stderr(cls, process: asyncio.subprocess.Process) -> None:
        stream = process.stderr
        while stream is not None:
            chunk = await stream.read(STDERR_CHUNK_BYTES)
            if not chunk:
                return
            errors = WORKER_EXCEPTION_RE.findall(chunk)
            if errors:
                log.warning(
                    "ming.worker_exception",
                    extra={"error_types": [name.decode() for name in errors]},
                )

    @classmethod
    def unload(cls) -> None:
        processes = [p for p in (cls._process, cls._starting) if p is not None]
        cls._process = None
        cls._starting = None
        drain, cls._stderr_task = cls._stderr_task, None
        cls._lookahead_cache.clear()
        abandoned = [path for path in cls._unanswered.values() if path]
        cls._unanswered.clear()
        for path in abandoned:
            Path(path).unlink(missing_ok=True)
        for process in processes:
            if process.stdin is not None:
                process.stdin.close()
            if process.returncode is None:
                try:
                    process.kill()
                except ProcessLookupError:
                    pass
            log.info("ming.unloaded")
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            return
        waiters = [loop.create_task(process.wait()) for process in processes]
        for task in (*waiters, drain):
            if task is not None:
                cls._reapers.add(task)
                task.add_done_callback(cls._reapers.discard)

    @classmethod
    async def shutdown(cls) -> None:
        cls.unload()
        if cls._reapers:
            await asyncio.gather(*cls._reapers, return_exceptions=True)

    @classmethod
    async def _read_replies(
        cls, process: asyncio.subprocess.Process, request_id: int
    ) -> AsyncGenerator[dict[str, Any], None]:
        """Yield this request's messages, ending with its final reply."""
        loop = asyncio.get_running_loop()
        deadline = loop.time() + REQUEST_TIMEOUT_SECONDS
        while True:
            line = await asyncio.wait_for(
                process.stdout.readline(), timeout=max(deadline - loop.time(), 0.0)
            )
            if not line:
                raise EOFError("worker closed its output")
            reply = json.loads(line)
            reply_id = reply["id"]
            if reply_id not in cls._unanswered:
                raise ValueError("worker replied to a request nobody sent")
            finished = "chunk" not in reply
            if reply_id == request_id:
                if finished:
                    cls._unanswered.pop(request_id)
                yield reply
                if finished:
                    return
            elif finished:
                abandoned_output = cls._unanswered.pop(reply_id)
                if abandoned_output is not None:
                    Path(abandoned_output).unlink(missing_ok=True)

    @classmethod
    def _abandon(cls, process: asyncio.subprocess.Process, request_id: int) -> None:
        if request_id in cls._unanswered and process.stdin is not None:
            process.stdin.write(
                json.dumps({"op": "cancel", "id": request_id}).encode() + b"\n"
            )

    @classmethod
    async def _exchange(
        cls, payload: dict[str, Any]
    ) -> AsyncGenerator[dict[str, Any], None]:
        async with cls._lock:
            process = cls._process
            if (
                process is None
                or process.returncode is not None
                or process.stdin is None
                or process.stdout is None
            ):
                raise EngineWorkerError(WORKER_FAILED_MESSAGE)
            cls.touch()
            request_id = next(cls._request_ids)
            line_out = (
                json.dumps({**payload, "id": request_id}, ensure_ascii=False).encode()
                + b"\n"
            )
            try:
                process.stdin.write(line_out)
                cls._unanswered[request_id] = payload.get("out_path")
                await process.stdin.drain()
                async with aclosing(cls._read_replies(process, request_id)) as replies:
                    async for reply in replies:
                        if reply.get("ok") is False:
                            break
                        yield reply
                    else:
                        return
            except (asyncio.CancelledError, GeneratorExit):
                cls._abandon(process, request_id)
                raise
            except Exception:
                log.error(
                    "ming.worker_protocol_failed",
                    extra={"failure_code": "ming_worker_protocol_failed"},
                    exc_info=True,
                )
                if cls._process is process:
                    cls.unload()
                raise EngineWorkerError(WORKER_FAILED_MESSAGE) from None
            log.warning(
                "ming.request_error",
                extra={
                    "failure_code": "ming_request_failed",
                    "op": payload["op"],
                    "worker_error": str(reply.get("error"))[:ERROR_LOG_CHARS],
                },
            )
            raise EngineWorkerError(WORKER_FAILED_MESSAGE)

    @classmethod
    async def _request(cls, payload: dict[str, Any]) -> dict[str, Any]:
        async with aclosing(cls._exchange(payload)) as replies:
            return [reply async for reply in replies][-1]

    @classmethod
    async def _render(
        cls, payload: dict[str, Any], sample_rate: int = SAMPLE_RATE
    ) -> np.ndarray:
        descriptor, out_path = tempfile.mkstemp(prefix="ming-", suffix=".f32")
        os.close(descriptor)
        try:
            reply = await cls._request({**payload, "out_path": out_path})
            audio = np.fromfile(out_path, dtype="<f4")
        finally:
            Path(out_path).unlink(missing_ok=True)
        if audio.size == 0:
            raise EngineWorkerError(WORKER_FAILED_MESSAGE)
        return resample(audio, int(reply.get("sample_rate", SAMPLE_RATE)), sample_rate)

    @classmethod
    async def _stream(cls, payload: dict[str, Any]) -> AsyncGenerator[np.ndarray, None]:
        heard = False
        async with aclosing(cls._exchange({**payload, "stream": True})) as replies:
            async for reply in replies:
                if "chunk" in reply:
                    heard = True
                    yield np.frombuffer(base64.b64decode(reply["chunk"]), dtype="<f4")
        if not heard:
            raise EngineWorkerError(WORKER_FAILED_MESSAGE)

    @classmethod
    def _builtin_reference_paths(cls, ip: str) -> tuple[Path, Path]:
        stem = hashlib.sha1(ip.encode("utf-8")).hexdigest()[:16]
        directory = MingInstaller.references_dir()
        return directory / f"{stem}.wav", directory / f"{stem}.txt"

    @classmethod
    async def _builtin_reference(cls, voice_id: str) -> Reference:
        record = roster_record(voice_id)
        if record is None:
            raise EngineWorkerError(WORKER_FAILED_MESSAGE)
        ip = invocation_name(record)
        language = reference_language(record["language"])
        text = REFERENCE_TEXTS[language]
        wav_path, text_path = cls._builtin_reference_paths(ip)
        async with cls._reference_lock:
            if not (wav_path.is_file() and text_path.is_file()):
                samples = await cls._render(
                    {
                        "op": "ip_reference",
                        "ip": ip,
                        "text": text,
                        "language": language,
                        "seed": REFERENCE_SEED,
                    }
                )
                wav_path.parent.mkdir(parents=True, exist_ok=True)
                partial = wav_path.with_suffix(".partial.wav")
                sf.write(str(partial), samples, SAMPLE_RATE, subtype="PCM_16")
                os.replace(partial, wav_path)
                text_path.write_text(text, encoding="utf-8")
        return Reference(wav_path, text_path.read_text(encoding="utf-8"))

    @classmethod
    async def reference_for(cls, spec: VoiceSpec) -> Reference:
        custom = ming_voices.get(spec.id)
        if custom is None:
            return await cls._builtin_reference(spec.id)
        wav_path = ming_voices.wav_path(custom.id)
        if not wav_path.is_file():
            raise EngineWorkerError(WORKER_FAILED_MESSAGE)
        return Reference(wav_path, custom.transcript)

    @classmethod
    def resolve(cls, request: SpeechRequest, text: str) -> SpeechRequest:
        return replace(
            request,
            speed=clamp_speed(request.speed),
            lang=ming_language(request.lang or None) or request.voice.lang,
        )

    @classmethod
    def segments(cls, text: str, request: SpeechRequest) -> list[str]:
        streamed = select_task(request.delivery, request.speed).task == TASK_TTS
        return split_segments(text, ramp=not streamed, lang=request.lang)

    @classmethod
    async def prepare(cls, segment: str, request: SpeechRequest) -> MingSegment | None:
        spoken = speakable_keeping_tags(request.rules, segment)
        if spoken is None:
            return None
        await cls.ensure_loaded()
        return MingSegment(
            text=spoken,
            language=request.lang,
            reference=await cls.reference_for(request.voice),
            choice=select_task(request.delivery, request.speed),
            limit_seconds=runaway_limit_seconds(spoken, request.lang),
        )

    @classmethod
    async def synthesize(
        cls, prepared: MingSegment, request: SpeechRequest
    ) -> AsyncGenerator[np.ndarray, None]:
        if not request.interactive or prepared.choice.task != TASK_TTS:
            yield await cls._synthesize_whole(prepared)
            return
        payload = prepared.payload(
            REFERENCE_SEED, prepared.reference.text, settings.AUDIO_SAMPLE_RATE
        )
        remaining = int(prepared.limit_seconds * settings.AUDIO_SAMPLE_RATE)
        async with aclosing(cls._stream(payload)) as chunks:
            async for samples in chunks:
                if samples.size > remaining:
                    cls._log_runaway(prepared, REFERENCE_SEED)
                    yield truncate_runaway(samples, remaining)
                    return
                remaining -= samples.size
                yield samples

    @classmethod
    async def _synthesize_whole(cls, prepared: MingSegment) -> np.ndarray:
        rate = settings.AUDIO_SAMPLE_RATE
        limit = int(prepared.limit_seconds * rate)
        text = prepared.reference.text
        for seed, reference_text in (
            (REFERENCE_SEED, text if prepared.choice.task == TASK_TTS else None),
            (REFERENCE_SEED + 1, text),
        ):
            audio = await cls._render(
                prepared.payload(seed, reference_text, rate), sample_rate=rate
            )
            if audio.size <= limit:
                return audio
            cls._log_runaway(prepared, seed)
        return truncate_runaway(audio, limit)

    @classmethod
    def _log_runaway(cls, prepared: MingSegment, seed: int) -> None:
        log.warning(
            "ming.runaway_segment",
            extra={
                "failure_code": "ming_runaway_segment",
                "task": prepared.choice.task,
                "seed": seed,
                "limit_seconds": round(prepared.limit_seconds, 1),
            },
        )

    @classmethod
    def cached_builtin_reference(cls, voice_id: str) -> Reference | None:
        if ming_voices.get(voice_id) is not None:
            return None
        record = roster_record(voice_id)
        if record is None:
            return None
        wav_path, text_path = cls._builtin_reference_paths(invocation_name(record))
        if not (wav_path.is_file() and text_path.is_file()):
            return None
        return Reference(wav_path, text_path.read_text(encoding="utf-8"))

    @classmethod
    async def prepare_reference(cls, spec: VoiceSpec) -> Reference:
        cached = cls.cached_builtin_reference(spec.id)
        if cached is not None:
            return cached
        cls._active_generations += 1
        try:
            await cls.ensure_loaded()
            return await cls.reference_for(spec)
        finally:
            cls._active_generations -= 1

    @classmethod
    async def design_sample(
        cls, description: str, language: str, text: str
    ) -> np.ndarray:
        cls._active_generations += 1
        try:
            await cls.ensure_loaded()
            for seed in DESIGN_SEEDS:
                samples = await cls._render(
                    {
                        "op": "design",
                        "text": text,
                        "language": language,
                        "description": description,
                        "seed": seed,
                    }
                )
                if is_plausible_design(samples, text, language):
                    return samples
                log.warning(
                    "ming.design_rejected",
                    extra={"failure_code": "ming_design_implausible", "seed": seed},
                )
            raise EngineWorkerError(DESIGN_FAILED_MESSAGE)
        finally:
            cls._active_generations -= 1

    @classmethod
    async def warm_voice(cls, spec: VoiceSpec) -> None:
        cls._active_generations += 1
        try:
            reference = await cls.reference_for(spec)
            await cls._request(
                {"op": "prepare", "reference_wav": str(reference.wav_path)}
            )
        finally:
            cls._active_generations -= 1
