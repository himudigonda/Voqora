"""EngineManager — TTS dispatch layer.

Single point of dispatch for inference. Routes each request to its engine
through one table, so endpoints never import an engine directly.
"""

import asyncio
from collections.abc import AsyncGenerator, Sequence
from contextlib import aclosing

import numpy as np

from app.services import ming_catalog
from app.services import supertonic_catalog as catalog
from app.services.delivery import Delivery
from app.services.engine_errors import (
    EngineBusyError,
    EngineInstallError,
    EngineNotInstalledError,
    UnknownEngineError,
)
from app.services.languages import (
    DEFAULT_VOICE,
    VOICES,
    language_catalog,
    voice_catalog,
)
from app.services.ming_engine import MingEngine
from app.services.ming_installer import MingInstaller
from app.services.ming_voices import ming_voices
from app.services.pronunciation import pronunciations
from app.services.speech_engine import SpeechEngine
from app.services.speech_pipeline import SpeechRequest
from app.services.speech_segments import split_segments
from app.services.supertonic_engine import SupertonicEngine
from app.services.supertonic_installer import SupertonicInstaller
from app.services.tts import TTSEngine
from app.services.voice_blends import voice_blends
from app.services.voices import KOKORO_ENGINE as KOKORO
from app.services.voices import VoiceSpec, voice_spec

SUPERTONIC = catalog.ENGINE_ID
MING = ming_catalog.ENGINE_ID
ENGINES: dict[str, type[SpeechEngine]] = {
    KOKORO: TTSEngine,
    SUPERTONIC: SupertonicEngine,
    MING: MingEngine,
}
INSTALLERS = {SUPERTONIC: SupertonicInstaller, MING: MingInstaller}
ENGINE_IDS = tuple(ENGINES)
KOKORO_VOICES = [voice["id"] for voice in VOICES]
KOKORO_DEFAULT_VOICE = DEFAULT_VOICE
KOKORO_LICENSE = "Apache 2.0"
KOKORO_LANGUAGES = [language["code"] for language in language_catalog()]


