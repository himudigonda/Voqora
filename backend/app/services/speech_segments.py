"""How text becomes utterances, and how long the silence after each one lasts."""

from __future__ import annotations

import re

SEGMENT_PAUSE_SECONDS = {
    ".": 0.35,
    "!": 0.35,
    "?": 0.35,
    ":": 0.2,
    ";": 0.2,
    ",": 0.06,
    "—": 0.15,
    "–": 0.15,
}
ELLIPSIS_PAUSE_SECONDS = 0.55
DEFAULT_SEGMENT_PAUSE_SECONDS = 0.1
PHRASE_PAUSE_SECONDS = 0.02
MIN_PAUSE_SCALE = 0.5
MAX_PAUSE_SCALE = 2.0
MAX_SEGMENT_WORDS = 30
MAX_SEGMENT_CHARS = 300

_SHORT_SEGMENT_WORDS = 2
_SHORT_SEGMENT_PAUSE_FACTOR = 0.7
_CLOSERS = "\"'”’)]"
_PHRASE_MIN_WORDS = 3
_OPENING_WORDS = 5
_RAMP_WORDS = 12
_RAMP_GROWTH = 2

_PHRASE_STARTERS = {
    "en": "and but or so because that which who when while where if as than then "
    "with without from into over under after before between through during by for "
    "in on at to of near",
    "es": "y e o u pero porque que cuando donde si como con sin desde hasta sobre "
    "entre por para en a de",
    "fr": "et ou mais car que qui quand où si comme avec sans depuis sur sous entre "
    "par pour dans en à de",
    "it": "e o ma perché che chi quando dove se come con senza da su tra fra per in "
    "a di",
    "pt": "e ou mas porque que quem quando onde se como com sem desde até sobre "
    "entre por para em a de",
}
_PHRASE_STARTERS = {
    language: frozenset(words.split()) for language, words in _PHRASE_STARTERS.items()
}

_NO_BREAK_AFTER_RE = re.compile(
    r"^\(?\d{1,3}[.)]$|(?:^|\s)"
    r"(?:[Mm]rs?|[Mm]s|[Dd]r|[Pp]rof|[Ss]r|[Jj]r|[Ss]t|[Vv]s|[Cc]f|al|[Ff]ig|[Aa]pprox"
    r"|e\.g|i\.e)\.$"
)
_REFERENCE_ABBR_RE = re.compile(
    r"(?:^|\s)(?:figs?|nos?|pp?|vols?|eqs?|secs?|ch|chap|art|para|pt|ex|ref|approx)\.$",
    re.IGNORECASE,
)
_ELLIPSIS_END_RE = re.compile(r"(?:\.\.\.|…)[\"'”’)\]]*$")
_ABBREVIATION_WINDOW = 32
_SEGMENT_SENTENCE_END_RE = re.compile(r"[.!?。！？।][\"'”’)\]]*$")
_PART_BOUNDARY_RE = re.compile(
    r"(?:(?<=[.!?:;,])|(?<=[.!?][\"'”’)\]])) +" r"|(?<=[。！？，；：।])\s*"
)


def segment_pause_seconds(segment: str) -> float:
    """Base (unscaled, speed-1) silence to place after `segment`."""
    stripped = segment.rstrip(_CLOSERS)
    if not stripped:
        return DEFAULT_SEGMENT_PAUSE_SECONDS
    if stripped.endswith(("...", "…")):
        return ELLIPSIS_PAUSE_SECONDS
    pause = SEGMENT_PAUSE_SECONDS.get(stripped[-1], DEFAULT_SEGMENT_PAUSE_SECONDS)
    if pause >= 0.3 and len(segment.split()) <= _SHORT_SEGMENT_WORDS:
        pause *= _SHORT_SEGMENT_PAUSE_FACTOR
    return pause


def pause_after(segment: str, *, continues: bool) -> float:
    pause = segment_pause_seconds(segment)
    if continues and pause == DEFAULT_SEGMENT_PAUSE_SECONDS:
        return PHRASE_PAUSE_SECONDS
    return pause


