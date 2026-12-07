from __future__ import annotations

from unittest.mock import AsyncMock, patch

import pytest
from fastapi.testclient import TestClient

from app.api.errors import error_code_for_status
from app.main import ENGINE_UNAVAILABLE_MESSAGE, app
from app.services.engine_errors import EngineNotInstalledError, EngineWorkerError
from app.services.engine_manager import EngineManager

SPEECH_FAILED = (
    "Speech generation failed. Check that the voice model is available and try again."
)


@pytest.mark.parametrize(
    ("status", "code"),
    [
        (400, "bad_request"),
        (401, "unauthorized"),
        (403, "forbidden"),
        (404, "not_found"),
        (409, "conflict"),
        (413, "too_large"),
        (415, "unsupported_media_type"),
        (416, "range_not_satisfiable"),
        (422, "invalid_request"),
        (429, "rate_limited"),
        (503, "unavailable"),
        (500, "server_error"),
        (504, "server_error"),
        (418, "client_error"),
        (499, "client_error"),
    ],
)
def test_status_maps_to_a_snake_case_code(status: int, code: str) -> None:
    assert error_code_for_status(status) == code


def test_unknown_route_carries_detail_and_code() -> None:
    response = TestClient(app).get("/no-such-route")
    assert response.status_code == 404
    assert response.json() == {"detail": "Not Found", "code": "not_found"}


def test_validation_error_is_invalid_request() -> None:
    response = TestClient(app).post("/speak", json={})
    assert response.status_code == 422
    body = response.json()
    assert isinstance(body["detail"], list)
    assert body["code"] == "invalid_request"


def test_engine_not_installed_uses_the_specific_code() -> None:
    failure = EngineNotInstalledError("ming")
    with patch.object(EngineManager, "require_installed", side_effect=failure):
        response = TestClient(app).post("/engine", json={"engine": "ming"})
    assert response.status_code == 409
    assert response.json() == {"detail": str(failure), "code": "engine_not_installed"}


def test_speech_failure_is_a_coded_json_500() -> None:
    failing = AsyncMock(side_effect=RuntimeError("/Users/someone/kokoro.onnx"))
    with patch.object(EngineManager, "ensure_loaded", new=failing):
        response = TestClient(app).post(
            "/speak", json={"text": "hello", "voice": "af_bella"}
        )
    assert response.status_code == 500
    assert response.json() == {"detail": SPEECH_FAILED, "code": "speech_failed"}
    assert "/Users/" not in response.text


def test_unhandled_engine_worker_error_is_a_503() -> None:
    with patch.object(
        EngineManager, "state", side_effect=EngineWorkerError("worker died")
    ):
        response = TestClient(app).get("/engine")
    assert response.status_code == 503
    assert response.json() == {
        "detail": ENGINE_UNAVAILABLE_MESSAGE,
        "code": "engine_unavailable",
    }


def test_rejected_ipc_token_is_a_coded_401() -> None:
    response = TestClient(app, headers={"X-Voqora-IPC-Token": "wrong"}).get("/health")
    assert response.status_code == 401
    assert response.json() == {
        "detail": "Unauthorized local client.",
        "code": "unauthorized",
    }


def test_browser_origin_is_a_coded_403() -> None:
    response = TestClient(app).get(
        "/health", headers={"Origin": "https://evil.example.com"}
    )
    assert response.status_code == 403
    assert response.json() == {
        "detail": "Cross-origin requests are not permitted.",
        "code": "forbidden",
    }
