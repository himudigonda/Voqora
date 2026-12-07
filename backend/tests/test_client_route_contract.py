from __future__ import annotations

import pytest

from app.main import app

SWIFT_CALLS: list[tuple[str, str]] = [
    ("GET", "/health"),
    ("POST", "/prewarm"),
    ("POST", "/speak"),
    ("GET", "/engine"),
    ("POST", "/engine/{engine_id}/install"),
    ("POST", "/engine/{engine_id}/warm"),
    ("DELETE", "/engine/{engine_id}"),
    ("POST", "/ai/summarize"),
    ("POST", "/ai/translate"),
    ("POST", "/ai/tidy"),
    ("POST", "/ai/ask"),
    ("POST", "/ai/quiz"),
    ("POST", "/ai/flashcards"),
    ("GET", "/audiobook"),
    ("POST", "/audiobook"),
    ("DELETE", "/audiobook"),
    ("POST", "/audiobook/url"),
    ("GET", "/audiobook/{book_id}"),
    ("DELETE", "/audiobook/{book_id}"),
    ("POST", "/audiobook/{book_id}/start"),
    ("POST", "/audiobook/{book_id}/cancel"),
    ("POST", "/audiobook/{book_id}/retry"),
    ("POST", "/audiobook/{book_id}/cost-approval"),
    ("GET", "/audiobook/{book_id}/events"),
    ("GET", "/audiobook/{book_id}/audio"),
    ("GET", "/audiobook/{book_id}/cover"),
    ("GET", "/audiobook/{book_id}/transcript"),
    ("GET", "/audiobook/{book_id}/chapters"),
    ("GET", "/audiobook/{book_id}/export/srt"),
    ("GET", "/audiobook/{book_id}/export/vtt"),
    ("GET", "/audiobook/{book_id}/export/mp3"),
    ("POST", "/llm/verify"),
    ("GET", "/pronunciations"),
    ("POST", "/pronunciations"),
    ("PUT", "/pronunciations/{entry_id}"),
    ("DELETE", "/pronunciations/{entry_id}"),
    ("POST", "/pronunciations/test"),
    ("GET", "/voices/blends"),
    ("POST", "/voices/blends"),
    ("POST", "/voices/blends/preview"),
    ("PUT", "/voices/blends/{blend_id}"),
    ("DELETE", "/voices/blends/{blend_id}"),
    ("POST", "/engine/ming/voices/design"),
    ("POST", "/engine/ming/voices/clone"),
    ("DELETE", "/engine/ming/voices/{voice_id}"),
    ("GET", "/engine/ming/voices/{voice_id}/sample"),
    ("GET", "/integrations/local-api"),
    ("POST", "/integrations/local-api"),
    ("GET", "/integrations/events"),
    ("POST", "/article/extract"),
    ("POST", "/podcast/script"),
    ("POST", "/podcast/render"),
    ("GET", "/podcast/{book_id}/script"),
]


_HTTP_METHODS = {"get", "post", "put", "patch", "delete"}


def _served_routes() -> set[tuple[str, str]]:
    return {
        (method.upper(), path)
        for path, operations in app.openapi()["paths"].items()
        for method in operations
        if method in _HTTP_METHODS
    }


@pytest.mark.parametrize(("method", "path"), SWIFT_CALLS)
def test_swift_client_call_has_a_backend_route(method: str, path: str) -> None:
    assert (method, path) in _served_routes()
