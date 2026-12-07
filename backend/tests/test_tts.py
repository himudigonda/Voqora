from unittest.mock import MagicMock, patch

import numpy as np
import pytest

from app.services.audio import AudioService
from app.services.tts import TTSEngine
from app.services.voices import builtin_spec


class MockKokoro:
    def create(self, text, voice, speed, lang):
        # Return dummy audio (1 second of ones)
        return np.ones(24000, dtype=np.float32), None


@pytest.fixture(autouse=True)
def setup_tts_engine():
    # Only initialize the executor for tests, don't load the real model
    import concurrent.futures

    if TTSEngine._executor is None:
        TTSEngine._executor = concurrent.futures.ThreadPoolExecutor(max_workers=1)

    # Reset state including lookahead cache
    TTSEngine._model = None
    TTSEngine._lookahead_cache.clear()
    yield
    TTSEngine._lookahead_cache.clear()


@pytest.mark.asyncio
async def test_tts_engine_sentence_splitting():
    # We want to test that the sentence splitting logic works
    with patch.object(TTSEngine, "_model", MockKokoro()):
        text = "Hello world. This is a test! Does it work?"

        mock_model = MagicMock()
        mock_model.create.return_value = (np.ones(100), None)
        TTSEngine._model = mock_model

        gen = TTSEngine.generate(text, "af_bella", 1.0)
        chunks = []
        async for chunk in gen:
            chunks.append(chunk)

        # "Hello world." "This is a test!" "Does it work?"
        # Each yields ONE atomic chunk (audio + trailing silence)
        # Total chunks = 3
        assert len(chunks) == 3
        assert mock_model.create.call_count == 3


@pytest.mark.asyncio
async def test_tts_engine_empty_text():
    with patch.object(TTSEngine, "_model", MockKokoro()):
        gen = TTSEngine.generate("", "af_bella", 1.0)
        chunks = []
        async for chunk in gen:
            chunks.append(chunk)
        # Yields 0 chunks for empty text
        assert len(chunks) == 0


@pytest.mark.asyncio
async def test_tts_engine_newlines():
    with patch.object(TTSEngine, "_model", MockKokoro()):
        text = "Hi there"
        mock_model = MagicMock()
        mock_model.create.return_value = (np.ones(100), None)
        TTSEngine._model = mock_model

        gen = TTSEngine.generate(text, "af_bella", 1.0)
        async for _ in gen:
            pass

        # "Hi there" is 2 words (< _NORMAL_SEG_WORDS, no punctuation) → one segment
        assert mock_model.create.call_count == 1
        call_args = mock_model.create.call_args[0]
        assert "Hi there" in call_args[0]


@pytest.mark.asyncio
async def test_tts_engine_no_inter_segment_fades():
    # Verify that inter-segment fades are NOT applied (removed to prevent volume dips)
    with patch.object(TTSEngine, "_model", MockKokoro()):
        # "Good morning. How are you today?" → 2 segments:
        # "Good morning." (ends with '.') and "How are you today?" (ends with '?')
        text = "Good morning. How are you today?"

        mock_model = MagicMock()
        mock_model.create.return_value = (np.ones(100), None)
        TTSEngine._model = mock_model

        with patch(
            "app.services.tts.AudioService.apply_fade", wraps=AudioService.apply_fade
        ) as mock_fade:
            gen = TTSEngine.generate(text, "af_bella", 1.0)
            async for _ in gen:
                pass

            # apply_fade should NOT be called from generate() anymore
            assert mock_fade.call_count == 0


@pytest.mark.asyncio
async def test_generate_passes_lang_through_to_model_create():
    """Regression: SpeakRequest.lang was accepted by the API but silently
    dropped everywhere downstream — every call to _model.create hardcoded
    "en-us" regardless of what was actually requested, so non-English text
    was always phonemized with English rules. lang must now actually reach
    the model."""
    mock_model = MagicMock()
    mock_model.voices = {"af_bella": object()}
    mock_model.create.return_value = (np.ones(100), None)
    TTSEngine._model = mock_model

    gen = TTSEngine.generate("Bonjour le monde", "af_bella", 1.0, "fr-fr")
    async for _ in gen:
        pass

    calls = mock_model.create.call_args_list
    assert calls, "model.create was never called"
    for call in calls:
        assert call[0][3] == "fr-fr", f"expected lang='fr-fr', got {call[0][3]!r}"


