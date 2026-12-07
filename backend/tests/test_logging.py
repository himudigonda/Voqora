"""Tests for app.core.logging (S1-G6)."""

from __future__ import annotations

import json
import logging
import os

import pytest

from app.core import logging as voqora_logging


@pytest.fixture(autouse=True)
def _reset_logging():
    # Make tests independent — reset the singleton-ish state.
    voqora_logging._configured = False  # type: ignore[attr-defined]
    root = logging.getLogger()
    root.handlers.clear()
    voqora_logging.set_correlation_id("test-cid")
    yield
    voqora_logging._configured = False  # type: ignore[attr-defined]


def test_logger_emits_valid_json(capsys):
    log = voqora_logging.get_logger("test_logger")
    log.info("evt.name", extra={"voice": "af_bella", "chars": 42})
    out = capsys.readouterr().out.strip()
    obj = json.loads(out)
    assert obj["level"] == "INFO"
    assert obj["logger"] == "test_logger"
    assert obj["msg"] == "evt.name"
    assert obj["cid"] == "test-cid"
    assert obj["voice"] == "af_bella"
    assert obj["chars"] == 42
    assert "ts" in obj


def test_logger_skips_non_serializable_extras_gracefully(capsys):
    log = voqora_logging.get_logger("test_logger")

    class Weird:
        def __repr__(self) -> str:
            return "<weird>"

    log.info("oddball", extra={"thing": Weird()})
    out = capsys.readouterr().out.strip()
    obj = json.loads(out)
    assert obj["thing"] == "<weird>"


def test_logger_redacts_content_bearing_extra_and_exception_text(capsys):
    log = voqora_logging.get_logger("test_logger")
    canary = "CANARY private document sentence"
    try:
        raise RuntimeError(canary)
    except RuntimeError:
        log.error(
            "processing.failed",
            extra={"error": canary, "path": "/private/book"},
            exc_info=True,
        )
    out = capsys.readouterr().out.strip()
    assert canary not in out
    assert "/private/book" not in out
    obj = json.loads(out)
    assert obj["error_redacted"] is True
    assert obj["path_redacted"] is True
    assert obj["exc_type"] == "RuntimeError"


def test_logger_emits_scrubbed_traceback(capsys):
    log = voqora_logging.get_logger("test_logger")
    canary = "CANARY chained document sentence"
    try:
        try:
            raise KeyError(canary)
        except KeyError as inner:
            raise ValueError("wrapped failure") from inner
    except ValueError:
        log.error("processing.failed", exc_info=True)
    out = capsys.readouterr().out.strip()
    obj = json.loads(out)
    assert obj["exc_type"] == "ValueError"
    assert "exc_message" not in obj
    assert "Traceback (most recent call last)" in obj["traceback"]
    assert "ValueError: <redacted>" in obj["traceback"]
    assert canary not in out
    assert "wrapped failure" not in out
    home = os.path.expanduser("~")
    if home not in ("", "/", "~"):
        assert home not in out


def test_correlation_id_default_when_unset():
    voqora_logging._correlation_id.set("-")  # reset
    assert voqora_logging.current_correlation_id() == "-"


def test_set_correlation_id_round_trip():
    cid = voqora_logging.set_correlation_id("abc-123")
    assert cid == "abc-123"
    assert voqora_logging.current_correlation_id() == "abc-123"


def test_set_correlation_id_generates_when_none():
    cid = voqora_logging.set_correlation_id(None)
    assert isinstance(cid, str) and len(cid) >= 8


def test_configure_is_idempotent(capsys):
    voqora_logging.configure()
    voqora_logging.configure()
    voqora_logging.configure()
    root = logging.getLogger()
    # Three calls but only one handler should be installed.
    assert len(root.handlers) == 1
