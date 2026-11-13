"""Written-form -> spoken-form text normalization for English TTS.

The phonemizer (espeak-ng) is handed raw text and only knows simple rules, so
things people write every day come out wrong:

    "$1,253"          -> "dollar one, two hundred fifty three"
    "Dr. Smith"       -> "Doctor <sentence pause> Smith"
    "3:30pm"          -> "three: thirty p m"
    "3-2", "pp. 12-15"-> "three dash two", "twelve dash fifteen"
    "1999"            -> "nineteen hundred ninety nine"
    "km/h"            -> "k m slash h"

This module rewrites those into plain words *before* synthesis. It is applied
to the text that is spoken only; the transcript/display text is untouched.

Design rules: conservative (when a reading is ambiguous, leave the text for
espeak), English only, and idempotent (output contains no digits/symbols these
rules act on).
"""

from __future__ import annotations

import re

_ONES = (
    "zero one two three four five six seven eight nine ten eleven twelve "
    "thirteen fourteen fifteen sixteen seventeen eighteen nineteen"
).split()
_TENS = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()
_SCALES = [
    (10**12, "trillion"),
    (10**9, "billion"),
    (10**6, "million"),
    (10**3, "thousand"),
]


def int_to_words(n: int) -> str:
    if n < 0:
        return "minus " + int_to_words(-n)
    if n < 20:
        return _ONES[n]
    if n < 100:
        t, o = divmod(n, 10)
        return _TENS[t] + (f"-{_ONES[o]}" if o else "")
    if n < 1000:
        h, r = divmod(n, 100)
        return f"{_ONES[h]} hundred" + (f" {int_to_words(r)}" if r else "")
    for size, name in _SCALES:
        if n >= size:
            q, r = divmod(n, size)
            return f"{int_to_words(q)} {name}" + (f" {int_to_words(r)}" if r else "")
    return str(n)  # unreachable


def _digits_to_words(digits: str) -> str:
    """'253' -> 'two hundred fifty-three'; very long runs are read digit by digit."""
    if len(digits) > 15:
        return " ".join(_ONES[int(c)] for c in digits)
    return int_to_words(int(digits))


def _decimal_words(frac: str) -> str:
    return " ".join(_ONES[int(c)] for c in frac)


_ORD_IRREGULAR = {
    "one": "first",
    "two": "second",
    "three": "third",
    "five": "fifth",
    "eight": "eighth",
    "nine": "ninth",
    "twelve": "twelfth",
}


def ordinal_words(n: int) -> str:
    words = int_to_words(n)
    head, sep, last = words.rpartition("-")
    if not sep:
        head, sep, last = words.rpartition(" ")
    if last in _ORD_IRREGULAR:
        last = _ORD_IRREGULAR[last]
    elif last.endswith("y"):
        last = last[:-1] + "ieth"
    else:
        last += "th"
    return f"{head}{sep}{last}"


def year_words(y: int) -> str:
    """1999 -> 'nineteen ninety-nine', 2005 -> 'two thousand five', 1900 -> 'nineteen hundred'."""
    if 2000 <= y <= 2009:
        return int_to_words(y)
    hi, lo = divmod(y, 100)
    if lo == 0:
        return f"{int_to_words(hi)} hundred"
    lo_words = f"oh {int_to_words(lo)}" if lo < 10 else int_to_words(lo)
    return f"{int_to_words(hi)} {lo_words}"


# ------------------------------------------------------------------- tables

_MONTHS = {
    "jan": "January",
    "feb": "February",
    "mar": "March",
    "apr": "April",
    "may": "May",
    "jun": "June",
    "jul": "July",
    "aug": "August",
    "sep": "September",
    "sept": "September",
    "oct": "October",
    "nov": "November",
    "dec": "December",
    "january": "January",
    "february": "February",
    "march": "March",
    "april": "April",
    "june": "June",
    "july": "July",
    "august": "August",
    "september": "September",
    "october": "October",
    "november": "November",
    "december": "December",
}
_MONTH_RE = (
    r"(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|"
    r"Aug(?:ust)?|Sept?(?:ember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)"
)