@pytest.mark.asyncio
async def test_generate_defaults_lang_to_en_us_when_unspecified():
    """Default must stay en-us so every existing caller's behavior is
    unchanged unless it explicitly passes a different lang."""
    mock_model = MagicMock()
    mock_model.create.return_value = (np.ones(100), None)
    TTSEngine._model = mock_model

    gen = TTSEngine.generate("Hello world", "af_bella", 1.0)
    async for _ in gen:
        pass

    calls = mock_model.create.call_args_list
    assert calls, "model.create was never called"
    assert calls[0][0][3] == "en-us"


@pytest.mark.asyncio
async def test_tts_engine_not_initialized():
    TTSEngine._model = None
    with pytest.raises(RuntimeError, match="Model not initialized"):
        gen = TTSEngine.generate("test", "af_bella", 1.0)
        async for _ in gen:
            pass


@pytest.mark.asyncio
async def test_lookahead_cache_hit_skips_inference():
    """Cache hit: first segment is served from cache without calling model.create."""
    mock_model = MagicMock()
    mock_model.create.return_value = (np.ones(100), None)
    TTSEngine._model = mock_model

    test_text = "Hello world. Great to meet you all."
    # Derive the exact first segment the way generate() does
    first_seg = TTSEngine._split_segments(test_text)[0]  # "Hello world." with period
    key = TTSEngine._lookahead_key(first_seg, builtin_spec("af_bella"), 1.0, "en-us")
    cached_audio = np.ones(50, dtype=np.float32) * 0.5
    TTSEngine._lookahead_cache[key] = cached_audio

    gen = TTSEngine.generate(test_text, "af_bella", 1.0)
    chunks = []
    async for chunk in gen:
        chunks.append(chunk)

    # model.create must NOT have been called for the first segment (cache hit)
    calls = mock_model.create.call_args_list
    called_texts = [c[0][0] for c in calls]
    assert first_seg not in called_texts, "model.create was called for cached segment"
    # Cache entry must be consumed (popped)
    assert key not in TTSEngine._lookahead_cache


@pytest.mark.asyncio
async def test_prewarm_with_lookahead_populates_cache():
    """prewarm_with_lookahead() stores inference result in _lookahead_cache."""
    mock_model = MagicMock()
    cached_audio = np.ones(200, dtype=np.float32)
    mock_model.create.return_value = (cached_audio, None)
    TTSEngine._model = mock_model

    await TTSEngine.prewarm_with_lookahead("Hello world test phrase", "af_bella", 1.0)

    # "Hello world test phrase" has no punctuation and 4 words < _NORMAL_SEG_WORDS,
    # so it stays as a single segment (no force-split at 2 words anymore).
    expected_seg = "Hello world test phrase"
    key = TTSEngine._lookahead_key(expected_seg, builtin_spec("af_bella"), 1.0, "en-us")
    assert key in TTSEngine._lookahead_cache
    assert TTSEngine._lookahead_cache[key] is cached_audio
    mock_model.create.assert_called_once_with(expected_seg, "af_bella", 1.0, "en-us")


@pytest.mark.asyncio
async def test_prewarm_with_lookahead_no_op_when_cached():
    """prewarm_with_lookahead() skips inference when key is already cached."""
    mock_model = MagicMock()
    TTSEngine._model = mock_model

    prewarm_text = "Hello world. Extra text."
    # Derive exact first segment to match the cache key generation in prewarm_with_lookahead
    first_seg = TTSEngine._split_segments(prewarm_text)[0]  # "Hello world." with period
    key = TTSEngine._lookahead_key(first_seg, builtin_spec("af_bella"), 1.0, "en-us")
    TTSEngine._lookahead_cache[key] = np.ones(50, dtype=np.float32)

    await TTSEngine.prewarm_with_lookahead(prewarm_text, "af_bella", 1.0)

    mock_model.create.assert_not_called()


