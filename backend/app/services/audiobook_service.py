"""AudiobookService — orchestrator for PDF → audiobook pipeline.

Singleton classmethods + ThreadPoolExecutor (mirrors TTSEngine pattern).
One book processes at a time via asyncio.Queue. Each pipeline phase is
idempotent: presence of the per-page output file IS the checkpoint.

Phases:
  extract  → pages/N.txt          (skip if exists)
  clean    → pages/N.clean.txt    (skip if exists; LLM call)
  tts      → audio_pages/N.wav    (skip if exists; preempts to /speak)
  concat   → audio.wav            (cheap; recomputes page_to_time map)

Sections detection lives in Phase 2.
"""

import asyncio
import calendar
import concurrent.futures
import contextlib
import hashlib
import json
import math
import os
import re
import shutil
import struct
import time
import uuid
import wave
from contextlib import aclosing
from typing import Any

import numpy as np
from google.genai import types

from app.core.config import settings as _settings
from app.core.logging import get_logger
from app.services import podcast_library
from app.services.audiobook_store import AudiobookStore, _now_iso
from app.services.delivery import Delivery, delivery_from_record
from app.services.engine_manager import EngineManager
from app.services.import_limits import ImportLimitError
from app.services.llm_cleaner import FLEX_HTTP_OPTIONS, LLMCleaner
from app.services.llm_providers import (
    LLMAuthError,
    LLMCapacityError,
    LLMConfigError,
    LLMCredential,
    LLMRateLimitError,
)
from app.services.pdf_extractor import PDFExtractor, strip_layout_noise
from app.services.speech_pipeline import interactive_tts_lock
from app.services.speech_segments import (
    MAX_PAUSE_SCALE,
    MIN_PAUSE_SCALE,
    segment_pause_seconds,
)
from app.services.text_extractor import TextExtractor
from app.services.text_normalizer import (
    has_residual_markup,
    strip_markdown_for_narration,
)
from app.services.voices import VoiceSpec, voice_with_fallback

log = get_logger(__name__)

_OCR_TEXT_THRESHOLD = 50

_GEMINI_PAGE_TIMEOUT_S = FLEX_HTTP_OPTIONS.timeout / 1000.0

SAMPLE_RATE = _settings.AUDIO_SAMPLE_RATE
BYTES_PER_SAMPLE = 2
WAV_HEADER_SIZE = 44


class AudiobookCancelled(Exception):
    """Raised inside a phase when the user has cancelled the job."""


class PageSegmentsFailed(Exception):
    def __init__(self, failed_segments: list[str]) -> None:
        super().__init__(f"{len(failed_segments)} segment(s) failed to synthesize")
        self.failed_segments = failed_segments


class CostApprovalRequired(Exception):
    """Flex exhausted; a separately priced Standard request needs consent."""

    def __init__(self, required_cap_usd: float):
        self.required_cap_usd = required_cap_usd
        super().__init__("Gemini Standard-tier approval is required.")


class AudiobookLimitError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


_MAX_WAV_PCM_BYTES = 0xFFFFFFFF - 36
_STALE_TMP_AGE_S = 3600.0


def _safe_failure(error: Exception) -> tuple[str, str]:
    """Map internal failures to stable, non-content-bearing UI state."""
    if isinstance(error, AudiobookLimitError):
        return error.code, error.message
    if isinstance(error, ImportLimitError):
        return "import_limit", str(error)
    if isinstance(error, LLMConfigError):
        return error.code, error.user_message
    if isinstance(error, (LLMCapacityError, LLMRateLimitError)):
        return (
            "llm_unavailable",
            "The AI provider is temporarily unavailable. Try again later.",
        )
    if isinstance(error, (OSError, IOError)):
        return "storage_unavailable", "Voqora could not read or write local book data."
    return (
        "processing_failed",
        "This audiobook could not be processed. Try again or re-import it.",
    )


