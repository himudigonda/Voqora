from __future__ import annotations

import asyncio

import pytest

from app.api import ai as ai_api
from app.api.ai import run_until_disconnect


class _BrokenReceiveRequest:
    async def receive(self) -> dict[str, str]:
        raise RuntimeError("transport reset")


@pytest.mark.asyncio
async def test_receive_failure_is_not_reported_as_a_client_disconnect(monkeypatch):
    monkeypatch.setattr(ai_api, "_DISCONNECT_POLL_S", 0.01)

    async def work() -> str:
        await asyncio.sleep(10)
        return "done"

    with pytest.raises(RuntimeError, match="transport reset"):
        await run_until_disconnect(_BrokenReceiveRequest(), work(), 5.0)