@pytest.mark.asyncio
async def test_lookahead_cache_evicts_oldest_when_full():
    """When cache is full, the oldest entry is evicted before adding a new one."""
    mock_model = MagicMock()
    mock_model.create.return_value = (np.ones(50, dtype=np.float32), None)
    TTSEngine._model = mock_model

    # Fill cache to capacity
    for i in range(TTSEngine._MAX_CACHE_ENTRIES):
        TTSEngine._lookahead_cache[(f"seg{i}", "af_bella", 1.0, "en-us")] = np.zeros(10)

    oldest_key = ("seg0", "af_bella", 1.0, "en-us")
    assert oldest_key in TTSEngine._lookahead_cache

    await TTSEngine.prewarm_with_lookahead("New entry here today", "af_bella", 1.0)

    # Oldest must be gone; total entries stay at MAX_CACHE_ENTRIES
    assert oldest_key not in TTSEngine._lookahead_cache
    assert len(TTSEngine._lookahead_cache) == TTSEngine._MAX_CACHE_ENTRIES


@pytest.mark.asyncio
async def test_speed_scaled_pauses():
    """Verify that pause durations scale inversely with speed (faster = shorter pauses)."""
    mock_model = MagicMock()
    # Return dummy audio: 1 second of samples at 24kHz
    mock_model.create.return_value = (np.ones(24000, dtype=np.float32), None)
    TTSEngine._model = mock_model

    # Test text with punctuation to trigger pauses
    text = "Hello world. This is great!"

    # Generate at 1.0x speed
    gen_1x = TTSEngine.generate(text, "af_bella", 1.0)
    chunks_1x = []
    async for chunk in gen_1x:
        chunks_1x.append(chunk)
    total_samples_1x = sum(len(chunk) for chunk in chunks_1x)

    # Generate at 2.0x speed (should have shorter pauses)
    mock_model.reset_mock()
    gen_2x = TTSEngine.generate(text, "af_bella", 2.0)
    chunks_2x = []
    async for chunk in gen_2x:
        chunks_2x.append(chunk)
    total_samples_2x = sum(len(chunk) for chunk in chunks_2x)

    # At 2.0x speed with speed-scaled pauses, total duration should be shorter
    # (speech is same length since speed only affects pause duration, not phoneme timing)
    # Actually, speed parameter affects the model.create output, so audio length differs.
    # The key validation: silence between "Hello world." and "This is great!" should be
    # half as long at 2.0x speed as at 1.0x speed.

    # Base pause for "." is 0.35s. At 24kHz:
    # 1.0x: 0.35 / 1.0 = 0.35s = 8400 samples
    # 2.0x: 0.35 / 2.0 = 0.175s = 4200 samples
    # Difference should be ~4200 samples (one pause worth)

    # We expect fewer samples at 2.0x due to faster playback + shorter pauses
    assert total_samples_2x < total_samples_1x


def test_initialize_disables_onnx_spinning():
    """ORT's allow_spinning defaults to enabled, which busy-waits between
    inferences (see jira-cpu-ram-optimization.md). initialize() must
    explicitly disable it rather than relying on the default."""
    TTSEngine._model = None
    mock_session_options = MagicMock()

    with (
        patch("app.services.tts.ort.SessionOptions", return_value=mock_session_options),
        patch("app.services.tts.ort.InferenceSession", return_value=MagicMock()),
        patch("app.services.tts.Kokoro.from_session", return_value=MockKokoro()),
    ):
        TTSEngine.initialize()

    mock_session_options.add_session_config_entry.assert_called_once_with(
        "session.intra_op.allow_spinning", "0"
    )


# ---------- /speak normalizes at the API boundary ----------


def test_speak_request_strips_markdown_at_the_boundary():
    """The backend must not trust a client to have stripped Markdown.

    /speak is the one endpoint that takes arbitrary user text -- a clipboard
    selection, often lifted straight out of a README -- and hands it to the
    phonemizer. It previously applied only .strip(), so anything the Swift
    client's own (weaker) stripper missed was vocalized as "hash",
    "asterisk", "pipe".
    """
    from app.api.tts import SpeakRequest
    from app.services.text_normalizer import has_residual_markup

    req = SpeakRequest(
        text="## Section name\n\n**Bold** and `code`.\n\n> A quote.\n\n| a | b |"
    )
    assert has_residual_markup(req.text) == [], req.text
    assert "Section name" in req.text
    assert "Bold" in req.text


