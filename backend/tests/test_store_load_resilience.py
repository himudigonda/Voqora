from __future__ import annotations

import json
import threading
import uuid

import pytest

from app.services.pronunciation import PronunciationStore
from app.services.voice_blends import VoiceBlendStore

PAIR = [("af_bella", 0.5), ("am_adam", 0.5)]


def _blend_record(version) -> dict:
    return {
        "id": f"blend:{uuid.uuid4()}",
        "name": "Narrator",
        "components": [
            {"voice": "af_bella", "weight": 0.5},
            {"voice": "am_adam", "weight": 0.5},
        ],
        "version": version,
    }


@pytest.mark.parametrize("blends", [5, True, "abc", {"x": 1}, None])
def test_voice_blends_non_list_payload_loads_empty(tmp_path, blends):
    path = tmp_path / "blends.json"
    path.write_text(json.dumps({"schema": 1, "blends": blends}))
    store = VoiceBlendStore(lambda: str(path))

    assert store.list() == []
    assert store.create("Fresh", PAIR).name == "Fresh"


def test_voice_blends_infinite_version_record_is_skipped_not_fatal(tmp_path):
    path = tmp_path / "blends.json"
    good = _blend_record(1)
    bad_id = f"blend:{uuid.uuid4()}"
    bad = (
        f'{{"id": "{bad_id}", "name": "Narrator", "version": 1e400, '
        '"components": [{"voice": "af_bella", "weight": 0.5}, '
        '{"voice": "am_adam", "weight": 0.5}]}'
    )
    path.write_text('{"schema":1,"blends":[' + bad + "," + json.dumps(good) + "]}")
    store = VoiceBlendStore(lambda: str(path))

    assert [b.id for b in store.list()] == [good["id"]]


@pytest.mark.parametrize("entries", [7, False, "abc", {"a": 1}, None])
def test_pronunciation_non_list_entries_loads_empty(tmp_path, entries):
    path = tmp_path / "pronunciations.json"
    path.write_text(json.dumps({"version": 1, "entries": entries}))
    store = PronunciationStore(lambda: str(path))

    assert store.list() == []
    assert store.version == 1
    store.create(
        match="Voqora",
        replacement="vo kora",
        case_sensitive=False,
        whole_word=True,
        scope="global",
    )
    assert len(store.list()) == 1


def test_voice_blends_concurrent_creates_all_persist(tmp_path):
    path = tmp_path / "blends.json"
    store = VoiceBlendStore(lambda: str(path))
    errors: list[BaseException] = []

    def create(index: int) -> None:
        try:
            store.create(f"Blend {index}", PAIR)
        except BaseException as exc:
            errors.append(exc)

    threads = [threading.Thread(target=create, args=(i,)) for i in range(50)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()

    assert errors == []
    assert len(VoiceBlendStore(lambda: str(path)).list()) == 50


@pytest.fixture
def isolated_audiobook_store(tmp_path, monkeypatch):
    from app.services import audiobook_store as store_module
    from app.services.audiobook_store import AudiobookStore

    root = tmp_path / "audiobooks"
    root.mkdir()

    class _PatchedSettings:
        @property
        def AUDIOBOOKS_DIR(self) -> str:
            return str(root)

    monkeypatch.setattr(store_module, "settings", _PatchedSettings())
    AudiobookStore._reset_for_tests()
    yield root
    AudiobookStore._reset_for_tests()


@pytest.mark.parametrize(
    "payload",
    [
        b'{"book_id": "bk"}\xff\xfe',
        b"[1, 2]",
        b"5",
        b'{"title": "no id"}',
        b'{"book_id": "bk", "page_count": "abc"}',
        b'{"book_id": "bk", "speed": "fast"}',
        b'{"book_id": "bk", "page_count": [1]}',
    ],
)
def test_unreadable_legacy_meta_is_kept_and_library_still_loads(
    isolated_audiobook_store, payload
):
    from app.services.audiobook_store import AudiobookStore

    book_dir = isolated_audiobook_store / "legacy"
    book_dir.mkdir()
    legacy = book_dir / "meta.json"
    legacy.write_bytes(payload)

    assert AudiobookStore.list_books() == []
    assert legacy.exists()
