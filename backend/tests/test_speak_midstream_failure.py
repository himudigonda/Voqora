from __future__ import annotations

from unittest.mock import AsyncMock, patch

import numpy as np
import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.services.engine_manager import EngineManager
from app.services.speech_pipeline import interactive_tts_lock


async def _one_chunk_then_fail(*_args, **_kwargs):
    yield np.zeros(10, dtype=np.float32)
    raise RuntimeError("engine worker died")


def test_speak_mid_stream_failure_does_not_end_as_a_clean_response() -> None:
    with (
        patch.object(EngineManager, "ensure_loaded", new=AsyncMock()),
        patch.object(EngineManager, "generate", side_effect=_one_chunk_then_fail),
    ):
        with pytest.raises(RuntimeError, match="engine worker died"):
            TestClient(app).post("/speak", json={"text": "hello", "voice": "af_bella"})
    assert not interactive_tts_lock.locked()