class AudiobookService:
    _executor: concurrent.futures.ThreadPoolExecutor | None = None
    _queue: asyncio.Queue | None = None
    _worker_task: asyncio.Task | None = None
    _current_book_id: str | None = None
    _scheduled_book_ids: set[str] = set()
    _pending_removals: set[str] = set()
    _subscribers: dict[str, list[asyncio.Queue]] = {}
    _job_keys: dict[str, LLMCredential | None] = {}
    _cancel_flags: dict[str, bool] = {}
    _CLEAN_PARALLELISM = 4

    _BUDGET_LEDGER_VERSION = 1

    @classmethod
    def _new_budget(cls, cap_usd: float) -> dict[str, Any]:
        return {
            "ledger_version": cls._BUDGET_LEDGER_VERSION,
            "cap_usd": cap_usd,
            "pricing_version": LLMCleaner.PRICING_VERSION,
            "ledger": [],
            "actual_usd": 0.0,
            "reserved_usd": 0.0,
            "available_usd": cap_usd,
        }

    @classmethod
    def _budget_summary(cls, budget: dict[str, Any]) -> dict[str, Any]:
        ledger = list(budget.get("ledger") or [])
        actual = sum(
            float(entry.get("actual_usd") or 0.0)
            for entry in ledger
            if entry.get("state") == "reconciled"
        )
        outstanding = sum(
            float(entry.get("reserved_usd") or 0.0)
            for entry in ledger
            if entry.get("state") == "reserved"
        )
        cap = max(0.0, float(budget.get("cap_usd") or 0.0))
        budget.update(
            ledger_version=cls._BUDGET_LEDGER_VERSION,
            pricing_version=LLMCleaner.PRICING_VERSION,
            actual_usd=round(actual, 8),
            reserved_usd=round(outstanding, 8),
            available_usd=round(max(0.0, cap - actual - outstanding), 8),
        )
        return budget

    @classmethod
    async def _reserve_llm_operation(
        cls,
        book_id: str,
        *,
        operation: str,
        reserved_usd: float,
        tier: str = "flex",
    ) -> str | None:
        """Persist a conservative spend reservation before provider dispatch."""
        if reserved_usd < 0:
            raise ValueError("A provider reservation cannot be negative.")

        def reserve(meta: dict[str, Any]) -> str | None:
            budget = dict(
                meta.get("budget")
                or cls._new_budget(_settings.MAX_GEMINI_COST_USD_PER_BOOK)
            )
            cls._budget_summary(budget)
            committed = float(budget["actual_usd"]) + float(budget["reserved_usd"])
            if committed + reserved_usd > float(budget["cap_usd"]) + 1e-9:
                meta["budget"] = budget
                return None
            receipt_id = uuid.uuid4().hex
            ledger = list(budget.get("ledger") or [])
            ledger.append(
                {
                    "id": receipt_id,
                    "operation": operation,
                    "tier": tier,
                    "pricing_version": LLMCleaner.PRICING_VERSION,
                    "state": "reserved",
                    "reserved_usd": round(reserved_usd, 8),
                    "created_at": _now_iso(),
                }
            )
            budget["ledger"] = ledger
            meta["budget"] = cls._budget_summary(budget)
            return receipt_id

        _, receipt_id = await AudiobookStore.mutate_meta(book_id, reserve)
        return receipt_id

    @classmethod
    async def _release_llm_reservation(
        cls, book_id: str, receipt_id: str | None
    ) -> None:
        if receipt_id is None:
            return

        def release(meta: dict[str, Any]) -> None:
            budget = dict(meta.get("budget") or {})
            ledger = list(budget.get("ledger") or [])
            for entry in ledger:
                if entry.get("id") == receipt_id and entry.get("state") == "reserved":
                    entry.update(state="released", released_at=_now_iso())
                    break
            budget["ledger"] = ledger
            meta["budget"] = cls._budget_summary(budget)

        await AudiobookStore.mutate_meta(book_id, release)

    @classmethod
    async def _reconcile_llm_operation(
        cls,
        book_id: str,
        receipt_id: str,
        usage: Any | None,
        credential: LLMCredential | None = None,
    ) -> None:
        """Record actual provider usage, retaining reservation if usage is absent."""
        if usage is None:
            return

        if isinstance(usage, (tuple, list)):
            usable = [
                item
                for item in usage
                if getattr(item, "input_tokens", None) is not None
                and getattr(item, "output_tokens", None) is not None
            ]
            if not usable:
                return
            receipts = usable
        else:
            receipts = [usage]

        def reconcile(meta: dict[str, Any]) -> None:
            budget = dict(meta.get("budget") or {})
            ledger = list(budget.get("ledger") or [])
            for entry in ledger:
                if entry.get("id") != receipt_id or entry.get("state") != "reserved":
                    continue
                actual_usd = sum(
                    LLMCleaner.cost_for_tokens(
                        int(item.input_tokens),
                        int(item.output_tokens),
                        tier=item.tier,
                        provider=getattr(item, "provider", "google"),
                        model=getattr(item, "model", ""),
                        credential=credential,
                    )
                    for item in receipts
                )
                entry.update(
                    state="reconciled",
                    actual_usd=round(actual_usd, 8),
                    input_tokens=sum(int(item.input_tokens) for item in receipts),
                    output_tokens=sum(int(item.output_tokens) for item in receipts),
                    reconciled_at=_now_iso(),
                )
                break
            budget["ledger"] = ledger
            meta["budget"] = cls._budget_summary(budget)

        await AudiobookStore.mutate_meta(book_id, reconcile)

    @classmethod
    async def _request_standard_approval(
        cls, book_id: str, *, operation: str, standard_reservation_usd: float
    ) -> float:
        """Persist the exact minimum cap before exposing an approval choice."""

        def request(meta: dict[str, Any]) -> float:
            budget = dict(
                meta.get("budget")
                or cls._new_budget(_settings.MAX_GEMINI_COST_USD_PER_BOOK)
            )
            cls._budget_summary(budget)
            committed = float(budget["actual_usd"]) + float(budget["reserved_usd"])
            required = round(committed + standard_reservation_usd, 8)
            budget["cost_approval"] = {
                "operation": operation,
                "required_cap_usd": required,
                "current_cap_usd": float(budget["cap_usd"]),
                "tier": "standard",
                "pricing_version": LLMCleaner.PRICING_VERSION,
            }
            meta["budget"] = budget
            return required

        _, required = await AudiobookStore.mutate_meta(book_id, request)
        return float(required or 0.0)

    @classmethod
    async def resolve_cost_approval(
        cls,
        book_id: str,
        credential: LLMCredential | None,
        *,
        approve: bool,
        new_cap_usd: float | None,
    ) -> bool:
        """Apply an explicit Standard approval or finish the remaining work locally."""
        meta = AudiobookStore.read_meta(book_id)
        if meta is None:
            return False
        approval = dict((meta.get("budget") or {}).get("cost_approval") or {})
        required = float(approval.get("required_cap_usd") or 0.0)
        if approve:
            if (
                new_cap_usd is None
                or not math.isfinite(new_cap_usd)
                or new_cap_usd + 1e-9 < required
            ):
                raise ValueError(
                    "The approved cap must cover the displayed Standard request."
                )

            def approve_mutation(current: dict[str, Any]) -> None:
                budget = dict(current.get("budget") or {})
                budget["cap_usd"] = round(float(new_cap_usd), 8)
                budget.pop("cost_approval", None)
                current["budget"] = cls._budget_summary(budget)
                current["gemini_tier"] = "standard"
                current["status"] = "queued"
                current["error"] = None
                current["error_code"] = None
                current["llm_provider"] = credential.provider if credential else None
                current["llm_model"] = credential.resolved_model if credential else None

            await AudiobookStore.mutate_meta(book_id, approve_mutation)
        else:

            def local_mutation(current: dict[str, Any]) -> None:
                budget = dict(current.get("budget") or {})
                budget.pop("cost_approval", None)
                current["budget"] = cls._budget_summary(budget)
                current["uses_gemini_cleanup"] = False
                current["gemini_tier"] = "flex"
                current["status"] = "queued"
                current["error"] = None
                current["error_code"] = None
                current["llm_provider"] = None
                current["llm_model"] = None

            await AudiobookStore.mutate_meta(book_id, local_mutation)
        await cls.enqueue(book_id, credential if approve else None)
        return True

    @classmethod
    def initialize(cls) -> None:
        if cls._executor is None:
            cls._executor = concurrent.futures.ThreadPoolExecutor(max_workers=1)
        if cls._queue is None:
            cls._queue = asyncio.Queue(maxsize=256)
        if cls._worker_task is None or cls._worker_task.done():
            cls._worker_task = asyncio.create_task(cls._worker_loop())

    @classmethod
    async def shutdown(cls, grace_seconds: float = 2.0) -> None:
        """Graceful shutdown — used by FastAPI lifespan. See HARD-073.

        - Cancel the worker loop so the current pipeline coroutine stops at
          its next `_check_cancel()` point (between pages).
        - Wait up to `grace_seconds` for it to actually exit before forcing
          the executor down.
        - If a book is mid-flight, leave its status at whatever phase it was
          in — `resume_in_progress` on next launch will flip `cleaning` to
          `needs_key` and auto-resume `tts`/`concatenating`.
        """
        if cls._worker_task is not None and not cls._worker_task.done():
            cls._worker_task.cancel()
            try:
                await asyncio.wait_for(cls._worker_task, timeout=grace_seconds)
            except (TimeoutError, asyncio.CancelledError):
                pass
        if cls._executor is not None:
            cls._executor.shutdown(wait=False, cancel_futures=True)
            cls._executor = None
        cls._worker_task = None

    @classmethod
    async def _worker_loop(cls) -> None:
        assert cls._queue is not None
        while True:
            book_id = await cls._queue.get()
            try:
                cls._current_book_id = book_id
                await cls._run_pipeline(book_id)
            except Exception as e:
                error_code, error_message = _safe_failure(e)
                log.error(
                    "audiobook.pipeline_fatal",
                    extra={
                        "book_id": book_id,
                        "failure_code": error_code,
                        "error_type": type(e).__name__,
                    },
                )
                if AudiobookStore.read_meta(book_id) is not None:
                    await AudiobookStore.update_meta(
                        book_id,
                        status="failed",
                        error=error_message,
                        error_code=error_code,
                    )
                    cls._emit(
                        book_id, "failed", error=error_message, error_code=error_code
                    )
            finally:
                cls._finish_job(book_id)
                cls._queue.task_done()

    @classmethod
    def _finish_job(cls, book_id: str) -> None:
        cls._current_book_id = None
        cls._cancel_flags.pop(book_id, None)
        cls._job_keys.pop(book_id, None)
        cls._scheduled_book_ids.discard(book_id)
        if book_id in cls._pending_removals:
            cls._pending_removals.discard(book_id)
            AudiobookStore.delete_book(book_id)

    @classmethod
    async def enqueue(cls, book_id: str, credential: LLMCredential | None) -> None:
        cls.initialize()
        assert cls._queue is not None
        if book_id in cls._scheduled_book_ids:
            return
        cls._scheduled_book_ids.add(book_id)
        cls._job_keys[book_id] = credential
        cls._cancel_flags.pop(book_id, None)
        try:
            queued_patch: dict[str, Any] = {
                "status": "queued",
                "error": None,
                "error_code": None,
            }
            if credential is not None:
                queued_patch["llm_provider"] = credential.provider
                queued_patch["llm_model"] = credential.resolved_model
            updated = await AudiobookStore.update_meta(book_id, **queued_patch)
            if not updated:
                cls._scheduled_book_ids.discard(book_id)
                cls._job_keys.pop(book_id, None)
                return
            await cls._queue.put(book_id)
        except Exception:
            cls._scheduled_book_ids.discard(book_id)
            cls._job_keys.pop(book_id, None)
            raise

    @classmethod
    async def start(
        cls, book_id: str, credential: LLMCredential | None, *, uses_llm_cleanup: bool
    ) -> bool:
        """Atomically claim a ready book and queue its first processing run.

        The claim is made before the first await. This prevents a double-click
        or retrying client from changing cleanup settings or the in-memory API
        key for a job that another request has just started.
        """
        cls.initialize()
        assert cls._queue is not None
        if book_id in cls._scheduled_book_ids:
            return False
        cls._scheduled_book_ids.add(book_id)
        cls._job_keys[book_id] = credential
        cls._cancel_flags.pop(book_id, None)
        try:
            existing_budget = (AudiobookStore.read_meta(book_id) or {}).get("budget")
            updated = await AudiobookStore.update_meta(
                book_id,
                uses_gemini_cleanup=uses_llm_cleanup,
                llm_provider=(
                    credential.provider if uses_llm_cleanup and credential else None
                ),
                llm_model=(
                    credential.resolved_model
                    if uses_llm_cleanup and credential
                    else None
                ),
                status="queued",
                error=None,
                error_code=None,
                budget=(
                    cls._budget_summary(dict(existing_budget))
                    if existing_budget
                    else cls._new_budget(_settings.MAX_GEMINI_COST_USD_PER_BOOK)
                ),
            )
            if not updated:
                cls._scheduled_book_ids.discard(book_id)
                cls._job_keys.pop(book_id, None)
                return False
            await cls._queue.put(book_id)
            return True
        except Exception:
            cls._scheduled_book_ids.discard(book_id)
            cls._job_keys.pop(book_id, None)
            raise

    @classmethod
    def cancel(cls, book_id: str) -> bool:
        """Mark a running job for cancellation. Phases observe between pages."""
        cls._cancel_flags[book_id] = True
        return True

    @classmethod
    def is_processing(cls, book_id: str) -> bool:
        """Return True if this book is the currently-running job (or queued)."""
        if book_id in cls._scheduled_book_ids or cls._current_book_id == book_id:
            return True
        meta = AudiobookStore.read_meta(book_id)
        if meta is None:
            return False
        return meta.get("status") in {
            "queued",
            "extracting",
            "cleaning",
            "sectioning",
            "tts",
            "concatenating",
        }

    @classmethod
    async def request_delete(cls, book_id: str) -> bool:
        """Coordinated delete: if the book is being processed, cancel the
        pipeline first and wait briefly for it to exit at the next page
        boundary. If it is still running after that, remove the row now and
        the directory when the pipeline exits. If not processing, delete now.
        Returns True if the book existed."""
        meta = AudiobookStore.read_meta(book_id)
        if meta is None:
            return False
        if cls.is_processing(book_id):
            cls.cancel(book_id)
            for _ in range(50):
                if cls._current_book_id != book_id:
                    break
                await asyncio.sleep(0.1)
        if cls._current_book_id == book_id:
            AudiobookStore.delete_book(book_id, remove_files=False)
            cls._pending_removals.add(book_id)
        else:
            AudiobookStore.delete_book(book_id)
        if cls._current_book_id != book_id:
            cls._cancel_flags.pop(book_id, None)
        cls._job_keys.pop(book_id, None)
        return True

    @classmethod
    async def request_delete_all(cls) -> int:
        """Coordinate cancellation before removing every local book.

        Snapshot IDs first so an in-flight worker cannot resurrect a row after
        the delete. `request_delete` already waits for the current pipeline at
        safe phase boundaries and is idempotent for books deleted in between.
        """
        book_ids = [book.get("book_id") for book in AudiobookStore.list_books()]
        deleted = 0
        for book_id in book_ids:
            if isinstance(book_id, str) and await cls.request_delete(book_id):
                deleted += 1
        return deleted

    @classmethod
    async def retry_failed(
        cls,
        book_id: str,
        credential: LLMCredential | None,
        *,
        cleanup: bool = True,
    ) -> int:
        meta = AudiobookStore.read_meta(book_id)
        if meta is None:
            return 0
        failed = list(meta.get("failed_pages") or [])
        page_status: dict[str, str] = dict(meta.get("page_status") or {})
        status = meta.get("status")
        resumable_states = {"failed", "needs_key", "cancelled"}
        if not failed and status not in resumable_states:
            return 0
        for n in failed:
            needs_reclean = page_status.get(str(n), "cleaning_failed") in (
                "cleaning_failed",
                "cost_capped",
            )
            paths = [
                AudiobookStore.page_audio_path(book_id, n),
                AudiobookStore.page_timing_path(book_id, n),
            ]
            if needs_reclean:
                paths.append(AudiobookStore.page_clean_path(book_id, n))
                paths.append(AudiobookStore.page_raw_path(book_id, n))
            for p in paths:
                try:
                    if os.path.exists(p):
                        os.remove(p)
                except OSError:
                    pass
            page_status.pop(str(n), None)
        for p in (
            AudiobookStore.audio_path(book_id),
            AudiobookStore.transcript_path(book_id),
        ):
            try:
                if os.path.exists(p):
                    os.remove(p)
            except OSError:
                pass
        patch: dict[str, Any] = {
            "failed_pages": [],
            "page_status": page_status,
            "error": None,
            "error_code": None,
            "status": "queued",
        }
        if not cleanup:
            credential = None
            patch.update(
                uses_gemini_cleanup=False,
                gemini_tier="flex",
                llm_provider=None,
                llm_model=None,
            )
        await AudiobookStore.update_meta(book_id, **patch)
        await cls.enqueue(book_id, credential)
        return len(failed)

    @classmethod
    def _check_cancel(cls, book_id: str) -> None:
        if cls._cancel_flags.get(book_id):
            raise AudiobookCancelled(book_id)

    _SSE_QUEUE_MAXSIZE = 256

    @classmethod
    def subscribe(cls, book_id: str) -> asyncio.Queue:
        q: asyncio.Queue = asyncio.Queue(maxsize=cls._SSE_QUEUE_MAXSIZE)
        cls._subscribers.setdefault(book_id, []).append(q)
        return q

    @classmethod
    def unsubscribe(cls, book_id: str, q: asyncio.Queue) -> None:
        subs = cls._subscribers.get(book_id, [])
        if q in subs:
            subs.remove(q)
        if not subs:
            cls._subscribers.pop(book_id, None)

    @classmethod
    def _emit(cls, book_id: str, event_type: str, **data: Any) -> None:
        payload = {"type": event_type, "book_id": book_id, **data}
        for q in cls._subscribers.get(book_id, []):
            try:
                q.put_nowait(payload)
            except asyncio.QueueFull:
                log.debug(
                    "audiobook.sse_queue_full_dropping_oldest",
                    extra={"book_id": book_id, "event_type": event_type},
                )
                try:
                    q.get_nowait()
                except asyncio.QueueEmpty:
                    pass
                q.put_nowait(payload)

    @staticmethod
    def sweep_stale_tmp_files(root: str, max_age_s: float = _STALE_TMP_AGE_S) -> int:
        cutoff = time.time() - max_age_s
        removed = 0
        for directory, _, names in os.walk(root):
            for name in names:
                if not name.endswith(".tmp"):
                    continue
                path = os.path.join(directory, name)
                try:
                    if os.path.getmtime(path) < cutoff:
                        os.remove(path)
                        removed += 1
                except OSError:
                    log.warning(
                        "audiobook.tmp_sweep_failed",
                        extra={"failure_code": "tmp_sweep_failed"},
                    )
        return removed

    @classmethod
    async def resume_in_progress(cls) -> None:
        """Scan store for in-progress books. If cleaning was in flight (needs key),
        flag as needs_key. Otherwise auto-resume non-clean phases."""
        cls.initialize()
        await asyncio.get_running_loop().run_in_executor(
            cls._executor, cls.sweep_stale_tmp_files, AudiobookStore.root_dir()
        )
        for meta in AudiobookStore.list_books():
            status = meta.get("status")
            if status not in {
                "queued",
                "extracting",
                "cleaning",
                "sectioning",
                "tts",
                "concatenating",
            }:
                continue
            book_id = meta.get("book_id", "<unknown>")
            try:
                uses_llm_cleanup = bool(meta.get("uses_gemini_cleanup", True))
                if status == "cleaning" and uses_llm_cleanup:
                    await AudiobookStore.update_meta(book_id, status="needs_key")
                elif status in {"tts", "concatenating"} or not uses_llm_cleanup:
                    await cls.enqueue(book_id, None)
                else:
                    await AudiobookStore.update_meta(book_id, status="needs_key")
            except Exception:
                log.exception(
                    "audiobook.resume_failed",
                    extra={"book_id": book_id, "status": status},
                )

    @classmethod
    async def _run_pipeline(cls, book_id: str) -> None:
        meta = AudiobookStore.read_meta(book_id)
        if meta is None:
            log.warning("audiobook.meta_missing", extra={"book_id": book_id})
            return

        credential = cls._job_keys.get(book_id)

        try:
            if podcast_library.is_podcast(meta):
                await cls._phase_prepare_script(book_id)
            else:
                await cls._phase_extract(book_id)
                await cls._phase_clean(book_id, credential)
                meta = AudiobookStore.read_meta(book_id) or meta
                await cls._phase_section(book_id, credential, meta)
            meta = AudiobookStore.read_meta(book_id) or meta
            await cls._phase_tts(book_id, meta)
            actual = await cls._phase_concat(book_id, meta)
            failed_pages = list(
                (AudiobookStore.read_meta(book_id) or {}).get("failed_pages") or []
            )
            actual["failed_pages"] = failed_pages
            actual["failed_count"] = len(failed_pages)
            final_meta = await AudiobookStore.update_meta(
                book_id, status="done", actual=actual, error=None
            )
            cls._emit(
                book_id,
                "done",
                actual=actual,
                failed_pages=final_meta.get("failed_pages") or [],
            )
        except AudiobookCancelled:
            if AudiobookStore.read_meta(book_id) is not None:
                await AudiobookStore.update_meta(
                    book_id, status="cancelled", error="Cancelled by user."
                )
            cls._emit(book_id, "cancelled", error="Cancelled by user.")
            log.info("audiobook.cancelled", extra={"book_id": book_id})
        except LLMConfigError as config_error:
            await AudiobookStore.update_meta(
                book_id,
                status="failed",
                error=config_error.user_message,
                error_code=config_error.code,
            )
            cls._emit(
                book_id,
                "failed",
                error=config_error.user_message,
                error_code=config_error.code,
            )
            log.warning("audiobook.failed_bad_api_key", extra={"book_id": book_id})
        except CostApprovalRequired as approval:
            message = (
                "Gemini Flex capacity is unavailable. Approve Standard-tier work "
                f"with a per-book cap of at least ${approval.required_cap_usd:.2f}, "
                "or finish locally."
            )
            await AudiobookStore.update_meta(
                book_id,
                status="needs_cost_approval",
                error=message,
                error_code="needs_cost_approval",
            )
            cls._emit(
                book_id,
                "needs_cost_approval",
                error=message,
                required_cap_usd=approval.required_cap_usd,
            )
        except Exception as e:
            log.error(
                "audiobook.run_pipeline_failed",
                extra={
                    "book_id": book_id,
                    "failure_code": _safe_failure(e)[0],
                    "error_type": type(e).__name__,
                },
            )
            error_code, error_message = _safe_failure(e)
            await AudiobookStore.update_meta(
                book_id,
                status="failed",
                error=error_message,
                error_code=error_code,
            )
            cls._emit(book_id, "failed", error=error_message, error_code=error_code)
        finally:
            cls._cancel_flags.pop(book_id, None)

    @classmethod
    async def _phase_prepare_script(cls, book_id: str) -> None:
        cls._check_cancel(book_id)
        await asyncio.get_running_loop().run_in_executor(
            cls._executor, podcast_library.materialize_turn_pages, book_id
        )

    @classmethod
    async def _phase_extract(cls, book_id: str) -> None:
        await AudiobookStore.update_meta(book_id, status="extracting")
        cls._emit(book_id, "phase_started", phase="extracting")
        loop = asyncio.get_running_loop()

        meta = AudiobookStore.read_meta(book_id) or {}
        file_ext = meta.get("file_ext", "pdf")
        is_pdf = file_ext == "pdf"
        source_path = AudiobookStore.source_file_path(book_id, file_ext)

        if is_pdf:
            page_count = await loop.run_in_executor(
                cls._executor, PDFExtractor.page_count, source_path
            )
            await loop.run_in_executor(
                cls._executor, PDFExtractor.render_cover, book_id
            )
        else:
            stored_count = int(
                (AudiobookStore.read_meta(book_id) or {}).get("page_count") or 0
            )
            if stored_count and os.path.exists(
                AudiobookStore.page_raw_path(book_id, 1)
            ):
                page_count = stored_count
            else:
                page_count = await loop.run_in_executor(
                    cls._executor, TextExtractor.page_count, source_path
                )
            await loop.run_in_executor(
                cls._executor, TextExtractor.render_cover, book_id
            )

        seen_content_hashes: set[str] = set()

        page_status: dict[str, str] = dict(
            (AudiobookStore.read_meta(book_id) or {}).get("page_status") or {}
        )

        for n in range(1, page_count + 1):
            cls._check_cancel(book_id)
            async with interactive_tts_lock:
                pass
            out = AudiobookStore.page_raw_path(book_id, n)
            if not os.path.exists(out):
                if is_pdf:
                    await loop.run_in_executor(
                        cls._executor, PDFExtractor.extract_one, book_id, n
                    )
                else:
                    await loop.run_in_executor(
                        cls._executor, TextExtractor.extract_one, book_id, n
                    )

            clean_path = AudiobookStore.page_clean_path(book_id, n)
            if os.path.exists(out):
                try:
                    with open(out, encoding="utf-8") as f:
                        raw = f.read()
                    stripped = raw.strip()
                    if len(stripped) > 100:
                        h = hashlib.md5(stripped.encode()).hexdigest()
                        if h in seen_content_hashes:
                            if not os.path.exists(clean_path):
                                tmp = clean_path + ".tmp"
                                os.makedirs(os.path.dirname(clean_path), exist_ok=True)
                                with open(tmp, "w", encoding="utf-8") as f:
                                    f.write("-")
                                os.replace(tmp, clean_path)
                            page_status[str(n)] = "duplicate"
                        else:
                            seen_content_hashes.add(h)
                except OSError:
                    pass

            await AudiobookStore.update_meta(
                book_id,
                phase_progress={"page_done": n, "page_total": page_count},
                page_status=page_status,
            )
            cls._emit(
                book_id, "page_done", phase="extracting", page=n, total=page_count
            )

        await AudiobookStore.update_meta(book_id, page_count=page_count)
        cls._emit(book_id, "phase_finished", phase="extracting")

    @staticmethod
    def _outline_sections(outline: list[dict], page_count: int) -> list[dict]:
        def distinct_by_page(entries: list[dict]) -> list[dict]:
            seen: set[int] = set()
            kept: list[dict] = []
            for entry in entries:
                if entry["start_page"] not in seen:
                    seen.add(entry["start_page"])
                    kept.append(entry)
            return kept

        levels = sorted({int(entry.get("level", 0)) for entry in outline})
        chosen: list[dict] = []
        for level in levels:
            candidates = distinct_by_page(
                [e for e in outline if int(e.get("level", 0)) == level]
            )
            if len(candidates) >= 2:
                chosen = candidates
                break
        if not chosen:
            chosen = distinct_by_page(
                [e for e in outline if int(e.get("level", 0)) == levels[0]]
            )

        ordered = sorted(chosen, key=lambda entry: entry["start_page"])
        sections: list[dict] = []
        for i, entry in enumerate(ordered):
            end_page = (
                ordered[i + 1]["start_page"] - 1 if i + 1 < len(ordered) else page_count
            )
            sections.append(
                {
                    "title": entry["title"],
                    "start_page": entry["start_page"],
                    "end_page": max(entry["start_page"], end_page),
                }
            )
        return sections

    @classmethod
    async def _phase_section(
        cls, book_id: str, credential: LLMCredential | None, meta: dict[str, Any]
    ) -> None:
        if meta.get("sections") and meta.get("sections_source") != "fallback":
            cls._emit(book_id, "phase_finished", phase="sectioning")
            return
        await AudiobookStore.update_meta(book_id, status="sectioning")
        cls._emit(book_id, "phase_started", phase="sectioning")

        file_ext = meta.get("file_ext", "pdf")
        page_count = int(meta.get("page_count") or 0)
        loop = asyncio.get_running_loop()

        uses_llm_cleanup = bool(meta.get("uses_gemini_cleanup", True))
        source_path = AudiobookStore.source_file_path(book_id, file_ext)
        outline: list[dict] | None
        if file_ext == "pdf":
            outline = await loop.run_in_executor(
                cls._executor, PDFExtractor.read_outline, source_path
            )
        elif file_ext == "md" and not uses_llm_cleanup:
            outline = None
        else:
            outline = await loop.run_in_executor(
                cls._executor, TextExtractor.read_outline, source_path
            )
        if outline:
            outline = [e for e in outline if 1 <= e["start_page"] <= page_count]

        sections: list[dict] = []
        if outline:
            sections = cls._outline_sections(outline, page_count)
            if sections and sections[0]["start_page"] > 1:
                sections.insert(
                    0,
                    {
                        "title": "Front Matter",
                        "start_page": 1,
                        "end_page": sections[0]["start_page"] - 1,
                    },
                )
        elif not uses_llm_cleanup and file_ext == "md":
            sections = await loop.run_in_executor(
                cls._executor,
                TextExtractor.detect_markdown_sections,
                source_path,
                page_count,
            )
        elif uses_llm_cleanup and credential:
            cleaned_pages: list[str] = []
            for n in range(1, page_count + 1):
                p = AudiobookStore.page_clean_path(book_id, n)
                if not os.path.exists(p):
                    cleaned_pages.append("")
                    continue
                with open(p, encoding="utf-8") as f:
                    cleaned_pages.append(f.read())
            input_chars, chunk_count = LLMCleaner.section_reservation_envelope(
                cleaned_pages
            )
            gemini_tier = str(meta.get("gemini_tier") or "flex")
            receipt_id = await cls._reserve_llm_operation(
                book_id,
                operation="section_detection",
                reserved_usd=LLMCleaner.section_reservation_cost_usd(
                    input_chars, chunk_count, tier=gemini_tier, credential=credential
                ),
                tier=gemini_tier,
            )
            try:
                if receipt_id is None:
                    log.warning(
                        "audiobook.sections_cost_capped", extra={"book_id": book_id}
                    )
                    sections = []
                else:
                    section_call = (
                        LLMCleaner.detect_sections(
                            credential,
                            cleaned_pages,
                            start_tier=types.ServiceTier.STANDARD,
                        )
                        if gemini_tier == "standard"
                        else LLMCleaner.detect_sections(credential, cleaned_pages)
                    )
                    sections = await asyncio.wait_for(
                        section_call,
                        timeout=120.0,
                    )
                    await cls._reconcile_llm_operation(
                        book_id,
                        receipt_id,
                        getattr(sections, "usage", None),
                        credential,
                    )
            except TimeoutError:
                log.warning(
                    "audiobook.sections_timeout",
                    extra={"book_id": book_id},
                    exc_info=True,
                )
                sections = []
            except LLMConfigError:
                await cls._release_llm_reservation(book_id, receipt_id)
                raise
            except LLMCapacityError:
                await cls._release_llm_reservation(book_id, receipt_id)
                if gemini_tier == "standard":
                    raise
                required_cap = await cls._request_standard_approval(
                    book_id,
                    operation="section_detection",
                    standard_reservation_usd=LLMCleaner.section_reservation_cost_usd(
                        input_chars, chunk_count, tier="standard", credential=credential
                    ),
                )
                raise CostApprovalRequired(required_cap)
            except Exception:
                log.warning(
                    "audiobook.sections_failed",
                    extra={
                        "book_id": book_id,
                        "failure_code": "section_detection_failed",
                    },
                    exc_info=True,
                )
                sections = []

        sections_source = "detected"
        if not sections:
            sections_source = "fallback"
            sections = cls._fallback_sections(page_count, meta.get("title"))

        cls._check_cancel(book_id)

        await AudiobookStore.update_meta(
            book_id,
            sections_source=sections_source,
            sections=[
                {
                    **s,
                    "title": strip_markdown_for_narration(s.get("title", "")).strip()
                    or s.get("title", ""),
                    "start_time": 0.0,
                }
                for s in sections
            ],
        )
        cls._emit(book_id, "phase_finished", phase="sectioning")

    _FALLBACK_SECTION_PAGES = 15

    @classmethod
    def _fallback_sections(
        cls, page_count: int, title: str | None
    ) -> list[dict[str, Any]]:
        if page_count <= cls._FALLBACK_SECTION_PAGES:
            return [
                {
                    "title": title or "Audiobook",
                    "start_page": 1,
                    "end_page": max(1, page_count),
                }
            ]
        return [
            {
                "title": f"Part {part}",
                "start_page": start,
                "end_page": min(start + cls._FALLBACK_SECTION_PAGES - 1, page_count),
            }
            for part, start in enumerate(
                range(1, page_count + 1, cls._FALLBACK_SECTION_PAGES), start=1
            )
        ]

    @classmethod
    async def _phase_clean(cls, book_id: str, credential: LLMCredential | None) -> None:
        await AudiobookStore.update_meta(book_id, status="cleaning")
        cls._emit(book_id, "phase_started", phase="cleaning")

        meta = AudiobookStore.read_meta(book_id) or {}
        file_ext = meta.get("file_ext", "pdf")
        is_pdf = file_ext == "pdf"
        uses_llm_cleanup = bool(meta.get("uses_gemini_cleanup", True))
        gemini_tier = str(meta.get("gemini_tier") or "flex")
        page_count = int(meta.get("page_count") or 0)
        failed: list[int] = list(meta.get("failed_pages") or [])
        text_layer_pdf = is_pdf and meta.get("is_image_only") is False

        pending = [
            n
            for n in range(1, page_count + 1)
            if not os.path.exists(AudiobookStore.page_clean_path(book_id, n))
        ]
        done_count = page_count - len(pending)

        sem = asyncio.Semaphore(cls._CLEAN_PARALLELISM)
        state_lock = asyncio.Lock()
        progress = {"done": done_count}
        receipts: list[str] = []
        provider_name = credential.name if credential else "The AI provider"
        if uses_llm_cleanup and pending and not credential:
            raise LLMAuthError(
                "Add an AI provider in Settings to clean up this audiobook."
            )
        reads_images = (
            credential.spec.supports_vision(credential.resolved_model)
            if credential
            else None
        )

        async def mark_page_failed(n: int, status: str, error: str = "") -> None:
            """Record a page as needing regeneration and tell the UI.

            Every failure branch in this phase funnels through here. The two
            timeout branches used to skip it entirely, which made them the only
            failures that never reached `failed_pages` -- and `retry_failed()`
            iterates exactly that list, so "Retry failed pages" silently
            refused to touch the very pages that had fallen back to raw,
            uncleaned text. Re-running produced an identical result every time
            and only a full re-upload cleared it.
            """
            async with state_lock:
                failed.append(n)
                current_meta = AudiobookStore.read_meta(book_id) or {}
                page_status = dict(current_meta.get("page_status") or {})
                page_status[str(n)] = status
                await AudiobookStore.update_meta(
                    book_id, failed_pages=failed, page_status=page_status
                )
            cls._emit(book_id, "page_failed", phase="cleaning", page=n, error=error)

        async def clean_one(n: int) -> None:
            async with sem:
                async with interactive_tts_lock:
                    pass
                cls._check_cancel(book_id)

                raw_path = AudiobookStore.page_raw_path(book_id, n)
                if not os.path.exists(raw_path):
                    return
                with open(raw_path, encoding="utf-8") as f:
                    raw_text = f.read()

                is_blank_text_page = False
                if text_layer_pdf and not raw_text.strip() and reads_images is False:
                    is_blank_text_page = True
                elif text_layer_pdf and not raw_text.strip():
                    has_images = await asyncio.get_running_loop().run_in_executor(
                        cls._executor,
                        PDFExtractor.page_has_images,
                        AudiobookStore.source_file_path(book_id, file_ext),
                        n,
                    )
                    is_blank_text_page = not has_images
                is_ocr = (
                    is_pdf
                    and not is_blank_text_page
                    and len(raw_text.strip()) < _OCR_TEXT_THRESHOLD
                )
                local_text = strip_layout_noise(raw_text) if is_pdf else raw_text
                receipt_id: str | None = None
                cannot_read_scan = uses_llm_cleanup and is_ocr and reads_images is False
                if uses_llm_cleanup and not cannot_read_scan and not is_blank_text_page:
                    receipt_id = await cls._reserve_llm_operation(
                        book_id,
                        operation="ocr_page" if is_ocr else "clean_page",
                        reserved_usd=LLMCleaner.clean_reservation_cost_usd(
                            len(raw_text),
                            tier=gemini_tier,
                            image_input=is_ocr,
                            credential=credential,
                        ),
                        tier=gemini_tier,
                    )
                    if receipt_id is not None:
                        receipts.append(receipt_id)
                cost_capped = (
                    uses_llm_cleanup
                    and not cannot_read_scan
                    and not is_blank_text_page
                    and receipt_id is None
                )

                try:
                    if is_blank_text_page:
                        cleaned = "-"
                    elif cannot_read_scan:
                        cleaned = local_text
                        await mark_page_failed(
                            n,
                            "cleaning_failed",
                            f"{provider_name} cannot read scanned pages with "
                            "this model. Choose a model with vision.",
                        )
                    elif not uses_llm_cleanup:
                        cleaned = local_text
                    elif cost_capped:
                        log.warning(
                            "audiobook.clean_cost_capped",
                            extra={"book_id": book_id, "page": n},
                        )
                        cleaned = local_text
                        await mark_page_failed(
                            n,
                            "cost_capped",
                            "Per-book AI cleanup cost cap reached; "
                            "narrated with local cleanup instead.",
                        )
                    elif is_ocr:
                        source_path = AudiobookStore.source_file_path(book_id, file_ext)
                        image_bytes = await asyncio.get_running_loop().run_in_executor(
                            cls._executor,
                            PDFExtractor.render_page_image,
                            source_path,
                            n,
                        )
                        try:
                            ocr_call = (
                                LLMCleaner.ocr_page(
                                    credential,
                                    image_bytes,
                                    start_tier=types.ServiceTier.STANDARD,
                                )
                                if gemini_tier == "standard"
                                else LLMCleaner.ocr_page(credential, image_bytes)
                            )
                            cleaned = await asyncio.wait_for(
                                ocr_call,
                                timeout=_GEMINI_PAGE_TIMEOUT_S,
                            )
                            await cls._reconcile_llm_operation(
                                book_id,
                                receipt_id,
                                getattr(cleaned, "usage", None),
                                credential,
                            )
                        except TimeoutError:
                            log.warning(
                                "audiobook.ocr_timeout",
                                extra={"book_id": book_id, "page": n},
                                exc_info=True,
                            )
                            cleaned = local_text
                            await mark_page_failed(n, "cleaning_failed")
                    else:
                        try:
                            clean_call = (
                                LLMCleaner.clean_page(
                                    credential,
                                    raw_text,
                                    start_tier=types.ServiceTier.STANDARD,
                                )
                                if gemini_tier == "standard"
                                else LLMCleaner.clean_page(credential, raw_text)
                            )
                            cleaned = await asyncio.wait_for(
                                clean_call,
                                timeout=_GEMINI_PAGE_TIMEOUT_S,
                            )
                            await cls._reconcile_llm_operation(
                                book_id,
                                receipt_id,
                                getattr(cleaned, "usage", None),
                                credential,
                            )
                        except TimeoutError:
                            log.warning(
                                "audiobook.clean_timeout",
                                extra={"book_id": book_id, "page": n},
                                exc_info=True,
                            )
                            cleaned = local_text
                            await mark_page_failed(n, "cleaning_failed")
                except LLMConfigError:
                    raise
                except LLMCapacityError:
                    await cls._release_llm_reservation(book_id, receipt_id)
                    if gemini_tier == "standard":
                        raise
                    required_cap = await cls._request_standard_approval(
                        book_id,
                        operation="ocr_page" if is_ocr else "clean_page",
                        standard_reservation_usd=LLMCleaner.clean_reservation_cost_usd(
                            len(raw_text),
                            tier="standard",
                            image_input=is_ocr,
                            credential=credential,
                        ),
                    )
                    raise CostApprovalRequired(required_cap)
                except Exception:
                    log.warning(
                        "audiobook.clean_failed",
                        extra={
                            "book_id": book_id,
                            "page": n,
                            "failure_code": "page_cleaning_failed",
                        },
                        exc_info=True,
                    )
                    cleaned = local_text
                    await mark_page_failed(
                        n,
                        "cleaning_failed",
                        f"{provider_name} could not clean this page.",
                    )

                if uses_llm_cleanup and not cost_capped:
                    residual = has_residual_markup(cleaned)
                    if residual:
                        log.warning(
                            "audiobook.llm_residual_markup",
                            extra={
                                "book_id": book_id,
                                "page": n,
                                "constructs": residual,
                            },
                        )
                cleaned = strip_markdown_for_narration(cleaned) or "-"

                out = AudiobookStore.page_clean_path(book_id, n)
                tmp = out + ".tmp"
                with open(tmp, "w", encoding="utf-8") as f:
                    f.write(cleaned)
                os.replace(tmp, out)

                async with state_lock:
                    progress["done"] += 1
                    await AudiobookStore.update_meta(
                        book_id,
                        phase_progress={
                            "page_done": progress["done"],
                            "page_total": page_count,
                        },
                    )
                cls._emit(
                    book_id,
                    "page_done",
                    phase="cleaning",
                    page=n,
                    total=page_count,
                )

        # gather does not cancel siblings on error; cancel them explicitly
        tasks: list[asyncio.Task] = [
            asyncio.ensure_future(clean_one(n)) for n in pending
        ]
        remaining: set[asyncio.Task] = set(tasks)
        try:
            while remaining:
                done, remaining = await asyncio.wait(
                    remaining, timeout=0.1, return_when=asyncio.FIRST_COMPLETED
                )
                auth_failed = any(
                    t.done()
                    and not t.cancelled()
                    and isinstance(t.exception(), LLMConfigError)
                    for t in done
                )
                approval_required = any(
                    t.done()
                    and not t.cancelled()
                    and isinstance(t.exception(), CostApprovalRequired)
                    for t in done
                )
                if remaining and (
                    cls._cancel_flags.get(book_id) or auth_failed or approval_required
                ):
                    for t in remaining:
                        t.cancel()
        finally:
            for t in tasks:
                if not t.done():
                    t.cancel()
            if tasks:
                await asyncio.gather(*tasks, return_exceptions=True)

        config_exc: LLMConfigError | None = None
        cost_approval_exc: CostApprovalRequired | None = None
        was_cancelled = False
        other_exc: Exception | None = None
        for t in tasks:
            if t.cancelled():
                was_cancelled = True
                continue
            exc = t.exception()
            if exc is None:
                continue
            if isinstance(exc, LLMConfigError):
                config_exc = config_exc or exc
            elif isinstance(exc, CostApprovalRequired):
                cost_approval_exc = cost_approval_exc or exc
            elif isinstance(exc, AudiobookCancelled):
                was_cancelled = True
            else:
                other_exc = other_exc or exc

        if config_exc is not None:
            for receipt_id in receipts:
                await cls._release_llm_reservation(book_id, receipt_id)
            raise config_exc
        if cost_approval_exc is not None:
            raise cost_approval_exc
        if was_cancelled:
            raise AudiobookCancelled(book_id)
        if other_exc is not None:
            raise other_exc

        cls._emit(book_id, "phase_finished", phase="cleaning")

    @classmethod
    async def _phase_tts(cls, book_id: str, meta: dict[str, Any]) -> None:
        page_count = int(meta.get("page_count") or 0)
        page_done = 0
        while page_done < page_count and os.path.exists(
            AudiobookStore.page_audio_path(book_id, page_done + 1)
        ):
            page_done += 1
        await AudiobookStore.update_meta(
            book_id,
            status="tts",
            phase_progress={"page_done": page_done, "page_total": page_count},
        )
        cls._emit(
            book_id, "phase_started", phase="tts", page=page_done, total=page_count
        )

        voice = cls._book_voice(book_id, meta)
        speed = float(meta.get("speed") or 1.0)
        pause_scale = _book_pause_scale(meta)
        delivery = delivery_from_record(meta.get("delivery"))
        plan = (
            podcast_library.turn_plan(book_id)
            if podcast_library.is_podcast(meta)
            else None
        )
        failed: list[int] = list(
            (AudiobookStore.read_meta(book_id) or {}).get("failed_pages") or []
        )

        produced = sum(
            os.path.getsize(path)
            for path in (
                AudiobookStore.page_audio_path(book_id, n)
                for n in range(1, page_count + 1)
            )
            if os.path.exists(path)
        )

        for n in range(1, page_count + 1):
            cls._check_cancel(book_id)
            async with interactive_tts_lock:
                await EngineManager.ensure_loaded(voice.engine)

            out_path = AudiobookStore.page_audio_path(book_id, n)
            if os.path.exists(out_path):
                cls._emit(book_id, "page_done", phase="tts", page=n, total=page_count)
                continue

            clean_path = AudiobookStore.page_clean_path(book_id, n)
            timing_path = AudiobookStore.page_timing_path(book_id, n)
            cls._remove_quietly(timing_path)
            if not os.path.exists(clean_path):
                cls._write_silence_wav(out_path, 0.5)
            else:
                with open(clean_path, encoding="utf-8") as f:
                    text = f.read().strip() or "-"

                if text == "-":
                    cls._write_silence_wav(out_path, 0.3)
                else:
                    try:
                        samples, lines = await cls._generate_full_page(
                            book_id,
                            text,
                            plan[n - 1].voice if plan else voice,
                            speed,
                            pause_scale=pause_scale,
                            delivery=delivery,
                        )
                        if plan:
                            samples = _with_trailing_pause(
                                samples, plan[n - 1].pause_after_seconds
                            )
                        cls._write_json_atomic(timing_path, {"lines": lines})
                        cls._write_wav_from_samples(out_path, samples)
                        produced += os.path.getsize(out_path)
                        cls._enforce_narration_limits(produced)
                    except (AudiobookCancelled, AudiobookLimitError):
                        raise
                    except Exception:
                        log.warning(
                            "audiobook.tts_failed",
                            extra={
                                "book_id": book_id,
                                "page": n,
                                "failure_code": "page_tts_failed",
                            },
                            exc_info=True,
                        )
                        failed.append(n)
                        current_meta = AudiobookStore.read_meta(book_id) or {}
                        page_status = dict(current_meta.get("page_status") or {})
                        page_status[str(n)] = "tts_failed"
                        await AudiobookStore.update_meta(
                            book_id, failed_pages=failed, page_status=page_status
                        )
                        cls._emit(
                            book_id,
                            "page_failed",
                            phase="tts",
                            page=n,
                            error="Narration could not generate this page.",
                            error_code="tts_failed",
                        )
                        cls._remove_quietly(timing_path)
                        cls._write_silence_wav(out_path, 0.5)

            EngineManager.touch(voice.engine)
            await AudiobookStore.update_meta(
                book_id,
                phase_progress={"page_done": n, "page_total": page_count},
            )
            cls._emit(book_id, "page_done", phase="tts", page=n, total=page_count)

        cls._emit(book_id, "phase_finished", phase="tts")

    @classmethod
    def _book_voice(cls, book_id: str, meta: dict[str, Any]) -> VoiceSpec:
        requested = meta.get("voice") or EngineManager.default_voice()
        spec = voice_with_fallback(requested, meta.get("voice_fallback"))
        if spec.id != requested:
            log.warning(
                "audiobook.voice_fallback",
                extra={
                    "book_id": book_id,
                    "fallback": spec.id,
                    "failure_code": "book_voice_unavailable",
                },
            )
        return spec

    @classmethod
    async def _generate_full_page(
        cls,
        book_id: str,
        text: str,
        voice: str | VoiceSpec,
        speed: float,
        *,
        pause_scale: float = 1.0,
        delivery: Delivery | None = None,
    ) -> tuple[np.ndarray, list[dict[str, Any]]]:
        """Synthesize a page into one float32 array plus per-sentence timings.

        Segments render in parallel at the engine's offline width, and no new
        one starts while interactive speech is active.

        `book_id` is checked for cancellation between segments — not just at
        the page boundary in `_phase_tts`'s loop — so a mid-page cancel
        responds within roughly one segment's synthesis time instead of
        waiting for the whole (possibly multi-segment) page to finish.
        """
        plan = [
            (paragraph, segment, index == len(segments) - 1)
            for paragraph, unit in _speech_units(text)
            for segments in [EngineManager.split_segments(unit)]
            for index, segment in enumerate(segments)
        ]
        chunks: list[list[np.ndarray]] = [[] for _ in plan]
        failed_segments: list[str] = []
        async with aclosing(
            EngineManager.narrate(
                [segment for _, segment, _ in plan],
                voice,
                speed,
                EngineManager.detected_language(voice, text),
                failed_segments,
                pause_scale=pause_scale,
                book_id=book_id,
                delivery=delivery,
            )
        ) as narration:
            async for index, samples in narration:
                cls._check_cancel(book_id)
                chunks[index].append(samples)
        timings: list[tuple[int, str, int, int, bool]] = []
        cursor = 0
        for (paragraph, segment, ends_unit), parts in zip(plan, chunks, strict=True):
            start = cursor
            cursor += sum(len(part) for part in parts)
            timings.append((paragraph, segment, start, cursor, ends_unit))
        if failed_segments:
            raise PageSegmentsFailed(failed_segments)
        if not cursor:
            return np.zeros(int(0.3 * SAMPLE_RATE), dtype=np.float32), []
        return (
            np.concatenate([part for parts in chunks for part in parts]),
            _sentence_lines(timings),
        )

    @classmethod
    def _enforce_narration_limits(cls, produced_bytes: int) -> None:
        max_bytes = min(
            _MAX_WAV_PCM_BYTES,
            _settings.MAX_AUDIOBOOK_DURATION_SECONDS * SAMPLE_RATE * BYTES_PER_SAMPLE,
        )
        if produced_bytes > max_bytes:
            raise AudiobookLimitError(
                "duration_limit",
                "This book is longer than Voqora's 24-hour narration limit.",
            )
        root = AudiobookStore.root_dir()
        if shutil.disk_usage(root).free < _settings.MIN_FREE_DISK_BYTES:
            raise AudiobookLimitError(
                "storage_full",
                "Your Mac is almost out of disk space. Free some space, then retry.",
            )

    @staticmethod
    def _write_concatenated_wav(
        book_id: str,
        page_count: int,
        total_pcm_bytes: int,
        tmp_path: str,
        out_path: str,
    ) -> None:
        free = shutil.disk_usage(os.path.dirname(out_path)).free
        if free < total_pcm_bytes + WAV_HEADER_SIZE + _settings.MIN_FREE_DISK_BYTES:
            raise AudiobookLimitError(
                "storage_full",
                "Your Mac is almost out of disk space. Free some space, then retry.",
            )
        try:
            with open(tmp_path, "wb") as out:
                out.write(_wav_header(total_pcm_bytes))
                for n in range(1, page_count + 1):
                    p = AudiobookStore.page_audio_path(book_id, n)
                    if not os.path.exists(p):
                        continue
                    with open(p, "rb") as f:
                        f.seek(WAV_HEADER_SIZE)
                        shutil.copyfileobj(f, out, 1 << 20)
            os.replace(tmp_path, out_path)
        except BaseException:
            with contextlib.suppress(OSError):
                os.remove(tmp_path)
            raise

    @classmethod
    def _write_transcript(
        cls,
        book_id: str,
        page_count: int,
        page_to_time: dict[str, float],
        total_seconds: float,
        sections: list[dict[str, Any]],
        meta: dict[str, Any],
    ) -> int:
        page_texts: dict[str, str] = {}
        for n in range(1, page_count + 1):
            path = AudiobookStore.page_clean_path(book_id, n)
            if os.path.exists(path):
                with open(path, encoding="utf-8") as f:
                    page_texts[str(n)] = f.read()
        page_status = dict(meta.get("page_status") or {})
        transcript = {
            "book_id": book_id,
            "sections": sections,
            "page_to_time": page_to_time,
            "total_audio_seconds": total_seconds,
            "pages": page_texts,
            "page_status": page_status,
            "lines": cls._timed_lines(
                book_id,
                page_count,
                page_to_time,
                page_status,
                float(meta.get("speed") or 1.0),
                _book_pause_scale(meta),
                cls._speaker_labels(book_id, meta),
            ),
        }
        if podcast_library.is_podcast(meta):
            transcript["kind"] = meta["kind"]
            transcript["speakers"] = list(meta.get("speakers") or [])
        tpath = AudiobookStore.transcript_path(book_id)
        tmp = tpath + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(transcript, f, ensure_ascii=False)
        os.replace(tmp, tpath)
        return sum(len(text.split()) for text in page_texts.values())

    @classmethod
    async def _phase_concat(cls, book_id: str, meta: dict[str, Any]) -> dict[str, Any]:
        await AudiobookStore.update_meta(book_id, status="concatenating")
        cls._emit(book_id, "phase_started", phase="concatenating")

        page_count = int(meta.get("page_count") or 0)
        out_path = AudiobookStore.audio_path(book_id)
        tmp_path = out_path + ".tmp"

        page_bytes: list[int] = []
        for n in range(1, page_count + 1):
            p = AudiobookStore.page_audio_path(book_id, n)
            if not os.path.exists(p):
                page_bytes.append(0)
                continue
            sz = os.path.getsize(p) - WAV_HEADER_SIZE
            page_bytes.append(max(0, sz))

        total_pcm_bytes = sum(page_bytes)
        page_to_time: dict[str, float] = {}
        cumulative = 0
        for n, sz in enumerate(page_bytes, start=1):
            page_to_time[str(n)] = cumulative / (SAMPLE_RATE * BYTES_PER_SAMPLE)
            cumulative += sz
        total_seconds = total_pcm_bytes / (SAMPLE_RATE * BYTES_PER_SAMPLE)
        if total_pcm_bytes > _MAX_WAV_PCM_BYTES:
            raise AudiobookLimitError(
                "duration_limit",
                "This book is longer than Voqora's 24-hour narration limit.",
            )

        await asyncio.to_thread(
            cls._write_concatenated_wav,
            book_id,
            page_count,
            total_pcm_bytes,
            tmp_path,
            out_path,
        )

        existing_sections = list(meta.get("sections") or [])
        if not existing_sections:
            existing_sections = [
                {
                    "title": meta.get("title", "Audiobook"),
                    "start_page": 1,
                    "end_page": page_count,
                }
            ]
        timed_sections: list[dict[str, Any]] = []
        for s in existing_sections:
            sp = int(s.get("start_page", 1))
            timed_sections.append(
                {
                    "title": s.get("title", "Section"),
                    "start_page": sp,
                    "end_page": int(s.get("end_page", sp)),
                    "start_time": page_to_time.get(str(sp), 0.0),
                }
            )

        await AudiobookStore.update_meta(
            book_id,
            page_to_time=page_to_time,
            total_audio_seconds=total_seconds,
            sections=timed_sections,
        )

        current_meta = AudiobookStore.read_meta(book_id) or meta
        try:
            words_actual = await asyncio.to_thread(
                cls._write_transcript,
                book_id,
                page_count,
                page_to_time,
                total_seconds,
                timed_sections,
                current_meta,
            )
        except Exception as exc:
            log.warning(
                "audiobook.transcript_write_failed",
                extra={"book_id": book_id, "failure_code": "transcript_write_failed"},
                exc_info=True,
            )
            raise RuntimeError("Failed to write transcript") from exc

        created_at = meta.get("created_at", _now_iso())
        try:
            t_created = calendar.timegm(time.strptime(created_at, "%Y-%m-%dT%H:%M:%SZ"))
            processing_seconds = max(0.0, time.time() - t_created)
        except Exception:
            log.warning(
                "audiobook.processing_seconds_unavailable",
                extra={"book_id": book_id, "created_at": str(created_at)},
                exc_info=True,
            )
            processing_seconds = 0.0

        budget = cls._budget_summary(dict(current_meta.get("budget") or {}))
        ledger = budget.get("ledger") or []
        tokens_used = sum(
            int(entry.get("input_tokens") or 0) + int(entry.get("output_tokens") or 0)
            for entry in ledger
        )
        cost_actual = float(budget.get("actual_usd") or 0.0) + float(
            budget.get("reserved_usd") or 0.0
        )
        actual = {
            "pages": page_count,
            "words": words_actual,
            "audio_seconds": total_seconds,
            "processing_seconds": processing_seconds,
            "sections": len(timed_sections),
            "tokens_used": tokens_used,
            "cost_usd": cost_actual,
        }
        cls._emit(book_id, "phase_finished", phase="concatenating")
        return actual

    @classmethod
    def _timed_lines(
        cls,
        book_id: str,
        page_count: int,
        page_to_time: dict[str, float],
        page_status: dict[str, str],
        speed: float = 1.0,
        pause_scale: float = 1.0,
        speakers: dict[str, dict[str, str]] | None = None,
    ) -> dict[str, list[dict[str, Any]]]:
        lines: dict[str, list[dict[str, Any]]] = {}
        speakers = speakers or {}
        for n in range(1, page_count + 1):
            key = str(n)
            if page_status.get(key) in _SILENT_PAGE_STATUSES:
                continue
            path = AudiobookStore.page_timing_path(book_id, n)
            try:
                with open(path, encoding="utf-8") as f:
                    page_lines = json.load(f).get("lines") or []
            except FileNotFoundError:
                page_lines = cls._align_page_from_audio(book_id, n, speed, pause_scale)
            except (OSError, ValueError):
                continue
            offset = page_to_time.get(key, 0.0)
            lines[key] = [
                {
                    "paragraph": int(line["paragraph"]),
                    "text": str(line["text"]),
                    "start": round(offset + float(line["start"]), 3),
                    "end": round(offset + float(line["end"]), 3),
                    **speakers.get(key, {}),
                }
                for line in page_lines
                if isinstance(line, dict) and line.get("text")
            ]
        return lines

    @classmethod
    def _align_page_from_audio(
        cls, book_id: str, n: int, speed: float, pause_scale: float = 1.0
    ) -> list[dict[str, Any]]:
        try:
            with open(
                AudiobookStore.page_clean_path(book_id, n), encoding="utf-8"
            ) as f:
                text = f.read().strip()
            with wave.open(AudiobookStore.page_audio_path(book_id, n), "rb") as wf:
                samples = np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)
        except (OSError, EOFError, wave.Error):
            return []
        if not text or text == "-":
            return []
        page_lines = _aligned_page_lines(text, samples, speed, pause_scale)
        try:
            cls._write_json_atomic(
                AudiobookStore.page_timing_path(book_id, n), {"lines": page_lines}
            )
        except OSError:
            log.warning(
                "audiobook.timing_write_failed",
                extra={"book_id": book_id, "page": n},
                exc_info=True,
            )
        return page_lines

    @classmethod
    def backfill_transcript_lines(cls, book_id: str) -> None:
        meta = AudiobookStore.read_meta(book_id) or {}
        if meta.get("status") != "done":
            return
        path = AudiobookStore.transcript_path(book_id)
        try:
            with open(path, encoding="utf-8") as f:
                transcript = json.load(f)
        except (OSError, ValueError):
            return
        if not isinstance(transcript, dict):
            return
        existing = transcript.get("lines") or {}
        page_status = transcript.get("page_status") or {}
        page_to_time = transcript.get("page_to_time") or {}
        missing = [
            key
            for key in page_to_time
            if key not in existing
            and page_status.get(key) not in _SILENT_PAGE_STATUSES
            and not os.path.exists(AudiobookStore.page_timing_path(book_id, int(key)))
            and os.path.exists(AudiobookStore.page_audio_path(book_id, int(key)))
        ]
        if not missing:
            return
        transcript["lines"] = cls._timed_lines(
            book_id,
            max(int(key) for key in page_to_time),
            page_to_time,
            page_status,
            float(meta.get("speed") or 1.0),
            _book_pause_scale(meta),
            cls._speaker_labels(book_id, meta),
        )
        if transcript["lines"] != existing:
            cls._write_json_atomic(path, transcript)

    @staticmethod
    def _speaker_labels(
        book_id: str, meta: dict[str, Any]
    ) -> dict[str, dict[str, str]]:
        if not podcast_library.is_podcast(meta):
            return {}
        return podcast_library.speaker_labels(book_id)

    @staticmethod
    def _remove_quietly(path: str) -> None:
        try:
            os.remove(path)
        except FileNotFoundError:
            pass
        except OSError:
            log.warning(
                "audiobook.remove_failed",
                extra={"failure_code": "file_remove_failed"},
                exc_info=True,
            )

    @staticmethod
    def _write_json_atomic(path: str, payload: dict[str, Any]) -> None:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = f"{path}.{uuid.uuid4().hex}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False)
        os.replace(tmp, path)

    @staticmethod
    def _write_wav_from_samples(path: str, samples: np.ndarray) -> None:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = f"{path}.{uuid.uuid4().hex}.tmp"
        clipped = np.clip(samples, -1.0, 1.0)
        pcm = (clipped * 32767).astype(np.int16).tobytes()
        with wave.open(tmp, "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(SAMPLE_RATE)
            wf.writeframes(pcm)
        os.replace(tmp, path)

    @staticmethod
    def _write_silence_wav(path: str, duration_sec: float) -> None:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        n_samples = int(duration_sec * SAMPLE_RATE)
        pcm = (np.zeros(n_samples, dtype=np.int16)).tobytes()
        tmp = f"{path}.{uuid.uuid4().hex}.tmp"
        with wave.open(tmp, "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(SAMPLE_RATE)
            wf.writeframes(pcm)
        os.replace(tmp, path)

    @classmethod
    def estimate(
        cls,
        page_count: int,
        sample_words: int,
        sample_chars: int,
        speed: float = 1.0,
        credential: LLMCredential | None = None,
    ) -> dict[str, Any]:
        word_count = sample_words * page_count
        audio_seconds = word_count / max(0.01, 2.75 * speed)
        tts_seconds = audio_seconds / 3.5
        clean_seconds = page_count * 1.2
        extract_seconds = page_count * 0.05
        processing_seconds = (
            extract_seconds + clean_seconds + tts_seconds + page_count * 0.02
        )
        cost_usd = LLMCleaner.estimate_cost_usd(sample_chars * page_count, credential)
        return {
            "pages": page_count,
            "words": word_count,
            "audio_seconds": audio_seconds,
            "processing_seconds": processing_seconds,
            "cost_usd": cost_usd,
        }


def _with_trailing_pause(samples: np.ndarray, seconds: float) -> np.ndarray:
    pause = int(max(0.0, seconds) * SAMPLE_RATE)
    if pause == 0:
        return samples
    return np.concatenate([samples, np.zeros(pause, dtype=samples.dtype)])


def _wav_header(pcm_data_size: int) -> bytes:
    """Build a complete 44-byte WAV header for the given PCM body size."""
    header = bytearray(44)
    riff_size = 36 + pcm_data_size
    struct.pack_into("<4sI4s", header, 0, b"RIFF", riff_size, b"WAVE")
    struct.pack_into(
        "<4sIHHIIHH",
        header,
        12,
        b"fmt ",
        16,
        1,
        1,
        SAMPLE_RATE,
        SAMPLE_RATE * 2,
        2,
        16,
    )
    struct.pack_into("<4sI", header, 36, b"data", pcm_data_size)
    return bytes(header)


_LINE_ENDERS = frozenset(".!?:;\"')]”’")
_SENTENCE_END = re.compile(r"[.!?][\"'”’)\]]*$")
_MIN_SENTENCE_WORDS = 3
_SILENT_PAGE_STATUSES = frozenset({"tts_failed", "duplicate"})
_MIN_PAUSE_SECONDS = 0.03
_ALIGN_SKIP_COST = 12.0
_ALIGN_PAUSE_WEIGHT = 60.0
_ALIGN_PAUSE_CHARS = 6


def _speech_units(text: str) -> list[tuple[int, str]]:
    units: list[tuple[int, str]] = []
    paragraph = -1
    for block in re.split(r"\n[ \t]*\n", text):
        lines = [line.strip() for line in block.split("\n") if line.strip()]
        if not lines:
            continue
        paragraph += 1
        joined: list[str] = []
        for line in lines:
            if joined and joined[-1][-1] not in _LINE_ENDERS:
                joined[-1] = f"{joined[-1]} {line}"
            else:
                joined.append(line)
        units.extend((paragraph, unit) for unit in joined)
    return units


def _sentence_lines(
    segments: list[tuple[int, str, int, int, bool]],
) -> list[dict[str, Any]]:
    lines: list[dict[str, Any]] = []
    pending: list[tuple[int, str, int, int, bool]] = []

    def flush() -> None:
        if not pending:
            return
        lines.append(
            {
                "paragraph": pending[0][0],
                "text": " ".join(part[1] for part in pending),
                "start": round(pending[0][2] / SAMPLE_RATE, 3),
                "end": round(pending[-1][3] / SAMPLE_RATE, 3),
            }
        )
        pending.clear()

    for index, segment in enumerate(segments):
        if pending and pending[0][0] != segment[0]:
            flush()
        pending.append(segment)
        next_segment = segments[index + 1] if index + 1 < len(segments) else None
        words = sum(len(part[1].split()) for part in pending)
        ends_sentence = bool(_SENTENCE_END.search(segment[1]))
        continues_paragraph = next_segment is not None and next_segment[0] == segment[0]
        if ends_sentence and (
            words >= _MIN_SENTENCE_WORDS or segment[4] or not continues_paragraph
        ):
            flush()
    flush()
    return lines


def _silence_runs(samples: np.ndarray) -> list[tuple[float, float]]:
    silent = np.concatenate(([0], (samples == 0).astype(np.int8), [0]))
    edges = np.diff(silent)
    starts = np.flatnonzero(edges == 1)
    ends = np.flatnonzero(edges == -1)
    keep = (ends - starts >= _MIN_PAUSE_SECONDS * SAMPLE_RATE) & (ends < len(samples))
    return [
        (int(end) / SAMPLE_RATE, int(end - start) / SAMPLE_RATE)
        for start, end in zip(starts[keep], ends[keep], strict=True)
    ]


def _match_pauses(
    estimates: list[float],
    expected: list[float],
    runs: list[tuple[float, float]],
) -> list[int | None]:
    n, m = len(estimates), len(runs)
    cost = [[0.0] * (m + 1) for _ in range(n + 1)]
    step = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(1, n + 1):
        cost[i][0] = i * _ALIGN_SKIP_COST
        step[i][0] = 1
        for j in range(1, m + 1):
            end, length = runs[j - 1]
            options = (
                cost[i][j - 1],
                cost[i - 1][j] + _ALIGN_SKIP_COST,
                cost[i - 1][j - 1]
                + abs(estimates[i - 1] - end)
                + _ALIGN_PAUSE_WEIGHT * abs(length - expected[i - 1]),
            )
            step[i][j] = min(range(3), key=options.__getitem__)
            cost[i][j] = options[step[i][j]]
    matches: list[int | None] = [None] * n
    i, j = n, m
    while i > 0:
        if j > 0 and step[i][j] == 0:
            j -= 1
        elif j == 0 or step[i][j] == 1:
            i -= 1
        else:
            matches[i - 1] = j - 1
            i -= 1
            j -= 1
    return matches


def _book_pause_scale(meta: dict[str, Any]) -> float:
    try:
        scale = float(meta.get("pause_scale") or 1.0)
    except (TypeError, ValueError):
        return 1.0
    if not math.isfinite(scale):
        return 1.0
    return min(MAX_PAUSE_SCALE, max(MIN_PAUSE_SCALE, scale))


def _aligned_page_lines(
    text: str, samples: np.ndarray, speed: float, pause_scale: float = 1.0
) -> list[dict[str, Any]]:
    lines = _sentence_lines(
        [
            (paragraph, segment, 0, 0, index == len(segments) - 1)
            for paragraph, unit in _speech_units(text)
            for segments in [EngineManager.split_segments(unit)]
            for index, segment in enumerate(segments)
        ]
    )
    if not lines:
        return []
    duration = len(samples) / SAMPLE_RATE
    weights = [len(line["text"]) + _ALIGN_PAUSE_CHARS for line in lines]
    total = sum(weights)
    cumulative = np.cumsum(weights)
    estimates = [duration * float(c) / total for c in cumulative[:-1]]
    expected = [
        segment_pause_seconds(line["text"]) * pause_scale / max(0.1, speed)
        for line in lines[:-1]
    ]
    runs = _silence_runs(samples)
    anchors: dict[int, float] = {0: 0.0, len(lines): duration}
    for boundary, run in enumerate(_match_pauses(estimates, expected, runs), start=1):
        if run is not None:
            anchors[boundary] = runs[run][0]
    starts = [0.0] * (len(lines) + 1)
    known = sorted(anchors)
    for left, right in zip(known, known[1:], strict=False):
        span = float(sum(weights[left:right])) or 1.0
        for index in range(left, right + 1):
            share = float(sum(weights[left:index])) / span
            starts[index] = anchors[left] + (anchors[right] - anchors[left]) * share
    return [
        {
            "paragraph": line["paragraph"],
            "text": line["text"],
            "start": round(starts[index], 3),
            "end": round(starts[index + 1], 3),
        }
        for index, line in enumerate(lines)
    ]
