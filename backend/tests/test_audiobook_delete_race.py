from __future__ import annotations

import asyncio
import os
from unittest.mock import AsyncMock

import pytest

from app.services.audiobook_service import AudiobookService
from app.services.audiobook_store import AudiobookStore


@pytest.mark.asyncio
async def test_phase_write_after_delete_leaves_no_folder_behind(monkeypatch):
    bid = AudiobookStore.create_book("Busy.pdf")
    AudiobookStore.write_meta(
        bid,
        AudiobookStore.initial_meta(
            bid, "Busy.pdf", 1, "kokoro", "af_bella", 1.0, {"cost_usd": 0.0}
        ),
    )
    monkeypatch.setattr(AudiobookService, "_current_book_id", bid)
    monkeypatch.setattr(
        AudiobookService, "is_processing", classmethod(lambda c, b: True)
    )
    monkeypatch.setattr(asyncio, "sleep", AsyncMock())

    assert await AudiobookService.request_delete(bid)
    assert AudiobookStore.read_meta(bid) is None

    AudiobookService._write_json_atomic(AudiobookStore.script_path(bid), {"late": 1})

    AudiobookService._current_book_id = None
    AudiobookService._finish_job(bid)
    assert not os.path.exists(AudiobookStore.book_dir(bid))
    assert AudiobookStore.read_meta(bid) is None
