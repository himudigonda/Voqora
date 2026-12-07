"""A damaged library database must never make the user's books unreachable.

A hard reboot or power loss can leave audiobooks.db unreadable. The store
must keep working, keep the damaged files for manual recovery, and salvage
every readable book.
"""

from __future__ import annotations

import os
import shutil
import sqlite3
import tempfile

import pytest

from app.services.audiobook_store import AudiobookStore


@pytest.fixture
def library(monkeypatch):
    tmp = tempfile.mkdtemp(prefix="voqora_db_recovery_")

    class _PatchedSettings:
        @property
        def AUDIOBOOKS_DIR(self) -> str:
            return tmp

    monkeypatch.setattr("app.services.audiobook_store.settings", _PatchedSettings())
    AudiobookStore._reset_for_tests()
    yield tmp
    AudiobookStore._reset_for_tests()
    shutil.rmtree(tmp, ignore_errors=True)


def _new_book(title: str) -> str:
    book_id = AudiobookStore.create_book(title)
    AudiobookStore.write_meta(
        book_id,
        {"book_id": book_id, "title": title, "created_at": "2026-11-22T10:00:00Z"},
    )
    return book_id


def _quarantined(root: str) -> list[str]:
    return sorted(name for name in os.listdir(root) if ".corrupt-" in name)


def test_garbage_database_is_set_aside_and_the_library_keeps_working(library):
    db_path = os.path.join(library, "audiobooks.db")
    with open(db_path, "wb") as handle:
        handle.write(b"SQLite format 3\x00" + b"power-loss-garbage" * 400)

    assert AudiobookStore.list_books() == []
    book_id = _new_book("After the crash")
    assert [book["book_id"] for book in AudiobookStore.list_books()] == [book_id]

    preserved = _quarantined(library)
    assert preserved, "the damaged database must be kept, never deleted"
    with open(os.path.join(library, preserved[0]), "rb") as handle:
        assert b"power-loss-garbage" in handle.read()


def test_readable_rows_are_salvaged_when_the_database_will_not_open(
    library, monkeypatch
):
    kept = [_new_book(f"Book {index}") for index in range(3)]
    AudiobookStore._reset_for_tests()

    real_open = AudiobookStore._open.__func__
    attempts = {"count": 0}

    def flaky_open(cls, db_path):
        attempts["count"] += 1
        if attempts["count"] == 1:
            raise sqlite3.DatabaseError("database disk image is malformed")
        return real_open(cls, db_path)

    monkeypatch.setattr(AudiobookStore, "_open", classmethod(flaky_open))

    recovered = {book["book_id"] for book in AudiobookStore.list_books()}
    assert recovered == set(kept)
    assert _quarantined(library)


def test_locked_database_is_surfaced_and_never_quarantined(library, monkeypatch):
    kept = _new_book("Still here")
    AudiobookStore._reset_for_tests()

    real_open = AudiobookStore._open.__func__
    locked = {"on": True}

    def open_while_locked(cls, db_path):
        if locked["on"]:
            raise sqlite3.OperationalError("database is locked")
        return real_open(cls, db_path)

    monkeypatch.setattr(AudiobookStore, "_open", classmethod(open_while_locked))

    with pytest.raises(sqlite3.OperationalError):
        AudiobookStore.list_books()
    assert _quarantined(library) == []
    assert os.path.exists(os.path.join(library, "audiobooks.db"))

    locked["on"] = False
    assert [book["book_id"] for book in AudiobookStore.list_books()] == [kept]
    assert _quarantined(library) == []
