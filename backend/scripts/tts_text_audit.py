"""Show what the speech normalizer does to a text, and what it leaves unspoken.

    uv run python scripts/tts_text_audit.py notes.txt
    pbpaste | uv run python scripts/tts_text_audit.py -

Prints each changed line as `before -> after`, then a worklist of tokens that
still contain digits/symbols (what espeak will have to guess at). When
something sounds wrong in the app, paste that text here, add a case to
tests/test_speech_normalizer.py, and fix the rule.
"""

import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.services.speech_normalizer import (  # noqa: E402
    find_unspoken,
    normalize_for_speech,
)


def main() -> int:
    src = sys.argv[1] if len(sys.argv) > 1 else "-"
    text = sys.stdin.read() if src == "-" else Path(src).read_text()
    leftovers: Counter[str] = Counter()
    for line in text.splitlines():
        if not line.strip():
            continue
        out = normalize_for_speech(line)
        if out != line:
            print(f"{line}\n   -> {out}")
        leftovers.update(find_unspoken(line))
    print("\n--- still unspoken (worklist) ---")
    for tok, n in leftovers.most_common(50):
        print(f"{n:4}  {tok}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