_CURRENCY = {
    "$": ("dollar", "dollars", "cent", "cents"),
    "£": ("pound", "pounds", "penny", "pence"),
    "€": ("euro", "euros", "cent", "cents"),
    "¥": ("yen", "yen", "sen", "sen"),
}
_MAGNITUDE = {
    "k": "thousand",
    "thousand": "thousand",
    "m": "million",
    "mm": "million",
    "mn": "million",
    "million": "million",
    "b": "billion",
    "bn": "billion",
    "billion": "billion",
    "t": "trillion",
    "tn": "trillion",
    "trillion": "trillion",
}

# (singular, plural). Only unambiguous unit spellings; bare "m", "s", "g", "l"
# are deliberately absent.
_UNITS = {
    "km/h": ("kilometer per hour", "kilometers per hour"),
    "kph": ("kilometer per hour", "kilometers per hour"),
    "mph": ("mile per hour", "miles per hour"),
    "km": ("kilometer", "kilometers"),
    "kg": ("kilogram", "kilograms"),
    "mg": ("milligram", "milligrams"),
    "cm": ("centimeter", "centimeters"),
    "mm": ("millimeter", "millimeters"),
    "lb": ("pound", "pounds"),
    "lbs": ("pound", "pounds"),
    "oz": ("ounce", "ounces"),
    "ml": ("milliliter", "milliliters"),
    "kb": ("kilobyte", "kilobytes"),
    "mb": ("megabyte", "megabytes"),
    "gb": ("gigabyte", "gigabytes"),
    "tb": ("terabyte", "terabytes"),
    "khz": ("kilohertz", "kilohertz"),
    "mhz": ("megahertz", "megahertz"),
    "ghz": ("gigahertz", "gigahertz"),
    "hz": ("hertz", "hertz"),
    "ms": ("millisecond", "milliseconds"),
}

_TITLES = {
    "Mr": "Mister",
    "Mrs": "Missus",
    "Ms": "Miss",
    "Dr": "Doctor",
    "Prof": "Professor",
    "Sr": "Senior",
    "Jr": "Junior",
    "Gen": "General",
    "Sen": "Senator",
    "Rep": "Representative",
    "Gov": "Governor",
    "Capt": "Captain",
    "Lt": "Lieutenant",
    "Col": "Colonel",
    "Sgt": "Sergeant",
}

_FRACTIONS = {
    (1, 2): "one half",
    (1, 3): "one third",
    (2, 3): "two thirds",
    (1, 4): "one quarter",
    (3, 4): "three quarters",
    (1, 8): "one eighth",
}

_NUM = r"\d{1,3}(?:,\d{3})+|\d+"

# --------------------------------------------------------------------- rules


def _money_amount(sym: str, intpart: str, frac: str | None, mag: str | None) -> str:
    one, many, cent1, centn = _CURRENCY[sym]
    intpart = intpart.replace(",", "")
    if mag:
        amount = _digits_to_words(intpart)
        if frac:
            amount += " point " + _decimal_words(frac)
        return f"{amount} {_MAGNITUDE[mag.lower()]} {many}"
    value = int(intpart)
    cents = int((frac + "0")[:2]) if frac else 0
    if value == 0 and cents:
        return f"{int_to_words(cents)} {cent1 if cents == 1 else centn}"
    out = f"{_digits_to_words(intpart)} {one if value == 1 else many}"
    if cents:
        out += f" and {int_to_words(cents)} {cent1 if cents == 1 else centn}"
    return out


_MONEY_RE = re.compile(
    rf"(?<![\w.])(-)?([$£€¥])\s?({_NUM})(?:\.(\d+))?"
    r"(?:\s?(thousand|million|billion|trillion|bn|mn|tn|mm|[kKmMbBtT])(?![A-Za-z0-9]))?"
    r"(?![\d]|[.,]\d)"
)


def _money_sub(m: re.Match) -> str:
    neg, sym, intpart, frac, mag = m.groups()
    text = _money_amount(sym, intpart, frac, mag)
    return ("minus " if neg else "") + text


_CURRENCY_CODE_RE = re.compile(
    rf"(?<![\w.])({_NUM})(?:\.(\d{{1,2}}))?\s?(USD|EUR|GBP)\b"
)


def _code_sub(m: re.Match) -> str:
    intpart, frac, code = m.groups()
    sym = {"USD": "$", "EUR": "€", "GBP": "£"}[code]
    return _money_amount(sym, intpart, frac, None)


_TIME_RE = re.compile(
    r"(?<![\w:.])(\d{1,2}):(\d{2})(?::(\d{2}))?\s?(?:([AaPp])\.?[Mm]\.?(?![A-Za-z]))?(?![\w:]|\.\d)"
)