def test_prewarm_normalization_matches_speak():
    """Otherwise the lookahead cache silently never hits.

    The cache is keyed on the first *segment* of the text. If /prewarm cached
    a segment built from un-stripped text while /speak strips, the two compute
    different keys and the warm-up this endpoint exists to provide is wasted.
    """
    from app.api.tts import PrewarmRequest, SpeakRequest

    md = "# Title\n\nSome **bold** text to narrate."
    assert PrewarmRequest(text=md).text == SpeakRequest(text=md).text
    for text in ("    print('hello')\n    return 1", "\tTabbed line here."):
        assert PrewarmRequest(text=text).text == SpeakRequest(text=text).text


def test_speak_rejects_text_that_is_entirely_markup():
    """Stripping can empty the input; that must 422, not synthesize silence."""
    import pytest
    from pydantic import ValidationError

    from app.api.tts import SpeakRequest

    with pytest.raises(ValidationError):
        SpeakRequest(text="---\n\n```\n```")


def test_espeak_data_path_stays_within_espeak_path_home_buffer(tmp_path, monkeypatch):
    """A long bundle path must not be handed to espeak-ng verbatim.

    espeak-ng keeps the data directory in a fixed 160-byte global. Anything
    longer is discarded *silently* in favour of the PATH_ESPEAK_DATA compiled
    into the wheel (a GitHub Actions runner path), after which the deprecated
    `espeak_Initialize()` entry point calls exit(1) — the whole backend dies
    below Python with nothing for `_load_engine_background` to catch. Voqora's
    own runtime lives under the user's home directory, so the length is not
    under our control.
    """
    import os
    import pathlib

    from app.services import tts

    long_data = tmp_path / ("d" * 200) / "espeak-ng-data"
    long_data.mkdir(parents=True)
    (long_data / "phontab").write_bytes(b"phontab")
    (long_data / "lang").mkdir()
    (long_data / "lang" / "gmw").write_bytes(b"gmw")
    assert len(os.fsencode(os.path.realpath(long_data))) > tts._ESPEAK_PATH_HOME_LIMIT

    monkeypatch.setattr(tts, "_espeak_short_data_path", None)
    monkeypatch.setattr(tts.espeakng_loader, "get_data_path", lambda: str(long_data))

    resolved = tts._resolve_espeak_data_path()

    # phonemizer calls Path.resolve() before handing the directory to
    # espeak-ng, so a symlink back to the long path would not have helped —
    # what must be short is the *resolved* path.
    assert len(os.fsencode(os.path.realpath(resolved))) <= tts._ESPEAK_PATH_HOME_LIMIT
    assert not os.path.islink(resolved)
    # Still the same data, nested files included.
    assert (pathlib.Path(resolved) / "phontab").read_bytes() == b"phontab"
    assert (pathlib.Path(resolved) / "lang" / "gmw").read_bytes() == b"gmw"


def test_espeak_data_path_is_passed_through_unchanged_when_short(monkeypatch):
    """The common case must not gain a symlink indirection it does not need."""
    from app.services import tts

    monkeypatch.setattr(tts, "_espeak_short_data_path", None)
    monkeypatch.setattr(
        tts.espeakng_loader, "get_data_path", lambda: "/opt/espeak-ng-data"
    )

    assert tts._resolve_espeak_data_path() == "/opt/espeak-ng-data"


def test_speak_request_accepts_every_catalog_voice_and_rejects_unknown():
    import pytest
    from pydantic import ValidationError

    from app.api.tts import PrewarmRequest, SpeakRequest
    from app.services.languages import VOICE_IDS

    for voice in VOICE_IDS:
        assert SpeakRequest(text="Hola", voice=voice).voice == voice
        assert PrewarmRequest(text="Hola", voice=voice).voice == voice
    with pytest.raises(ValidationError):
        SpeakRequest(text="Hello", voice="jf_alpha")
    with pytest.raises(ValidationError):
        PrewarmRequest(text="Hello", voice="nope")