def _continues_sentence(previous: str, following: str) -> bool:
    """Whether a period at the end of `previous` is an abbreviation, not a stop.

    Segments are split before normalization, so a false sentence break both
    speaks a full stop mid-sentence and hides the number an abbreviation rule
    needs ("See Fig." | "3 and ..."). English sentences don't start lowercase,
    so a lowercase next word means the period belonged to an abbreviation
    ("5 p.m. tomorrow", "Apple Inc. announced"). An ellipsis keeps its pause.
    """
    tail = max(0, len(previous) - _ABBREVIATION_WINDOW)
    if _NO_BREAK_AFTER_RE.search(previous, tail):
        return True
    if not previous.endswith(".") or _ELLIPSIS_END_RE.search(previous, tail):
        return False
    first = following[:1]
    if first.islower():
        return True
    return first.isdigit() and bool(_REFERENCE_ABBR_RE.search(previous, tail))


def _split_long_part(part: str) -> list[str]:
    words = part.split()
    if len(words) <= MAX_SEGMENT_WORDS and len(part) <= MAX_SEGMENT_CHARS:
        return [part]
    if len(words) < 2:
        return [part]
    chunks = max(
        -(-len(words) // MAX_SEGMENT_WORDS), -(-len(part) // MAX_SEGMENT_CHARS)
    )
    size = -(-len(words) // chunks)
    return [" ".join(words[i : i + size]) for i in range(0, len(words), size)]


def _sentences(raw_text: str) -> list[list[str]]:
    merged: list[str] = []
    for part in _PART_BOUNDARY_RE.split(raw_text):
        part = part.strip()
        if not part:
            continue
        if merged and _continues_sentence(merged[-1], part):
            merged[-1] = f"{merged[-1]} {part}"
        else:
            merged.append(part)
    sentences: list[list[str]] = []
    current: list[str] = []
    for part in (piece for whole in merged for piece in _split_long_part(whole)):
        current.append(part)
        if _SEGMENT_SENTENCE_END_RE.search(part):
            sentences.append(current)
            current = []
    if current:
        sentences.append(current)
    return sentences


def _phrase_break(words: list[str], limit: int, lang: str) -> int | None:
    """Where to cut `words` after about `limit` of them, if a phrase ends there."""
    if len(words) <= limit + _PHRASE_MIN_WORDS:
        return None
    starters = _PHRASE_STARTERS.get(lang.split("-")[0].lower(), frozenset())
    breaks = [
        cut
        for cut in range(_PHRASE_MIN_WORDS, len(words) - _PHRASE_MIN_WORDS + 1)
        if words[cut - 1][-1] in SEGMENT_PAUSE_SECONDS
        or (words[cut].lower() in starters and words[cut - 1].lower() not in starters)
    ]
    within = [cut for cut in breaks if cut <= limit]
    return max(within) if within else min(breaks, default=None)


def _ramp(segments: list[str], lang: str) -> list[str]:
    """Open with a short phrase, then let each one grow no faster than the words
    already speaking can cover its synthesis."""
    ramped: list[str] = []
    spoken = 0
    for index, segment in enumerate(segments):
        words = segment.split()
        while spoken < _RAMP_WORDS:
            limit = max(_OPENING_WORDS, spoken * _RAMP_GROWTH)
            cut = _phrase_break(words, limit, lang)
            if cut is None:
                break
            ramped.append(" ".join(words[:cut]))
            spoken += cut
            words = words[cut:]
        if spoken >= _RAMP_WORDS:
            rest = [" ".join(words)] if ramped else [segment]
            return ramped + rest + segments[index + 1 :]
        ramped.append(" ".join(words) if len(words) < len(segment.split()) else segment)
        spoken += len(words)
    return ramped


def split_segments(text: str, *, ramp: bool = True, lang: str = "") -> list[str]:
    """Split text into sentence-level segments for streaming inference.

    Segments end at sentence punctuation (.!?). A sentence that is too long
    for one utterance is split at clause punctuation (, ; :). With `ramp`, the
    opening is also cut at natural phrase breaks so speech starts sooner; set
    `ramp=False` for offline callers, which have no latency budget.
    """
    raw_text = text.replace("\n", " ").strip()
    if not raw_text:
        return []
    segments: list[str] = []
    for sentence in _sentences(raw_text):
        cur: list[str] = []
        cur_words = 0
        cur_chars = 0
        for part in sentence:
            words = len(part.split())
            if cur and (
                cur_words + words > MAX_SEGMENT_WORDS
                or cur_chars + len(part) > MAX_SEGMENT_CHARS
            ):
                segments.append(" ".join(cur))
                cur, cur_words, cur_chars = [], 0, 0
            cur.append(part)
            cur_words += words
            cur_chars += len(part) + 1
        if cur:
            segments.append(" ".join(cur))
    if not segments:
        return [raw_text]
    return _ramp(segments, lang) if ramp else segments
