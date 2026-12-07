import json

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def _post_raw(path: str, body: str):
    return client.post(
        path, content=body.encode("utf-8"), headers={"content-type": "application/json"}
    )


def test_non_finite_number_in_body_is_a_validation_error():
    response = _post_raw("/engine", '{"engine": NaN}')

    assert response.status_code == 422
    assert response.json()["detail"][0]["loc"] == ["body", "engine"]


def test_lone_surrogate_in_body_is_a_validation_error():
    response = _post_raw("/speak", json.dumps({"text": "\ud800" * 1, "voice": "nope"}))

    assert response.status_code == 422


def test_lone_surrogate_in_speak_text_is_rejected_not_500():
    response = _post_raw(
        "/speak", json.dumps({"text": "ok \ud800 text", "voice": "af_bella"})
    )

    assert response.status_code in (200, 422)
    assert response.status_code != 500


def test_lone_surrogate_engine_name_is_a_client_error():
    response = _post_raw("/engine", json.dumps({"engine": "\ud800x"}))

    assert response.status_code == 400


def test_lone_surrogate_language_is_a_validation_error():
    response = _post_raw(
        "/ai/translate", json.dumps({"text": "Hi", "target_language": "\ud800x"})
    )

    assert response.status_code == 422


def test_pronunciation_test_rejects_blank_text():
    response = client.post("/pronunciations/test", json={"text": "   "})

    assert response.status_code == 422


def test_pronunciation_test_accepts_real_text():
    response = client.post("/pronunciations/test", json={"text": "Hello there."})

    assert response.status_code == 200
    assert response.json()["spoken"]


def test_lone_surrogate_blend_voice_is_a_validation_error():
    response = _post_raw(
        "/voices/blends/preview",
        json.dumps({"components": ["af_bella", "\ud800"], "weights": [1, 1]}),
    )

    assert response.status_code == 422