class EngineManager:
    @classmethod
    def require_known(cls, engine: str) -> str:
        if engine not in ENGINE_IDS:
            raise UnknownEngineError(engine)
        return engine

    @classmethod
    def is_installed(cls, engine: str) -> bool:
        cls.require_known(engine)
        installer = INSTALLERS.get(engine)
        return installer is None or installer.is_installed()

    @classmethod
    def require_installed(cls, engine: str) -> str:
        if not cls.is_installed(engine):
            raise EngineNotInstalledError(engine)
        return engine

    @classmethod
    def engine_for_voice(cls, voice: str | VoiceSpec) -> str:
        return voice_spec(voice).engine

    @classmethod
    def require_voice_installed(cls, voice: str | VoiceSpec) -> None:
        cls.require_installed(cls.engine_for_voice(voice))

    @classmethod
    def voices(cls, engine: str = KOKORO) -> list[str]:
        cls.require_known(engine)
        if engine == SUPERTONIC:
            return [voice["id"] for voice in catalog.VOICES]
        if engine == MING:
            return [voice["id"] for voice in cls.ming_voice_entries()]
        return KOKORO_VOICES

    @classmethod
    def default_voice(cls, engine: str = KOKORO) -> str:
        cls.require_known(engine)
        if engine == SUPERTONIC:
            return catalog.DEFAULT_VOICE
        if engine == MING:
            return ming_catalog.DEFAULT_VOICE
        return KOKORO_DEFAULT_VOICE

    @classmethod
    def ming_voice_entries(cls) -> list[dict]:
        builtin = [dict(voice) for voice in ming_catalog.VOICES]
        return builtin + [voice.to_entry() for voice in ming_voices.list()]

    @classmethod
    def engines(cls) -> list[dict]:
        supertonic = SupertonicInstaller.status()
        ming = MingInstaller.status()
        return [
            {
                "id": KOKORO,
                "name": "Kokoro",
                "installed": True,
                "downloading": False,
                "progress": 1.0,
                "size_bytes": 0,
                "license": KOKORO_LICENSE,
                "languages": KOKORO_LANGUAGES,
                "voices": voice_catalog(),
                "error": None,
            },
            {
                "id": SUPERTONIC,
                "name": catalog.ENGINE_NAME,
                "installed": supertonic["installed"],
                "downloading": supertonic["downloading"],
                "progress": supertonic["progress"],
                "size_bytes": catalog.MODEL_SIZE_BYTES,
                "license": catalog.LICENSE_SUMMARY,
                "languages": list(catalog.LANGUAGES),
                "voices": [dict(voice) for voice in catalog.VOICES],
                "error": supertonic["error"],
            },
            {
                "id": MING,
                "name": ming_catalog.ENGINE_NAME,
                "installed": ming["installed"],
                "downloading": ming["downloading"],
                "progress": ming["progress"],
                "size_bytes": ming_catalog.SIZE_BYTES,
                "license": ming_catalog.LICENSE_SUMMARY,
                "languages": list(ming_catalog.LANGUAGES),
                "voices": cls.ming_voice_entries(),
                "error": ming["error"],
                "update_available": ming["update_available"],
                "notice": ming_catalog.notice(),
                "capabilities": list(ming_catalog.CAPABILITIES),
                "tags": list(ming_catalog.PARALINGUISTIC_TAGS),
            },
        ]

    @classmethod
    def state(cls) -> dict:
        return {
            "engine": KOKORO,
            "model": "",
            "voices": KOKORO_VOICES,
            "voice_catalog": voice_catalog(),
            "languages": language_catalog(),
            "blends": [blend.to_dict() for blend in voice_blends.list()],
            "engines": cls.engines(),
        }

    @classmethod
    def install(cls, engine: str) -> dict:
        cls.require_known(engine)
        if engine in INSTALLERS:
            INSTALLERS[engine].start()
        return cls.engine_info(engine)

    @classmethod
    async def uninstall(cls, engine: str) -> dict:
        cls.require_known(engine)
        if engine not in INSTALLERS:
            raise EngineInstallError("Kokoro is built in and cannot be removed.")
        if ENGINES[engine].is_busy():
            raise EngineBusyError(
                f"{engine.capitalize()} is loading or speaking. "
                "Try again when it finishes."
            )
        if not INSTALLERS[engine].is_downloading():
            await ENGINES[engine].shutdown()
        await asyncio.to_thread(INSTALLERS[engine].uninstall)
        return cls.engine_info(engine)

    @classmethod
    def engine_info(cls, engine: str) -> dict:
        cls.require_known(engine)
        return next(info for info in cls.engines() if info["id"] == engine)

    @classmethod
    async def ensure_loaded(cls, engine: str = KOKORO) -> None:
        cls.require_installed(engine)
        await ENGINES[engine].ensure_loaded()

    @classmethod
    def touch(cls, engine: str = KOKORO) -> None:
        ENGINES[engine].touch()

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
        book_id: str | None = None,
        delivery: Delivery | None = None,
    ) -> AsyncGenerator[np.ndarray, None]:
        spec = voice_spec(voice)
        chunks = ENGINES[spec.engine].generate(
            text,
            spec,
            speed,
            lang,
            failed_segments,
            pause_scale=pause_scale,
            pronunciation=pronunciations.rules_for(book_id),
            delivery=delivery,
        )
        async with aclosing(chunks):
            async for chunk in chunks:
                yield chunk

    @classmethod
    async def narrate(
        cls,
        segments: Sequence[str],
        voice: str | VoiceSpec,
        speed: float,
        lang: str | None = None,
        failed_segments: list[str] | None = None,
        *,
        pause_scale: float = 1.0,
        book_id: str | None = None,
        delivery: Delivery | None = None,
    ) -> AsyncGenerator[tuple[int, np.ndarray], None]:
        """Render segments for a file: full width, yielding to interactive speech."""
        spec = voice_spec(voice)
        engine = ENGINES[spec.engine]
        await engine.ensure_loaded()
        request = engine.resolve(
            SpeechRequest(
                voice=spec,
                speed=speed,
                lang=lang or "",
                pause_scale=pause_scale,
                rules=pronunciations.rules_for(book_id),
                delivery=delivery,
                interactive=False,
            ),
            " ".join(segments),
        )
        async with aclosing(engine.render(segments, request, failed_segments)) as parts:
            async for index, samples in parts:
                yield index, samples

    @classmethod
    def detected_language(cls, voice: str | VoiceSpec, text: str) -> str | None:
        if voice_spec(voice).engine != SUPERTONIC:
            return None
        return catalog.detect_language(text)

    @classmethod
    def split_segments(cls, text: str) -> list[str]:
        return split_segments(text, ramp=False)

    @classmethod
    async def warm_voice(cls, voice: str) -> None:
        spec = voice_spec(voice)
        await cls.ensure_loaded(spec.engine)
        await ENGINES[spec.engine].warm_voice(spec)

    @classmethod
    async def prewarm(
        cls,
        text: str,
        voice: str,
        speed: float,
        *,
        delivery: Delivery | None = None,
    ) -> None:
        spec = voice_spec(voice)
        await ENGINES[spec.engine].prewarm(
            text,
            SpeechRequest(
                voice=spec,
                speed=speed,
                rules=pronunciations.rules_for(None),
                delivery=delivery,
            ),
        )

    @classmethod
    def is_loaded(cls) -> bool:
        return TTSEngine.is_loaded()

    @classmethod
    def loaded_engines(cls) -> list[str]:
        return [name for name, engine in ENGINES.items() if engine.is_loaded()]