def _time_sub(m: re.Match) -> str:
    hh, mm, ss, ap = m.groups()
    h, mi = int(hh), int(mm)
    if mi > 59 or (ss and int(ss) > 59) or h > 24:
        return m.group(0)
    if ss:  # durations like 1:23:45 -> leave to espeak
        return m.group(0)
    suffix = f" {ap.upper()} M" if ap else ""
    if ap and not (1 <= h <= 12):
        return m.group(0)
    if mi == 0:
        return f"{int_to_words(h)} o'clock" if not ap else f"{int_to_words(h)}{suffix}"
    minutes = f"oh {int_to_words(mi)}" if mi < 10 else int_to_words(mi)
    return f"{int_to_words(h)} {minutes}{suffix}"


_AMPM_RE = re.compile(r"(?<![\w.])(\d{1,2})\s?([AaPp])\.?[Mm]\.?(?![A-Za-z])")


def _ampm_sub(m: re.Match) -> str:
    h = int(m.group(1))
    if not 1 <= h <= 12:
        return m.group(0)
    return f"{int_to_words(h)} {m.group(2).upper()} M"


_DATE_RE = re.compile(
    rf"\b({_MONTH_RE})\.?\s+(\d{{1,2}})(?:st|nd|rd|th)?(?!\d|:)"
    r"(?:,?\s+(1[0-9]{3}|20[0-9]{2})(?!\d))?"
)


def _date_sub(m: re.Match) -> str:
    month, day, year = m.groups()
    d = int(day)
    if not 1 <= d <= 31:
        return m.group(0)
    out = f"{_MONTHS[month.lower().rstrip('.')]} {ordinal_words(d)}"
    if year:
        out += f", {year_words(int(year))}"
    return out


_MONTH_YEAR_RE = re.compile(rf"\b({_MONTH_RE})\.?,?\s+(1[0-9]{{3}}|20[0-9]{{2}})(?!\d)")


def _month_year_sub(m: re.Match) -> str:
    return f"{_MONTHS[m.group(1).lower().rstrip('.')]} {year_words(int(m.group(2)))}"


_ISO_DATE_RE = re.compile(r"(?<![\d-])(\d{4})-(\d{2})-(\d{2})(?![\d-])")


def _iso_sub(m: re.Match) -> str:
    y, mo, d = int(m.group(1)), int(m.group(2)), int(m.group(3))
    if not (1 <= mo <= 12 and 1 <= d <= 31):
        return m.group(0)
    names = list(dict.fromkeys(_MONTHS.values()))
    return f"{names[mo - 1]} {ordinal_words(d)}, {year_words(y)}"


_ORDINAL_RE = re.compile(rf"(?<![\w.])({_NUM})(st|nd|rd|th)\b", re.IGNORECASE)


def _ordinal_sub(m: re.Match) -> str:
    return ordinal_words(int(m.group(1).replace(",", "")))


_DECADE_RE = re.compile(r"(?<![\w.])(1[0-9]|20)(\d)0s\b")


def _decade_sub(m: re.Match) -> str:
    y = int(m.group(1) + m.group(2) + "0")
    hi, lo = divmod(y, 100)
    if lo == 0:
        return year_words(y) + "s"
    tens = int_to_words(lo)
    plural = tens[:-1] + "ies" if tens.endswith("y") else tens + "s"
    return f"{int_to_words(hi)} {plural}"


_YEAR_CONTEXT_RE = re.compile(
    r"(?:\b(?:in|since|by|until|till|from|during|circa|year|of|before|after|"
    r"through|to|between|and|late|early|mid|around|c\.|ca\.|born|died|founded|"
    r"published|established|written|released|built|elected)\s+|\(\s*)"
    r"(1[5-9]\d{2}|20\d{2})(?![\d,.]?\d)",
    re.IGNORECASE,
)


def _year_ctx_sub(m: re.Match) -> str:
    start = m.start(1) - m.start(0)
    return m.group(0)[:start] + year_words(int(m.group(1)))


_RANGE_RE = re.compile(
    rf"(?<![\w.,/-])({_NUM})(?:\.(\d+))?\s?[–—-]\s?({_NUM})(?:\.(\d+))?(?![\w,/-]|\.\d)"
)


