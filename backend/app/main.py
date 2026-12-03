import asyncio
import logging
import os
from contextlib import asynccontextmanager

import uvicorn
from fastapi import FastAPI

from app.api.ai import router as ai_router
from app.api.article import router as article_router
from app.api.audiobook import router as audiobook_router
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
from app.services.engine_manager import EngineManager
from app.services.ming_engine import MingEngine
from app.services.speech_relay import speech_relay
from app.services.supertonic_engine import SupertonicEngine
from app.services.tts import TTSEngine

os.environ["ANYIO_BACKEND"] = "asyncio"

configure_logging(level=getattr(logging, settings.LOG_LEVEL.upper(), logging.INFO))
log = get_logger("voqora.main")

_PARENT_PID = os.getppid()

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


app = FastAPI(title=settings.PROJECT_NAME, version=settings.VERSION, lifespan=lifespan)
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