def test_speak_request_rejects_unsupported_language():
    import pytest
    from pydantic import ValidationError

    from app.api.tts import SpeakRequest

    assert SpeakRequest(text="Hola", voice="ef_dora").lang is None
    assert SpeakRequest(text="Hola", lang="es").lang == "es"
    with pytest.raises(ValidationError):
        SpeakRequest(text="Hello", lang="xx")


def test_split_segments_breaks_on_cjk_and_devanagari_sentence_marks():
    zh = TTSEngine._split_segments("你好。今天天气很好！我们去公园吧？")
    assert zh == ["你好。", "今天天气很好！", "我们去公园吧？"]
    hi = TTSEngine._split_segments("नमस्ते। आप कैसे हैं।")
    assert hi == ["नमस्ते।", "आप कैसे हैं।"]


@pytest.mark.asyncio
async def test_generate_falls_back_to_default_voice_when_voice_unknown(caplog):
    from app.services.languages import DEFAULT_VOICE, espeak_lang_for_voice

    mock_model = MagicMock()
    mock_model.voices = {DEFAULT_VOICE: object()}
    mock_model.create.return_value = (np.ones(100), None)
    TTSEngine._model = mock_model

    with caplog.at_level("WARNING"):
        chunks = [
            c
            async for c in TTSEngine.generate("Hello world.", "hf_gone", 1.0, lang="hi")
        ]

    assert chunks
    assert mock_model.create.call_args[0][1] == DEFAULT_VOICE
    assert mock_model.create.call_args[0][3] == espeak_lang_for_voice(DEFAULT_VOICE)
    assert any(r.getMessage() == "tts.unknown_voice_fallback" for r in caplog.records)


@pytest.mark.asyncio
async def test_generate_keeps_known_voice():
    mock_model = MagicMock()
    mock_model.voices = {"ff_siwis": object()}
    mock_model.create.return_value = (np.ones(100), None)
    TTSEngine._model = mock_model

    async for _ in TTSEngine.generate("Bonjour.", "ff_siwis", 1.0):
        pass

    assert mock_model.create.call_args[0][1] == "ff_siwis"


@pytest.mark.asyncio
async def test_generate_reports_failed_segments_to_opt_in_caller():
    mock_model = MagicMock()
    mock_model.create.side_effect = [
        (np.ones(100), None),
        RuntimeError("boom"),
        (np.ones(100), None),
    ]
    TTSEngine._model = mock_model
    failed: list[str] = []

    chunks = [
        c
        async for c in TTSEngine.generate(
            "First one. Second one. Third one.",
            "af_bella",
            1.0,
            failed_segments=failed,
        )
    ]

    assert len(chunks) == 2
    assert failed == ["Second one."]


@pytest.mark.asyncio
async def test_generate_without_failed_segments_still_skips_failures_silently():
    mock_model = MagicMock()
    mock_model.create.side_effect = [
        (np.ones(100), None),
        RuntimeError("boom"),
        (np.ones(100), None),
    ]
    TTSEngine._model = mock_model

    chunks = [
        c
        async for c in TTSEngine.generate(
            "First one. Second one. Third one.", "af_bella", 1.0
        )
    ]

    assert len(chunks) == 2


_LONG_PROSE = (
    "In the morning, the sun rose slowly over the quiet hills, and the farmers, "
    "who had been awake since dawn, began their daily work in the fields. "
    "It was a good day. Nobody expected the storm that arrived later that "
    "afternoon, bringing wind and rain and a great deal of trouble for everyone "
    "in the valley, especially those who had not yet brought in the harvest "
    "from the lower fields near the river."
)


def test_segments_are_whole_sentences_not_five_word_chunks():
    segs = TTSEngine._split_segments(_LONG_PROSE, ramp=False)
    assert segs[0].startswith("In the morning, the sun rose")
    assert segs[0].endswith("in the fields.")
    assert segs[1] == "It was a good day."
    assert all(len(s.split()) <= TTSEngine._MAX_SEG_WORDS for s in segs)
    assert " ".join(segs).split() == _LONG_PROSE.split()