def _range_sub(m: re.Match) -> str:
    a, af, b, bf = m.groups()
    a_s, b_s = a.replace(",", ""), b.replace(",", "")

    def say(x: str, frac: str | None) -> str:
        if frac is None and len(x) == 4 and 1500 <= int(x) <= 2099:
            return year_words(int(x))
        out = _digits_to_words(x)
        return out + (" point " + _decimal_words(frac) if frac else "")

    # Phone-ish / ID-ish (3-4 digits) or leading zeros: leave to espeak.
    if (len(a_s) == 3 and len(b_s) == 4) or a_s.startswith("0") or b_s.startswith("0"):
        return m.group(0)
    return f"{say(a_s, af)} to {say(b_s, bf)}"


_FRACTION_RE = re.compile(r"(?<![\w./-])(\d)/(\d{1,2})(?![\w/.-]|\d)")


def _fraction_sub(m: re.Match) -> str:
    key = (int(m.group(1)), int(m.group(2)))
    return _FRACTIONS.get(key, m.group(0))


_UNIT_RE = re.compile(
    rf"(?<![\w.])(-)?(\d+(?:,\d{{3}})*)(?:\.(\d+))?\s?({'|'.join(sorted((re.escape(u) for u in _UNITS), key=len, reverse=True))})\b",
    re.IGNORECASE,
)


def _unit_sub(m: re.Match) -> str:
    neg, whole, frac, unit = m.groups()
    sing, plur = _UNITS[unit.lower()]
    whole = whole.replace(",", "")
    is_one = frac is None and int(whole) == 1
    num = _digits_to_words(whole) + (" point " + _decimal_words(frac) if frac else "")
    return f"{'minus ' if neg else ''}{num} {sing if is_one else plur}"


_DEGREE_RE = re.compile(r"(?<![\w.])(-)?(\d+)(?:\.(\d+))?\s?°\s?([CFcf])?(?![A-Za-z])")


def _degree_sub(m: re.Match) -> str:
    neg, whole, frac, scale = m.groups()
    num = _digits_to_words(whole) + (" point " + _decimal_words(frac) if frac else "")
    unit = {"c": " Celsius", "f": " Fahrenheit"}.get((scale or "").lower(), "")
    plural = "" if (frac is None and int(whole) == 1) else "s"
    return f"{'minus ' if neg else ''}{num} degree{plural}{unit}"


_TIMES_RE = re.compile(r"(?<![\w.])(\d+(?:\.\d+)?)\s?[x×](?![\w])")


def _times_sub(m: re.Match) -> str:
    n = m.group(1)
    if "." in n:
        a, b = n.split(".")
        return f"{_digits_to_words(a)} point {_decimal_words(b)} times"
    return f"{_digits_to_words(n)} times"


_PERCENT_RE = re.compile(rf"(?<![\w.])(-)?({_NUM})(?:\.(\d+))?\s?%")


def _percent_sub(m: re.Match) -> str:
    neg, whole, frac = m.groups()
    num = _digits_to_words(whole.replace(",", ""))
    if frac:
        num += " point " + _decimal_words(frac)
    return f"{'minus ' if neg else ''}{num} percent"


_NUMBER_SIGN_RE = re.compile(r"(?<![\w&])#\s?(\d+)\b")
_GROUPED_RE = re.compile(r"(?<![\w.,])(-)?(\d{1,3}(?:,\d{3})+)(?:\.(\d+))?(?![\d]|,\d)")


def _grouped_sub(m: re.Match) -> str:
    neg, whole, frac = m.groups()
    out = _digits_to_words(whole.replace(",", ""))
    if frac:
        out += " point " + _decimal_words(frac)
    return ("minus " if neg else "") + out


_ABBR_TITLE_RE = re.compile(r"\b(" + "|".join(_TITLES) + r")\.(?=\s+[A-Z\"'(])")

