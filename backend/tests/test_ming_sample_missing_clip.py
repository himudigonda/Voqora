from __future__ import annotations

from fastapi.testclient import TestClient
from ming_fakes import mark_installed, tone_samples

from app.main import app
from app.services.ming_voices import ming_voices


def test_custom_voice_whose_clip_was_deleted_is_a_404() -> None:
    mark_installed()
    voice = ming_voices.create(
        name="Vanished",
        language="en",
        kind="cloned",
        description="",
        transcript="Hi.",
        samples=tone_samples(4),
    )
    ming_voices.wav_path(voice.id).unlink()
    response = TestClient(app).get(f"/engine/ming/voices/{voice.id}/sample")
    assert response.status_code == 404
    assert response.json() == {"detail": "Voice sample not found.", "code": "not_found"}
