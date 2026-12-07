"""Structured JSON logging for the Voqora backend (S1-G1).

Uses stdlib only — no new dependency. Bundled PyInstaller binaries stay slim.

Usage:
    from app.core.logging import get_logger
    log = get_logger(__name__)
    log.info("speak.start", extra={"chars": len(text), "voice": voice})

Correlation id flows via a contextvar set by the FastAPI middleware in
`app.api.middleware`. Falls back to `-` when no request is active.
"""

from __future__ import annotations

import json
import logging
import os
import sys
import time
import uuid
from contextvars import ContextVar
from typing import Any

_correlation_id: ContextVar[str] = ContextVar("voqora_correlation_id", default="-")


def set_correlation_id(value: str | None = None) -> str:
    cid = value or uuid.uuid4().hex[:12]
    _correlation_id.set(cid)
    return cid


def current_correlation_id() -> str:
    return _correlation_id.get()


def _is_jsonable(v: Any) -> bool:
    try:
        json.dumps(v)
        return True
    except TypeError:
        return False


def _exception_messages(exc: BaseException | None) -> list[str]:
    messages: list[str] = []
    seen: set[int] = set()
    while exc is not None and id(exc) not in seen:
        seen.add(id(exc))
        if text := str(exc):
            messages.append(text)
        exc = exc.__cause__ or exc.__context__
    return messages


def _scrub(text: str, messages: list[str]) -> str:
    for message in sorted(messages, key=len, reverse=True):
        text = text.replace(message, "<redacted>")
    home = os.path.expanduser("~")
    if home not in ("", "/", "~"):
        text = text.replace(home, "~")
    return text


class _JsonFormatter(logging.Formatter):
    """Render LogRecord as a single-line JSON object."""

    # Caller-supplied `extra` must not override these keys.
    _PROTECTED_KEYS = frozenset({"ts", "level", "logger", "msg", "cid"})
    _SKIPPED_RECORD_KEYS = frozenset(
        {
            "args",
            "asctime",
            "created",
            "exc_info",
            "exc_text",
            "filename",
            "funcName",
            "levelname",
            "levelno",
            "lineno",
            "module",
            "msecs",
            "message",
            "msg",
            "name",
            "pathname",
            "process",
            "processName",
            "relativeCreated",
            "stack_info",
            "thread",
            "threadName",
            "taskName",
        }
    )
    _REDACTED_EXTRA_KEYS = frozenset(
        {
            "error",
            "exception",
            "text",
            "content",
            "prompt",
            "path",
            "api_key",
            "key",
            "token",
            "authorization",
        }
    )

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "ts": time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(record.created))
            + f".{int(record.msecs):03d}Z",
            "level": record.levelname,
            "logger": record.name,
            "msg": record.getMessage(),
            "cid": _correlation_id.get(),
        }
        for k, v in record.__dict__.items():
            if k in self._SKIPPED_RECORD_KEYS or k.startswith("_"):
                continue
            if k in self._PROTECTED_KEYS:
                payload[f"x_{k}"] = v if _is_jsonable(v) else repr(v)
                continue
            if k.lower() in self._REDACTED_EXTRA_KEYS:
                payload[f"{k}_redacted"] = True
                continue
            try:
                json.dumps(v)
                payload[k] = v
            except TypeError:
                payload[k] = repr(v)

        if record.exc_info and record.exc_info[0] is not None:
            exc_type, exc, _ = record.exc_info
            messages = _exception_messages(exc)
            payload["exc_type"] = exc_type.__name__
            payload["traceback"] = _scrub(
                self.formatException(record.exc_info), messages
            )

        return json.dumps(payload, separators=(",", ":"))


_configured = False


def configure(level: int = logging.INFO) -> None:
    """Idempotent root-logger setup. Call once on app startup.

    `level` gates `log.debug(...)` calls (audiobook pipeline / TTS internals)
    that exist in the code but are otherwise permanently invisible — see
    `app.core.config.Settings.LOG_LEVEL`.
    """
    global _configured
    if _configured:
        return
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(_JsonFormatter())
    root = logging.getLogger()
    root.handlers.clear()
    root.addHandler(handler)
    root.setLevel(level)

    for name in ("uvicorn", "uvicorn.access", "uvicorn.error", "httpx", "httpcore"):
        logging.getLogger(name).setLevel(logging.WARNING)

    _configured = True


def get_logger(name: str) -> logging.Logger:
    """Return a logger; configures the root once if not done."""
    if not _configured:
        configure()
    return logging.getLogger(name)