_ABBREVIATIONS: list[tuple[re.Pattern, str]] = [
    (re.compile(r"\be\.g\.,?", re.IGNORECASE), "for example,"),
    (re.compile(r"\bi\.e\.,?", re.IGNORECASE), "that is,"),
    (re.compile(r"\betc\.(?=\s+[a-z,;)])"), "et cetera"),
    (re.compile(r"\betc\.(?=\s*$|\s+[A-Z\"'(])"), "et cetera."),
    (re.compile(r"\bvs\.?(?=\s)", re.IGNORECASE), "versus"),
    (re.compile(r"\bcf\.(?=\s)"), "compare"),
    (re.compile(r"\bapprox\.(?=\s)", re.IGNORECASE), "approximately"),
    (re.compile(r"\bFigs\.(?=\s*\d)"), "Figures"),
    (re.compile(r"\bFig\.(?=\s*\d)"), "Figure"),
    (re.compile(r"\bpp\.(?=\s*\d)"), "pages"),
    (re.compile(r"\bp\.(?=\s*\d)"), "page"),
    (re.compile(r"\bVol\.(?=\s*\d)"), "Volume"),
    (re.compile(r"\bNo\.(?=\s*\d)"), "Number"),
    (re.compile(r"\bch\.(?=\s*\d)", re.IGNORECASE), "chapter"),
    (re.compile(r"\bsec\.(?=\s*\d)", re.IGNORECASE), "section"),
    (re.compile(r"\bPh\.?D\.?"), "P H D"),
    (re.compile(r"\bM\.?D\.(?=\s|,|$)"), "M D"),
]

_INITIALISM_RE = re.compile(r"\b(?:[A-Z]\.){2,}")


def _initialism_sub(m: re.Match) -> str:
    return " ".join(c for c in m.group(0) if c.isalpha())


_AMP_RE = re.compile(r"\s&\s|(?<=\w)&(?=\w)")
_PLUS_RE = re.compile(r"(?<=\w)\s\+\s(?=\w)")
_EQ_RE = re.compile(r"(?<=\w)\s=\s(?=\w)")
_SLASH_WORDS_RE = re.compile(r"(?<=[A-Za-z])/(?=[A-Za-z])")
_APPROX_RE = re.compile(r"~\s?(?=\d)")
_MULT_RE = re.compile(r"(?<=\d)\s?[×]\s?(?=\d)")


def _slash_sub(m: re.Match) -> str:
    return " "  # and/or, his/her -> "and or", "his her"; km/h handled earlier


_DASHES_RE = re.compile(r"\s[–—]\s|—")


def normalize_for_speech(text: str, lang: str = "en-us") -> str:
    """Rewrite written-form text into the words a person would actually say."""
    if not text or not lang.lower().startswith("en"):
        return text

    t = text

    # Money first: must see "$1,253" before comma-grouping or bare numbers do.
    t = _MONEY_RE.sub(_money_sub, t)
    t = _CURRENCY_CODE_RE.sub(_code_sub, t)

    # Abbreviations (dropping the period also removes a bogus sentence pause).
    t = _ABBR_TITLE_RE.sub(lambda m: _TITLES[m.group(1)], t)
    for pattern, repl in _ABBREVIATIONS:
        t = pattern.sub(repl, t)
    t = _INITIALISM_RE.sub(_initialism_sub, t)

    # Dates and times.
    t = _ISO_DATE_RE.sub(_iso_sub, t)
    t = _DATE_RE.sub(_date_sub, t)
    t = _MONTH_YEAR_RE.sub(_month_year_sub, t)
    t = _TIME_RE.sub(_time_sub, t)
    t = _AMPM_RE.sub(_ampm_sub, t)
    t = _DECADE_RE.sub(_decade_sub, t)

    # Ranges before years/numbers so "1999-2001" and "pp. 12-15" read as a pair.
    t = _RANGE_RE.sub(_range_sub, t)

    # Quantities.
    t = _PERCENT_RE.sub(_percent_sub, t)
    t = _UNIT_RE.sub(_unit_sub, t)
    t = _DEGREE_RE.sub(_degree_sub, t)
    t = _ORDINAL_RE.sub(_ordinal_sub, t)
    t = _FRACTION_RE.sub(_fraction_sub, t)
    t = _TIMES_RE.sub(_times_sub, t)
    t = _NUMBER_SIGN_RE.sub(lambda m: f"number {_digits_to_words(m.group(1))}", t)
    t = _YEAR_CONTEXT_RE.sub(_year_ctx_sub, t)
    t = _GROUPED_RE.sub(_grouped_sub, t)

    # Symbols.
    t = _AMP_RE.sub(" and ", t)
    t = _PLUS_RE.sub(" plus ", t)
    t = _EQ_RE.sub(" equals ", t)
    t = _APPROX_RE.sub("about ", t)
    t = _MULT_RE.sub(" times ", t)
    t = _SLASH_WORDS_RE.sub(_slash_sub, t)
    t = _DASHES_RE.sub(", ", t)

    return re.sub(r"[ \t]{2,}", " ", t).strip()
