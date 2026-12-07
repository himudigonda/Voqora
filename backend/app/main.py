import asyncio
import logging
import math
import os
from contextlib import asynccontextmanager

import uvicorn
from fastapi import FastAPI, Request
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.api.ai import router as ai_router
from app.api.article import router as article_router
from app.api.audiobook import router as audiobook_router
from app.api.errors import ApiError, error_code_for_status
from app.api.export import router as export_router
from app.api.integrations import local_api_server
from app.api.integrations import router as integrations_router
from app.api.middleware import (
    CorrelationMiddleware,
    IPCAuthenticationMiddleware,
    RejectBrowserOriginMiddleware,
)
from app.api.ming import router as ming_router
from app.api.podcast import router as podcast_router
from app.api.pronunciations import router as pronunciations_router
from app.api.tts import router as tts_router
from app.api.voices import router as voices_router
from app.core.config import settings
from app.core.logging import configure as configure_logging
from app.core.logging import get_logger
from app.services import child_processes
from app.services.engine_errors import EngineWorkerError
from app.services.engine_manager import EngineManager
from app.services.ming_engine import MingEngine
from app.services.speech_relay import speech_relay
from app.services.supertonic_engine import SupertonicEngine
from app.services.tts import TTSEngine

os.environ["ANYIO_BACKEND"] = "asyncio"

configure_logging(level=getattr(logging, settings.LOG_LEVEL.upper(), logging.INFO))
log = get_logger("voqora.main")

_PARENT_PID = os.getppid()
ENGINE_UNAVAILABLE_MESSAGE = (
    "Voqora's voice engine stopped before it finished. Try again in a moment."
)

# Hold every spawned bg task so it isn't GC'd before the event loop runs it.
_bg_tasks: set[asyncio.Task] = set()


def _spawn_bg(coro) -> asyncio.Task:
    task = asyncio.create_task(coro)
    _bg_tasks.add(task)
    task.add_done_callback(_bg_tasks.discard)
    return task


async def _parent_watchdog() -> None:
    """Exit if the parent macOS app process disappears (crash, force-kill, etc.).

    Checks every 15 seconds whether the parent PID still exists via signal 0.
    When it's gone, calls os._exit(0) — a hard exit that bypasses Python
    shutdown hooks and ensures no zombie server lingers after an app crash.
    """
    while True:
        await asyncio.sleep(15)
        if os.getppid() != _PARENT_PID:
            log.info("watchdog.parent_gone")
            child_processes.kill_all()
            os._exit(0)


async def _load_engine_background() -> None:
    """Load Kokoro off the event loop so uvicorn starts immediately.

    /health returns {"status": "cold", "loaded": false} until this finishes.
    /speak calls EngineManager.ensure_loaded() which waits transparently.
    Idle-watcher task is started only after the model is in memory.
    """
    try:
        log.info("startup.engine_load.begin")
        await EngineManager.ensure_loaded()
        log.info("startup.engine_load.ready")
    except Exception:
        log.error(
            "startup.engine_load.failed",
            extra={"failure_code": "engine_load_failed"},
            exc_info=True,
        )
        return

    _spawn_bg(TTSEngine.idle_watcher())


@asynccontextmanager
async def lifespan(app: FastAPI):
    _spawn_bg(_load_engine_background())
    _spawn_bg(SupertonicEngine.idle_watcher())
    _spawn_bg(MingEngine.idle_watcher())

    from app.services.audiobook_service import AudiobookService
    from app.services.audiobook_store import AudiobookStore

    AudiobookStore.clear_exports()
    AudiobookService.initialize()
    _spawn_bg(AudiobookService.resume_in_progress())

    _spawn_bg(_parent_watchdog())

    yield
    child_processes.kill_all()
    speech_relay.close_all()
    await MingEngine.shutdown()
    await local_api_server.shutdown()
    from app.services.audiobook_service import AudiobookService as _AS

    await _AS.shutdown(grace_seconds=2.0)


def _json_safe(value):
    if isinstance(value, float) and not math.isfinite(value):
        return repr(value)
    if isinstance(value, str):
        return value.encode("utf-8", "backslashreplace").decode("utf-8")
    if isinstance(value, dict):
        return {_json_safe(key): _json_safe(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_json_safe(item) for item in value]
    return value


async def _validation_error_handler(
    request: Request, exc: RequestValidationError
) -> JSONResponse:
    return JSONResponse(
        status_code=422,
        content={
            "detail": _json_safe(jsonable_encoder(exc.errors())),
            "code": "invalid_request",
        },
    )


async def _http_error_handler(
    request: Request, exc: StarletteHTTPException
) -> JSONResponse:
    code = exc.code if isinstance(exc, ApiError) else None
    return JSONResponse(
        {
            "detail": _json_safe(exc.detail),
            "code": code or error_code_for_status(exc.status_code),
        },
        status_code=exc.status_code,
        headers=exc.headers,
    )


async def _engine_worker_error_handler(
    request: Request, exc: EngineWorkerError
) -> JSONResponse:
    log.error(
        "engine.worker_failed",
        extra={"route": request.url.path, "failure_code": "engine_unavailable"},
        exc_info=exc,
    )
    return JSONResponse(
        {"detail": ENGINE_UNAVAILABLE_MESSAGE, "code": "engine_unavailable"},
        status_code=503,
    )


app = FastAPI(title=settings.PROJECT_NAME, version=settings.VERSION, lifespan=lifespan)
app.add_exception_handler(RequestValidationError, _validation_error_handler)
app.add_exception_handler(StarletteHTTPException, _http_error_handler)
app.add_exception_handler(EngineWorkerError, _engine_worker_error_handler)
app.add_middleware(CorrelationMiddleware)
# Starlette middleware is LIFO: IPC auth must be added last to run first.
app.add_middleware(RejectBrowserOriginMiddleware)
app.add_middleware(IPCAuthenticationMiddleware)


app.include_router(tts_router)
app.include_router(ming_router)
app.include_router(audiobook_router)
app.include_router(voices_router)
app.include_router(pronunciations_router)
app.include_router(export_router)
app.include_router(ai_router)
app.include_router(article_router)
app.include_router(podcast_router)
app.include_router(integrations_router)

if __name__ == "__main__":
    if not settings.IPC_TOKEN:
        raise SystemExit("VOQORA_IPC_TOKEN is required for the local backend.")

    # Inherit the parent-bound listener fd; never rebind from a port number.
    server_options = {
        "workers": 1,
        "loop": "asyncio",
        "log_config": None,
        "access_log": False,
        "timeout_graceful_shutdown": 3,
    }
    if settings.IPC_LISTENER_FD is not None:
        uvicorn.run(app, fd=settings.IPC_LISTENER_FD, **server_options)
    else:
        uvicorn.run(
            app,
            host=settings.HOST,
            port=settings.PORT,
            **server_options,
        )
