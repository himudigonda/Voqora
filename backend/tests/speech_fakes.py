"""Stand-ins for the speech pipeline's engine boundary."""

from types import SimpleNamespace
from unittest.mock import MagicMock

import numpy as np

SPELLED_OUT = SimpleNamespace(phonemize=lambda text, lang: text)


def kokoro_mock(samples: int = 100) -> MagicMock:
    """A Kokoro model whose phonemes are the text itself, so tests can read it."""
    model = MagicMock()
    model.tokenizer = SPELLED_OUT
    model.create.return_value = (np.ones(samples, dtype=np.float32), None)
    return model


def narrating(generate):
    """Adapt a fake that speaks one text into `EngineManager.narrate`."""

    async def narrate(segments, voice, speed, lang=None, failed=None, **options):
        options = {key: value for key, value in options.items() if value is not None}
        for index, segment in enumerate(segments):
            async for samples in generate(
                segment, voice, speed, lang, failed_segments=failed, **options
            ):
                yield index, samples

    return narrate
