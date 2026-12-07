import logging
import os
import sys

from pydantic import Field
from pydantic_settings import BaseSettings

_log = logging.getLogger(__name__)


class Settings(BaseSettings):
    PROJECT_NAME: str = "Voqora Backend"
    # Must match the Xcode marketing version; the release preflight checks it.
    VERSION: str = "2.1.13"
    # Release launches must set both VOQORA_IPC settings below; HOST/PORT are dev-only.
    HOST: str = "127.0.0.1"
    PORT: int = 10101

    # validation_alias must stay: a generic IPC_TOKEN env var must not be accepted.
    IPC_TOKEN: str = Field(default="", validation_alias="VOQORA_IPC_TOKEN")
    IPC_LISTENER_FD: int | None = Field(
        default=None, validation_alias="VOQORA_IPC_LISTENER_FD"
    )

    MAX_AUDIOBOOK_UPLOAD_MB: int = 100
    MAX_WAV_CONVERT_MB: int = 200

    # Import and storage limits are deliberately independent.
    MAX_AUDIOBOOK_PAGES: int = 1000
    MAX_DOCX_MEMBERS: int = 1000
    MAX_DOCX_EXPANDED_BYTES: int = 300 * 1024 * 1024
    MAX_DOCX_DOCUMENT_XML_BYTES: int = 64 * 1024 * 1024
    MAX_DOCX_COMPRESSION_RATIO: int = 100
    DOCX_RATIO_CHECK_MIN_BYTES: int = 1024 * 1024
    MAX_EPUB_MEMBERS: int = 5000
    MAX_EPUB_EXPANDED_BYTES: int = 300 * 1024 * 1024
    MAX_EPUB_MEMBER_BYTES: int = 64 * 1024 * 1024
    MAX_EPUB_COMPRESSION_RATIO: int = 100
    MAX_EPUB_COVER_BYTES: int = 20 * 1024 * 1024
    MAX_HTML_SOURCE_BYTES: int = 64 * 1024 * 1024
    MAX_EXTRACTED_TEXT_CHARS: int = 20_000_000
    MAX_COVER_IMAGE_PIXELS: int = 25_000_000
    MAX_PDF_RASTER_PIXELS: int = 16_000_000
    MAX_AUDIOBOOK_DURATION_SECONDS: int = 24 * 60 * 60
    MAX_AUDIOBOOK_LIBRARY_BYTES: int = 20 * 1024 * 1024 * 1024
    MIN_FREE_DISK_BYTES: int = 2 * 1024 * 1024 * 1024

    # Kokoro emits 24 kHz mono.
    AUDIO_SAMPLE_RATE: int = 24000

    DEBUG_ENDPOINTS: bool = False

    LOG_LEVEL: str = "INFO"

    MAX_GEMINI_COST_USD_PER_BOOK: float = 5.0

    MAX_AI_REQUEST_COST_USD: float = 2.0
    MAX_AI_REQUEST_TOKENS: int = 600_000

    AUDIOBOOK_TTS_SEGMENT_PACING_S: float = 0.05

    LOCAL_API_MAX_BODY_BYTES: int = 1024 * 1024
    LOCAL_API_RATE_LIMIT_BURST: int = 60
    LOCAL_API_RATE_LIMIT_PER_SECOND: float = 2.0
    LOCAL_API_MAX_CONNECTIONS: int = 32
    LOCAL_API_START_TIMEOUT_S: float = 5.0
    LOCAL_API_STOP_TIMEOUT_S: float = 5.0
    SPEECH_RELAY_QUEUE_SIZE: int = 16
    SPEECH_RELAY_MAX_SUBSCRIBERS: int = 4

    BASE_DIR: str = os.path.dirname(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    )

    @property
    def RESOURCE_PATH(self) -> str:
        """Returns the path to resources, handling PyInstaller's temp folder."""
        if getattr(sys, "frozen", False):
            return sys._MEIPASS
        else:
            return self.BASE_DIR

    @property
    def MODEL_PATH(self) -> str:
        return os.path.join(self.RESOURCE_PATH, "kokoro-v1.0.onnx")

    @property
    def ACTIVE_MODEL_PATH(self) -> str:
        """Returns INT8 quantized model if present, else falls back to FP32."""
        int8_path = self.MODEL_PATH.replace(".onnx", "-int8.onnx")
        if os.path.exists(int8_path):
            _log.info("config.using_int8_model", extra={"model_variant": "int8"})
            return int8_path
        return self.MODEL_PATH

    @property
    def VOICES_PATH(self) -> str:
        return os.path.join(self.RESOURCE_PATH, "voices-v1.0.bin")

    @property
    def USER_DATA_DIR(self) -> str:
        """Writable user-data dir for audiobooks. Cleaned by `make nuke`."""
        return os.path.expanduser(
            "~/Library/Application Support/com.himudigonda.Voqora"
        )

    @property
    def MODELS_DIR(self) -> str:
        return os.path.join(self.USER_DATA_DIR, "models")

    @property
    def VOICE_BLENDS_PATH(self) -> str:
        return os.path.join(self.USER_DATA_DIR, "voice_blends.json")

    @property
    def MING_VOICES_PATH(self) -> str:
        return os.path.join(self.USER_DATA_DIR, "ming_voices.json")

    @property
    def MING_VOICES_DIR(self) -> str:
        return os.path.join(self.USER_DATA_DIR, "ming_voices")

    @property
    def PRONUNCIATIONS_PATH(self) -> str:
        return os.path.join(self.USER_DATA_DIR, "pronunciations.json")

    @property
    def AUDIOBOOKS_DIR(self) -> str:
        path = os.path.join(self.USER_DATA_DIR, "audiobooks")
        os.makedirs(path, exist_ok=True)
        return path


settings = Settings()