def test_long_live_request_ramps_first_segments_for_fast_start():
    segs = TTSEngine._split_segments(_LONG_PROSE)
    assert len(segs[0].split()) < len(segs[1].split()) <= 16
    assert " ".join(segs).split() == _LONG_PROSE.split()


def test_short_request_is_not_ramped():
    text = "The quick brown fox jumps over the lazy dog today, and then it naps."
    assert TTSEngine._split_segments(text) == [text]


def test_segmentation_is_stable_on_its_own_output():
    """The audiobook pipeline feeds each segment back through generate()."""
    for seg in TTSEngine._split_segments(_LONG_PROSE, ramp=False):
        assert TTSEngine._split_segments(seg) == [seg]


# --- Long unpunctuated runs must never overflow Kokoro's 510-phoneme window ---

_TOC = "\n".join(f"Chapter {i} The Beginning of Something New" for i in range(1, 12))
_RUN_ON = " ".join(["the quick brown fox jumps over the lazy dog"] * 12)


@pytest.mark.parametrize("text", [_RUN_ON, _TOC])
def test_unpunctuated_runs_are_split_within_segment_limits(text):
    segments = TTSEngine._split_segments(text, ramp=False)
    assert len(segments) > 1
    assert all(len(s.split()) <= TTSEngine._MAX_SEG_WORDS for s in segments)
    assert " ".join(segments).split() == text.split(), "no word may be lost"


def test_split_is_stable_on_its_own_output():
    for segment in TTSEngine._split_segments(_RUN_ON, ramp=False):
        assert TTSEngine._split_segments(segment, ramp=False) == [segment]


def test_split_chunks_are_balanced():
    sizes = [len(s.split()) for s in TTSEngine._split_segments(_RUN_ON, ramp=False)]
    assert max(sizes) - min(sizes) <= 1


class _WindowedTokenizer:
    """Phonemizes as one phoneme per character, like a dense digit run."""

    def phonemize(self, text, lang):
        return "x" * len(text)


class _WindowedKokoro:
    def __init__(self):
        self.tokenizer = _WindowedTokenizer()
        self.calls = []

    def create(self, text, voice, speed, lang):
        if len(text) > 510:
            raise IndexError("index 511 is out of bounds for axis 0 with size 510")
        self.calls.append(text)
        return np.ones(len(text), dtype=np.float32), 24000


def test_create_bounded_splits_text_that_would_overflow_the_window():
    model = _WindowedKokoro()
    text = " ".join(["one million two hundred thousand"] * 40)  # ~1,300 phonemes
    with patch.object(TTSEngine, "_model", model):
        audio, rate = TTSEngine._create_bounded(text, "voice", 1.0, "en-us")
    assert rate == 24000
    assert len(model.calls) > 1
    assert all(len(call) <= TTSEngine._PHONEME_BUDGET for call in model.calls)
    assert " ".join(model.calls).split() == text.split()
    assert len(audio) == sum(len(call) for call in model.calls)


def test_create_bounded_splits_a_single_giant_token():
    model = _WindowedKokoro()
    with patch.object(TTSEngine, "_model", model):
        TTSEngine._create_bounded("a" * 2000, "voice", 1.0, "en-us")
    assert "".join(model.calls) == "a" * 2000


def test_create_bounded_passes_short_text_straight_through():
    model = _WindowedKokoro()
    with patch.object(TTSEngine, "_model", model):
        TTSEngine._create_bounded("Hello there.", "voice", 1.0, "en-us")
    assert model.calls == ["Hello there."]


def test_create_bounded_always_measures_short_text_with_digits():
    class DigitHeavy(_WindowedKokoro):
        def __init__(self):
            super().__init__()
            self.tokenizer.phonemize = lambda text, lang: "x" * (len(text) * 10)

        def create(self, text, voice, speed, lang):
            if len(text) * 10 > 510:
                raise IndexError("index 510 is out of bounds")
            self.calls.append(text)
            return np.ones(1, dtype=np.float32), 24000

    model = DigitHeavy()
    text = " ".join(["1234567"] * 15)  # 119 chars, ~1,190 phonemes
    with patch.object(TTSEngine, "_model", model):
        TTSEngine._create_bounded(text, "voice", 1.0, "en-us")
    assert " ".join(model.calls).split() == text.split()
