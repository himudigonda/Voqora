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
    "₹": ("rupee", "rupees", "paisa", "paise"),
    "₩": ("won", "won", "jeon", "jeon"),
    "₽": ("ruble", "rubles", "kopek", "kopeks"),
    "₺": ("lira", "lira", "kurus", "kurus"),
    "₪": ("shekel", "shekels", "agora", "agorot"),
    "₦": ("naira", "naira", "kobo", "kobo"),
    "₱": ("peso", "pesos", "centavo", "centavos"),
    "฿": ("baht", "baht", "satang", "satang"),
}
_CURRENCY_SYMBOLS = "".join(re.escape(c) for c in _CURRENCY)
# Dollar-denominated prefixes: "CAD $50", "US$50", "C$50", "A$5".
_DOLLAR_PREFIXES = {
    "USD": "",
    "US": "",
    "CAD": "Canadian ",
    "C": "Canadian ",
    "AUD": "Australian ",
    "A": "Australian ",
    "NZD": "New Zealand ",
    "NZ": "New Zealand ",
    "HKD": "Hong Kong ",
    "HK": "Hong Kong ",
    "SGD": "Singapore ",
    "S": "Singapore ",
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

# Western grouping, Indian lakh/crore grouping ("1,04,000"), or plain digits.
_NUM = r"\d{1,2}(?:,\d{2})+,\d{3}|\d{1,3}(?:,\d{3})+|\d+"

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
    if frac and len(frac) > 2 and int(frac):
        # "$0.002" is a fraction of a cent; truncating it to cents said "zero".
        return f"{_digits_to_words(intpart)} point {_decimal_words(frac)} {many}"
    cents = int((frac + "0")[:2]) if frac else 0
    if value == 0 and cents:
        return f"{int_to_words(cents)} {cent1 if cents == 1 else centn}"
    out = f"{_digits_to_words(intpart)} {one if value == 1 else many}"
    if cents:
        out += f" and {int_to_words(cents)} {cent1 if cents == 1 else centn}"
    return out


_MONEY_RE = re.compile(
    rf"(?<![\w.])(-)?([{_CURRENCY_SYMBOLS}])\s?({_NUM})(?:\.(\d+))?"
    r"(?:\s?(thousand|million|billion|trillion|bn|mn|tn|mm|[kKmMbBtT])(?![A-Za-z0-9]))?"
    r"(?![\d]|[.,]\d)"
)


def _money_sub(m: re.Match) -> str:
    neg, sym, intpart, frac, mag = m.groups()
    text = _money_amount(sym, intpart, frac, mag)
    return ("negative " if neg else "") + text


_MAG_ALT = r"thousand|million|billion|trillion|bn|mn|tn|mm|[kKmMbBtT]"
_MONEY_RANGE_RE = re.compile(
    rf"(?<![\w.])([{_CURRENCY_SYMBOLS}])\s?({_NUM})(?:\.(\d+))?(?:\s?({_MAG_ALT})(?![A-Za-z0-9]))?"
    rf"\s?[\u2013\u2014-]\s?\1?\s?({_NUM})(?:\.(\d+))?(?:\s?({_MAG_ALT})(?![A-Za-z0-9]))?"
    r"(?![\d]|[.,]\d)"
)


def _money_range_sub(m: re.Match) -> str:
    """ "$10-$20" -> "ten to twenty dollars" (the unit is said once, at the end)."""
    sym, a, af, amag, b, bf, bmag = m.groups()
    if af or bf or (amag and amag.lower() != (bmag or "").lower()):
        first = _money_amount(sym, a, af, amag)
    else:
        first = _digits_to_words(a.replace(",", ""))
    return f"{first} to {_money_amount(sym, b, bf, bmag)}"


_DOLLAR_PREFIX_RE = re.compile(
    rf"(?<![\w.$])(USD|CAD|AUD|NZD|HKD|SGD|US|NZ|HK|[CAS])\s?\$\s?({_NUM})(?:\.(\d+))?"
    rf"(?:\s?({_MAG_ALT})(?![A-Za-z0-9]))?(?![\d]|[.,]\d)"
)


def _dollar_prefix_sub(m: re.Match) -> str:
    prefix, intpart, frac, mag = m.groups()
    nationality = _DOLLAR_PREFIXES[prefix]
    words = _money_amount("$", intpart, frac, mag)
    return re.sub(r"\bdollar", f"{nationality}dollar", words, count=1)


_CURRENCY_CODE_RE = re.compile(
    rf"(?<![\w.])({_NUM})(?:\.(\d{{1,2}}))?\s?(USD|EUR|GBP|JPY|CHF|CNY|INR|CAD|AUD)\b"
)


def _code_sub(m: re.Match) -> str:
    intpart, frac, code = m.groups()
    sym = {"USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥", "INR": "₹"}.get(code)
    if sym is None:
        one, many = _PREFIX_CURRENCY_WORDS[code]
        value = int(intpart.replace(",", ""))
        return f"{_digits_to_words(intpart.replace(',', ''))} {one if value == 1 else many}"
    return _money_amount(sym, intpart, frac, None)


def _kept_stop(m: re.Match) -> str:
    """A full stop that ended both an abbreviation and its sentence.

    "It was 3 a.m. The dog barked." or "...King Jr." -- expanding the
    abbreviation must not also swallow the sentence's own stop, or the voice
    loses its falling end-of-sentence contour.
    """
    if not m.group(0).endswith("."):
        return ""
    rest = m.string[m.end() :]
    return "." if re.match(r"\s*$|\s+[\"'(\u201c]?[A-Z]", rest) else ""


_TIME_RE = re.compile(
    r"(?<![\w:.])(\d{1,2}):(\d{2})(?::(\d{2}))?\s?(?:([AaPp])\.?[Mm]\.?(?![A-Za-z]))?(?![\w:]|\.\d)"
)


def _time_sub(m: re.Match) -> str:
    hh, mm, ss, ap = m.groups()
    h, mi = int(hh), int(mm)
    if mi > 59 or (ss and int(ss) > 59) or (h > 24 and not ss):
        return m.group(0)
    if ss:  # a duration like 1:23:45
        parts = [(h, "hour"), (mi, "minute"), (int(ss), "second")]
        said = [
            f"{int_to_words(v)} {unit}{'' if v == 1 else 's'}" for v, unit in parts if v
        ]
        return ", ".join(said) if said else "zero seconds"
    suffix = f" {ap.upper()} M{_kept_stop(m)}" if ap else ""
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
    return f"{int_to_words(h)} {m.group(2).upper()} M{_kept_stop(m)}"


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


_YEAR_STRONG_RE = re.compile(
    r"(?:\b(?:year|circa|since|born|died|founded|published|established|written|"
    r"released|built|elected|c\.|ca\.|Q[1-4]|FY|H[12])\s*|\(\s*)"
    r"(1\d{3}|20\d{2})(?![\d,.]?\d)",
    re.IGNORECASE,
)
_YEAR_WEAK_RE = re.compile(
    r"(?:\b(?:in|by|until|till|from|during|before|after|through|to|between|and|"
    r"late|early|mid|around)\s+)(1[5-9]\d{2}|20\d{2})(?![\d,.]?\d)",
    re.IGNORECASE,
)


def _year_ctx_sub(m: re.Match) -> str:
    start = m.start(1) - m.start(0)
    return m.group(0)[:start] + year_words(int(m.group(1)))


_RANGE_RE = re.compile(
    rf"(?<![\w.,/-])({_NUM})(?:\.(\d+))?\s?[–—-]\s?({_NUM})(?:\.(\d+))?(?![\w/-]|[.,]\d)"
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


_FRACTION_RE = re.compile(r"(?<![\w./-])(\d{1,2})/(\d{1,2})(?![\w/-]|\.\d|\d)")


_FRACTION_DENOMINATORS = {2: ("half", "halves"), 4: ("quarter", "quarters")}
_FRACTION_CONTEXT_RE = re.compile(
    r"\s+(?:of|cups?|inch(?:es)?|in\.|teaspoons?|tsp|tablespoons?|tbsp|miles?|pounds?|lbs?"
    r"|ounces?|oz|hours?|liters?|litres?|gallons?|pints?|sticks?|cans?|mile|acres?|turns?)\b"
)


def _fraction_words(num: int, den: int) -> str:
    one, many = _FRACTION_DENOMINATORS.get(den, (None, None))
    if one is None:
        one = ordinal_words(den)
        many = one + "s"
    return f"{int_to_words(num)} {one if num == 1 else many}"


def _fraction_sub(m: re.Match) -> str:
    num, den = int(m.group(1)), int(m.group(2))
    key = (num, den)
    if key in _FRACTIONS:
        return _FRACTIONS[key]
    if (num, den) == (9, 11) or not (0 < num < den <= 16):
        return m.group(0)
    # Cooking, measurement and "2/5 of" read as fractions; a bare "4/5" is a
    # score or rating ("four out of five").
    if den in (3, 4, 8, 16) or _FRACTION_CONTEXT_RE.match(m.string, m.end()):
        return _fraction_words(num, den)
    return f"{int_to_words(num)} out of {int_to_words(den)}"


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


_ABBR_TITLE_RE = re.compile(
    r"\b(" + "|".join(_TITLES) + r")\.(?=\s+[A-Z\"'(]|\s+(?:and|&)\s+(?:Mrs?|Ms|Dr)\.)"
)
# "123 Lake Dr." / "Lake Dr., Austin" -- a capitalized street name before Dr.
# and no name after it. Runs after the title rule, which claims "Dr. Smith".
_DRIVE_RE = re.compile(r"\b([A-Z][a-z]+)\sDr\.(?=\s*$|\s*[,;)]|\s+[a-z\d])")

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


_AMP_RE = re.compile(r"(?<!\S)&(?!\S)|(?<=\w)&(?=\w)")
_PLUS_RE = re.compile(r"(?<=\w\s)\+(?=\s\w)")
_EQ_RE = re.compile(r"(?<=\w\s)=(?=\s\w)")
_SLASH_WORDS_RE = re.compile(r"(?<=[A-Za-z])/(?=[A-Za-z])")
_APPROX_RE = re.compile(r"~\s?(?=\d)")
_MULT_RE = re.compile(r"(?<=\d)\s?[×]\s?(?=\d)")


def _slash_sub(m: re.Match) -> str:
    return " "  # and/or, his/her -> "and or", "his her"; km/h handled earlier


_DASHES_RE = re.compile(r"\s[–—]\s|—")


# ------------------------------------------------------------- extra rules

_CLOCK = r"\d{1,2}(?::\d{2})?\s?(?:[AaPp]\.?[Mm]\.?)?"
_TIME_RANGE_RE = re.compile(
    rf"(?<![\w:.])({_CLOCK})\s?[\u2013\u2014-]\s?({_CLOCK})(?![\w:]|\.\d)"
)


def _say_clock(raw: str) -> str | None:
    m = re.fullmatch(r"(\d{1,2})(?::(\d{2}))?\s?(?:([AaPp])\.?[Mm]\.?)?", raw.strip())
    if not m:
        return None
    h, mi, ap = int(m.group(1)), int(m.group(2) or 0), m.group(3)
    if mi > 59 or h > 24 or (ap and not 1 <= h <= 12):
        return None
    suffix = f" {ap.upper()} M" if ap else ""
    if mi == 0:
        return f"{int_to_words(h)}{suffix}" if ap else None
    minutes = f"oh {int_to_words(mi)}" if mi < 10 else int_to_words(mi)
    return f"{int_to_words(h)} {minutes}{suffix}"


def _time_range_sub(m: re.Match) -> str:
    a, b = m.group(1), m.group(2)
    if not (re.search(r"[:AaPp]", a) or re.search(r"[:AaPp]", b)):
        return m.group(0)
    sa = _say_clock(a) or (int_to_words(int(re.match(r"\d+", a).group(0))))
    sb = _say_clock(b) or (int_to_words(int(re.match(r"\d+", b).group(0))))
    return f"{sa} to {sb}"


_DAYS = {
    "mon": "Monday",
    "tue": "Tuesday",
    "tues": "Tuesday",
    "wed": "Wednesday",
    "thu": "Thursday",
    "thur": "Thursday",
    "thurs": "Thursday",
    "fri": "Friday",
    "sat": "Saturday",
    "sun": "Sunday",
}
_DAY_RANGE_RE = re.compile(
    r"\b(Mon|Tues?|Wed|Thu(?:rs?)?|Fri|Sat|Sun)\.?\s?[\u2013\u2014-]\s?"
    r"(Mon|Tues?|Wed|Thu(?:rs?)?|Fri|Sat|Sun)\b\.?"
)


def _DAY_RANGE_SUB(m: re.Match) -> str:  # noqa: N802
    return f"{_DAYS[m.group(1).lower()]} to {_DAYS[m.group(2).lower()]}"


_FEET_INCH_RE = re.compile(r"(?<![\w.])(\d)'\s?(\d{1,2})(?:\"|\u201d|'')?(?![\w])")
_FEET_ONLY_RE = re.compile(r"(?<![\w.])(\d{1,2})'(?![\w'\d])")
_DIMENSION_RE = re.compile(
    r"(?<![\w.])(\d+(?:\.\d+)?)\s?(ft|in|cm|mm|m|km|yd)?\s?x\s?(\d+(?:\.\d+)?)(\s?(?:ft|cm|mm|km|yd))?(?![\w])",
    re.IGNORECASE,
)

_MORE_UNITS = {
    "ft": ("foot", "feet"),
    "yd": ("yard", "yards"),
    "hr": ("hour", "hours"),
    "hrs": ("hour", "hours"),
    "min": ("minute", "minutes"),
    "mins": ("minute", "minutes"),
    "sec": ("second", "seconds"),
    "secs": ("second", "seconds"),
}
_UNITS.update(_MORE_UNITS)
_UNIT_RE = re.compile(
    rf"(?<![\w.])(-)?(\d+(?:,\d{{3}})*)(?:\.(\d+))?\s?({'|'.join(sorted((re.escape(u) for u in _UNITS), key=len, reverse=True))})\b",
    re.IGNORECASE,
)

_SUFFIX_MAG_RE = re.compile(
    rf"(?<![\w.$])({_NUM})(?:\.(\d+))?\s?(bn|[kKMB])(?![A-Za-z0-9])(?!\s?(?:run|race|resolution|video|display|monitor|TV|FPS|fps))"
)


def _suffix_mag_sub(m: re.Match) -> str:
    whole, frac, mag = m.groups()
    name = _MAGNITUDE[mag.lower()]
    if name == "thousand" and frac:
        return int_to_words(round(float(f"{whole.replace(',', '')}.{frac}") * 1000))
    out = _digits_to_words(whole.replace(",", ""))
    if frac:
        out += " point " + _decimal_words(frac)
    return f"{out} {name}"


_ROMAN = r"(?=[MDCLXVI])M{0,3}(?:CM|CD|D?C{0,3})(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})"
_ROMAN_VALS = {"I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000}


def _roman_to_int(r: str) -> int:
    total = 0
    for i, c in enumerate(r):
        v = _ROMAN_VALS[c]
        total += -v if i + 1 < len(r) and _ROMAN_VALS[r[i + 1]] > v else v
    return total


_ROMAN_CARDINAL_RE = re.compile(
    rf"\b(Chapter|Part|Book|Act|Scene|Volume|Vol\.|Section|Phase|Stage|Type|Class|"
    rf"World War|Super Bowl|Episode|Appendix|Table|Figure)\s+({_ROMAN})\b"
)
_ROMAN_ORDINAL_RE = re.compile(
    rf"\b(Henry|Louis|Elizabeth|George|Charles|William|Edward|Richard|James|John|"
    rf"Pope|Napoleon|Philip|Alexander|Catherine|Peter|Ivan|Frederick|Leo|Pius|Gregory|"
    rf"Benedict|Francis|Paul|Clement|Innocent|Victor|Albert|Ramses|Tutankhamun)\s+({_ROMAN})\b"
)


def _roman_cardinal_sub(m: re.Match) -> str:
    return f"{m.group(1)} {int_to_words(_roman_to_int(m.group(2)))}"


def _roman_ordinal_sub(m: re.Match) -> str:
    return f"{m.group(1)} the {ordinal_words(_roman_to_int(m.group(2)))}"


_SYMBOLS: list[tuple[re.Pattern, str]] = [
    (re.compile(r"\s?(?:\u2265|>=)\s?"), " greater than or equal to "),
    (re.compile(r"\s?(?:\u2264|<=)\s?"), " less than or equal to "),
    (re.compile(r"\s?(?:\u2260|!=)\s?"), " is not equal to "),
    (re.compile(r"\s?\u00b1\s?"), " plus or minus "),
    (re.compile(r"\s?\u00f7\s?"), " divided by "),
    (re.compile(r"(?<=\w)\s?(?:\u2192|->|=>)\s?(?=\w)"), " to "),
    (re.compile(r"(?<=\d)\^(?=\d)"), " to the power of "),
    (re.compile(r"(?<=\w) < (?=\w)"), " less than "),
    (re.compile(r"(?<=\w) > (?=\w)"), " greater than "),
    (re.compile(r"(?<=\w)\+(?=[\s,.;:!?)]|$)"), " plus"),
    (re.compile(r"(?<![\w-])--(?![\w-])|\s--\s"), ", "),
]

_RATIO_RE = re.compile(r"(?<![\w:.])(\d{1,2}):(\d{1,2})(?![\w:]|\.\d)")
_PER_RE = re.compile(
    r"(?<=[\w)])/(?=(?:mile|hour|day|week|month|year|second|minute|km|kg|person|hr|min|sec|lb|gallon|liter|unit|user|night)\b)"
)
_NUMERIC_DATE_RE = re.compile(r"(?<![\w/.])(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})(?![\w/])")


def _numeric_date_sub(m: re.Match) -> str:
    a, b, y = int(m.group(1)), int(m.group(2)), m.group(3)
    mo, d = (a, b) if a <= 12 else (b, a)
    if not (1 <= mo <= 12 and 1 <= d <= 31):
        return m.group(0)
    names = list(dict.fromkeys(_MONTHS.values()))
    year = int(y) if len(y) == 4 else 2000 + int(y) if int(y) < 50 else 1900 + int(y)
    return f"{names[mo - 1]} {ordinal_words(d)}, {year_words(year)}"


_SEVEN_DAYS_RE = re.compile(r"(?<![\w/])24/7(?![\w/])")

_PHONE_RE = re.compile(
    r"(?<![\w.-])(?:\+?1[\s.-]?)?(?:\((\d{3})\)|(\d{3}))[\s.-]?(\d{3})[\s.-](\d{4})(?![\w-])"
)
_TOLL_FREE_RE = re.compile(r"(?<![\w.-])1-(8\d\d)-(\d{3})-(\d{4})(?![\w-])")


def _spell_digits(d: str) -> str:
    return " ".join("oh" if c == "0" else _ONES[int(c)] for c in d)


def _phone_sub(m: re.Match) -> str:
    area = m.group(1) or m.group(2)
    return f"{_spell_digits(area)}, {_spell_digits(m.group(3))}, {_spell_digits(m.group(4))}"


def _toll_free_sub(m: re.Match) -> str:
    return f"one {_spell_digits(m.group(1))}, {_spell_digits(m.group(2))}, {_spell_digits(m.group(3))}"


_ZIP_RE = re.compile(r"\b(ZIP(?: code)?|Zip(?: code)?|zip(?: code)?)\s+(\d{5})(?!\d)")
_ROOM_RE = re.compile(
    r"\b(Room|Suite|Apt|Apartment|Unit|Gate|Terminal|Building|Flat)\.?\s+(\d{3,4})(?!\d)"
)


def _room_sub(m: re.Match) -> str:
    n = m.group(2)
    if len(n) == 3:
        say = f"{_spell_digits(n[0])} {_pair(n[1:])}"
    else:
        say = f"{_pair(n[:2])} {_pair(n[2:])}"
    return f"{m.group(1)} {say}"


def _pair(two: str) -> str:
    return f"oh {_ONES[int(two[1])]}" if two[0] == "0" else int_to_words(int(two))


_CITATION_RE = re.compile(r"\s?\[\d+(?:\s?[,\u2013-]\s?\d+)*\]")
_TENS_DECADE_RE = re.compile(r"(?<![\w.])'?([1-9])0s\b")


def _tens_decade_sub(m: re.Match) -> str:
    tens = int_to_words(int(m.group(1)) * 10)
    return tens[:-1] + "ies"


_ERA_RE = re.compile(r"(?<![\w.])(\d{1,4})\s?(AD|BC|CE|BCE)\b")


def _ERA_SUB(m: re.Match) -> str:  # noqa: N802
    n = int(m.group(1))
    said = year_words(n) if n >= 100 and n % 100 else _digits_to_words(m.group(1))
    return f"{said} {' '.join(m.group(2))}"


# "in 1066" is a year; the weak-context rule only trusts 1500-2099, so earlier
# years need clear year context: an era, or end of the clause.
_EARLY_YEAR_RE = re.compile(
    r"\b(in|during|since|before|after|until|by|from|circa|year)\s+(1[0-4]\d{2})"
    r"(?=\s*(?:AD|BC|CE|BCE)\b|\s*[.,;:!?)]|\s*$)"
)
_FY_RE = re.compile(r"\b(FY|Q[1-4]|H[12])\s?(\d{4})\b")


def _fy_sub(m: re.Match) -> str:
    tag = m.group(1)
    head = " ".join(tag) if tag == "FY" else f"{tag[0]} {int_to_words(int(tag[1]))}"
    return f"{head} {year_words(int(m.group(2)))}"


_PREFIX_CURRENCY_RE = re.compile(
    rf"(?<![\w.])(USD|EUR|GBP|Rs\.?|INR|CAD|AUD|JPY|CHF|CNY|RMB|KRW|MXN|NZD|HKD|SGD)\s?({_NUM})(?:\.(\d{{1,2}}))?(?![\d]|[.,]\d)"
)
_PREFIX_CURRENCY_WORDS = {
    "USD": ("dollar", "dollars"),
    "CAD": ("Canadian dollar", "Canadian dollars"),
    "AUD": ("Australian dollar", "Australian dollars"),
    "EUR": ("euro", "euros"),
    "GBP": ("pound", "pounds"),
    "INR": ("rupee", "rupees"),
    "RS": ("rupee", "rupees"),
    "JPY": ("yen", "yen"),
    "CHF": ("Swiss franc", "Swiss francs"),
    "CNY": ("yuan", "yuan"),
    "RMB": ("yuan", "yuan"),
    "KRW": ("won", "won"),
    "MXN": ("Mexican peso", "Mexican pesos"),
    "NZD": ("New Zealand dollar", "New Zealand dollars"),
    "HKD": ("Hong Kong dollar", "Hong Kong dollars"),
    "SGD": ("Singapore dollar", "Singapore dollars"),
}
_NO_MINOR_UNIT = {"JPY", "KRW"}


def _prefix_currency_sub(m: re.Match) -> str:
    code = m.group(1).rstrip(".").upper()
    one, many = _PREFIX_CURRENCY_WORDS[code]
    value = int(m.group(2).replace(",", ""))
    out = (
        f"{_digits_to_words(m.group(2).replace(',', ''))} {one if value == 1 else many}"
    )
    if m.group(3) and int(m.group(3).ljust(2, "0")) > 0 and code not in _NO_MINOR_UNIT:
        cents = int(m.group(3).ljust(2, "0"))
        out += f" and {int_to_words(cents)} cent{'' if cents == 1 else 's'}"
    return out


# Both anchored to a token start: unanchored, a long run like "a.a.a..." made
# every character a match start and the scan quadratic.
_EMAIL_RE = re.compile(r"(?<![\w.+-])([\w.+-]+)@([\w-]+(?:\.[\w-]+)+)\b")
_URL_RE = re.compile(
    r"\bhttps?://(?:www\.)?([^\s/<>()\[\]]+)[^\s<>()\[\]]*?(?=[.,;:!?)\]]*(?:\s|$))"
)
_DOMAIN_RE = re.compile(
    r"(?<![A-Za-z0-9.-])((?:[A-Za-z0-9-]+\.)+(?:com|org|net|io|ai|dev|co|edu|gov|app|me|us|uk|info))(?:/[^\s]*)?\b"
)
_HANDLE_RE = re.compile(r"(?<![\w@.])@(\w{2,})\b")
_HASHTAG_RE = re.compile(r"(?<![\w&#])#([A-Za-z]\w*)\b")


def _dots(host: str) -> str:
    return host.replace(".", " dot ").replace("-", " dash ")


# Expansions that can legitimately end a sentence keep its full stop.
_SENTENCE_FINAL_EXPANSIONS = {
    "Street",
    "Drive",
    "Avenue",
    "Boulevard",
    "Road",
    "Incorporated",
    "Limited",
    "Corporation",
    "Junior",
    "Senior",
}


def _expand(repl: str):
    word = repl.rsplit(" ", 1)[-1]
    if word not in _SENTENCE_FINAL_EXPANSIONS:
        return repl
    return lambda m: m.expand(repl) + _kept_stop(m)


def _email_sub(m: re.Match) -> str:
    return f"{_dots(m.group(1))} at {_dots(m.group(2))}"


_MORE_ABBREVIATIONS: list[tuple[re.Pattern, str]] = [
    # "Main St. It was..." -- a street name ending a sentence, not "Saint It".
    (
        re.compile(
            r"(?<=[A-Za-z\d])\sSt\.(?=\s+(?:It|The|This|That|These|Those|He|She|They|We|I|You"
            r"|There|Then|A|An|In|On|At|But|And|So|My|Our|Its|His|Her|Their)\b)"
        ),
        " Street.",
    ),
    (re.compile(r"\bSt\.(?=\s+[A-Z][a-z])"), "Saint"),
    (re.compile(r"(?<=[\w])\sSt\.(?=\s|,|$)"), " Street"),
    (_DRIVE_RE, r"\1 Drive"),
    (re.compile(r"\bAve\.(?=\s|,|$)"), "Avenue"),
    (re.compile(r"\bBlvd\.(?=\s|,|$)"), "Boulevard"),
    (re.compile(r"\bRd\.(?=\s|,|$)"), "Road"),
    (re.compile(r"\bMt\.(?=\s+[A-Z])"), "Mount"),
    (re.compile(r"\bFt\.(?=\s+[A-Z])"), "Fort"),
    (re.compile(r"\bInc\.(?=\s|,|$)"), "Incorporated"),
    (re.compile(r"\bLtd\.(?=\s|,|$)"), "Limited"),
    (re.compile(r"\bCorp\.(?=\s|,|$)"), "Corporation"),
    (re.compile(r"\bJr\.(?=\s|,|$)"), "Junior"),
    (re.compile(r"\bSr\.(?=\s|,|$)"), "Senior"),
    (re.compile(r"\bPt\.(?=\s*\d)"), "Part"),
    (re.compile(r"\bEq\.(?=\s*[\d(])"), "Equation"),
]


# Pictographic emoji, flags, keycap/ZWJ/variation-selector glue and skin tones.
# espeak reads their Unicode names aloud ("party popper", "waving hand"); a
# narrator skips them.
_EMOJI_RE = re.compile(
    "[\U0001f000-\U0001faff\u2600-\u27bf\u2b50-\u2b55\u231a\u231b\u23e9-\u23fa"
    "\ufe0e\ufe0f\u200d\u20e3\U000e0020-\U000e007f]+"
)

# Initialisms and product names espeak says as a word or with the wrong
# letters. Only entries verified against espeak-ng output are listed.
_TERM_RESPELLINGS = {
    "CLI": "C L I",
    "AWS": "ay W S",
    "IDE": "I D E",
    "UX": "U X",
    "IoT": "I O T",
    "ONNX": "onyx",
    "SaaS": "sass",
    "PaaS": "pass",
}
_TERM_RE = re.compile(r"\b(" + "|".join(_TERM_RESPELLINGS) + r")\b")
# Plural initialisms: espeak drops the "s" of "CPUs" and "IDs".
_PLURAL_INITIALISM_RE = re.compile(
    r"\b(ID|CPU|GPU|PC|TV|DVD|CD|VM|OS|LLM|PDF|SSD|HDD|ATM|CEO|CTO|CFO|VP|KPI|OKR|IP|SDK)s\b"
)

# Heteronyms espeak gets wrong in common, unambiguous contexts. Respellings
# are verified to phonemize as intended (/lɛd/, /ɹɛd/, /ɪkˈskjuːz/).
_LEAD_METAL_RE = re.compile(
    r"\b((?:pencil|graphite|of)\s+)lead\b(?!\s+(?:the|a|an|us|them|to)\b)"
    r"|\blead(?=[\s-]+(?:poisoning|pipes?|paint|acid|bullets?|shot|weights?|free|based)\b)",
    re.IGNORECASE,
)
_EXCUSE_VERB_RE = re.compile(
    r"(?<![Aa]n )(?<![Tt]he )(?<![Nn]o )(?<![Mm]y )(?<![Aa] )\b([Ee])xcuse"
    r"(?=\s+(?:me|us|him|her|them|you|myself|yourself|the|my|our|this|that)\b)"
)
_READ_PAST_RE = re.compile(
    r"\b(I|[Yy]ou|[Hh]e|[Ss]he|[Ww]e|[Tt]hey)\s+read\b"
    r"(?=[^.!?]{0,40}\b(?:yesterday|last\s+(?:night|week|month|year|time)|ago)\b)"
)


def _heteronym_sub(t: str) -> str:
    t = _LEAD_METAL_RE.sub(lambda m: (m.group(1) or "") + "led", t)
    t = _EXCUSE_VERB_RE.sub(lambda m: m.group(1) + "xcuze", t)
    return _READ_PAST_RE.sub(lambda m: f"{m.group(1)} red", t)


def _plural_initialism_sub(m: re.Match) -> str:
    letters = m.group(1)
    return " ".join(letters[:-1]) + " " + letters[-1] + "'s"


_VERSION_RE = re.compile(r"(?<![\w.])(v)?(\d+(?:\.\d+){2,})(?![\w]|\.\d)")
_V_VERSION_RE = re.compile(r"(?<![\w.])v(\d+(?:\.\d+)?)(?![\w]|\.\d)")
_IPV4_RE = re.compile(
    r"(?<![\w.])(?<!version )(?<!Version )(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\w]|\.\d)"
)


def _version_sub(m: re.Match) -> str:
    spoken = " point ".join(_digits_to_words(x) for x in m.group(2).split("."))
    return f"version {spoken}" if m.group(1) else spoken


def _ipv4_sub(m: re.Match) -> str:
    octets = m.groups()
    if any(int(o) > 255 for o in octets):
        return m.group(0)
    return " dot ".join(" ".join(_ONES[int(c)] for c in o) for o in octets)


_DECIMAL_RE = re.compile(r"(?<![\w.,])(-)?(\d+)\.(\d+)(?![\w]|[.,]\d)")


def _decimal_sub(m: re.Match) -> str:
    neg, whole, frac = m.groups()
    return f"{'minus ' if neg else ''}{_digits_to_words(whole)} point {_decimal_words(frac)}"


def normalize_for_speech(text: str, lang: str = "en-us") -> str:
    """Rewrite written-form text into the words a person would actually say.

    Runs to a fixpoint (bounded) so context-sensitive rules that unlock one
    another -- "&" turning into a word that then makes "St." a street -- settle
    deterministically and the function stays idempotent.
    """
    if not text or not lang.lower().startswith("en"):
        return text
    out = text
    for _ in range(3):
        nxt = _normalize_once(out)
        if nxt == out:
            break
        out = nxt
    return out


def _normalize_once(text: str) -> str:

    t = text

    # Noise a narrator would skip, and web identifiers.
    t = _EMOJI_RE.sub(" ", t)
    t = _CITATION_RE.sub("", t)
    t = _EMAIL_RE.sub(_email_sub, t)
    t = _URL_RE.sub(lambda m: _dots(m.group(1)), t)
    t = _DOMAIN_RE.sub(lambda m: _dots(m.group(1)), t)
    t = _HANDLE_RE.sub(r"at \1", t)
    t = _HASHTAG_RE.sub(r"hashtag \1", t)

    t = _AMP_RE.sub(" and ", t)
    t = re.sub(r"[ \t]{2,}", " ", t)

    # Money first: must see "$1,253" before comma-grouping or bare numbers do.
    t = _DOLLAR_PREFIX_RE.sub(_dollar_prefix_sub, t)
    t = _MONEY_RANGE_RE.sub(_money_range_sub, t)
    t = _MONEY_RE.sub(_money_sub, t)
    t = _PREFIX_CURRENCY_RE.sub(_prefix_currency_sub, t)
    t = _CURRENCY_CODE_RE.sub(_code_sub, t)

    # Titles/abbreviations (dropping the period also removes a bogus pause).
    t = _ABBR_TITLE_RE.sub(lambda m: _TITLES[m.group(1)], t)
    for pattern, repl in _ABBREVIATIONS + _MORE_ABBREVIATIONS:
        t = pattern.sub(_expand(repl), t)
    t = _INITIALISM_RE.sub(_initialism_sub, t)
    t = _TERM_RE.sub(lambda m: _TERM_RESPELLINGS[m.group(1)], t)
    t = _PLURAL_INITIALISM_RE.sub(_plural_initialism_sub, t)
    t = _heteronym_sub(t)

    # Phone numbers, ids and identifiers before generic number handling.
    t = _TOLL_FREE_RE.sub(_toll_free_sub, t)
    t = _PHONE_RE.sub(_phone_sub, t)
    t = _ZIP_RE.sub(lambda m: f"{m.group(1)} {_spell_digits(m.group(2))}", t)
    t = _ROOM_RE.sub(_room_sub, t)
    t = _SEVEN_DAYS_RE.sub("twenty-four seven", t)

    # Dates and times.
    t = _NUMERIC_DATE_RE.sub(_numeric_date_sub, t)
    t = _ISO_DATE_RE.sub(_iso_sub, t)
    t = _DATE_RE.sub(_date_sub, t)
    t = _MONTH_YEAR_RE.sub(_month_year_sub, t)
    t = _DAY_RANGE_RE.sub(_DAY_RANGE_SUB, t)
    t = _TIME_RANGE_RE.sub(_time_range_sub, t)
    t = _TIME_RE.sub(_time_sub, t)
    t = _AMPM_RE.sub(_ampm_sub, t)
    t = _FY_RE.sub(_fy_sub, t)
    t = _DECADE_RE.sub(_decade_sub, t)
    t = _TENS_DECADE_RE.sub(_tens_decade_sub, t)
    t = _ERA_RE.sub(_ERA_SUB, t)
    t = _EARLY_YEAR_RE.sub(lambda m: f"{m.group(1)} {year_words(int(m.group(2)))}", t)
    t = _ROMAN_ORDINAL_RE.sub(_roman_ordinal_sub, t)
    t = _ROMAN_CARDINAL_RE.sub(_roman_cardinal_sub, t)

    # Ranges before years/numbers so "1999-2001" and "pp. 12-15" read as a pair.
    t = _RANGE_RE.sub(_range_sub, t)

    # Quantities.
    t = _PERCENT_RE.sub(_percent_sub, t)
    t = _FEET_INCH_RE.sub(
        lambda m: (
            f"{int_to_words(int(m.group(1)))} foot {int_to_words(int(m.group(2)))}"
        ),
        t,
    )
    t = _FEET_ONLY_RE.sub(lambda m: f"{int_to_words(int(m.group(1)))} feet", t)
    t = _DIMENSION_RE.sub(
        lambda m: (
            f"{m.group(1)}{(' ' + m.group(2)) if m.group(2) else ''} by {m.group(3)}{m.group(4) or ''}"
        ),
        t,
    )
    t = _UNIT_RE.sub(_unit_sub, t)
    t = _SUFFIX_MAG_RE.sub(_suffix_mag_sub, t)
    t = _DEGREE_RE.sub(_degree_sub, t)
    t = _ORDINAL_RE.sub(_ordinal_sub, t)
    t = _FRACTION_RE.sub(_fraction_sub, t)
    t = _RATIO_RE.sub(
        lambda m: f"{int_to_words(int(m.group(1)))} to {int_to_words(int(m.group(2)))}",
        t,
    )
    t = _TIMES_RE.sub(_times_sub, t)
    t = _NUMBER_SIGN_RE.sub(lambda m: f"number {_digits_to_words(m.group(1))}", t)
    t = _YEAR_STRONG_RE.sub(_year_ctx_sub, t)
    t = _YEAR_WEAK_RE.sub(_year_ctx_sub, t)
    t = _GROUPED_RE.sub(_grouped_sub, t)
    t = _IPV4_RE.sub(_ipv4_sub, t)
    t = _VERSION_RE.sub(_version_sub, t)
    t = _V_VERSION_RE.sub(
        lambda m: "version "
        + " point ".join(_digits_to_words(x) for x in m.group(1).split(".")),
        t,
    )
    t = _DECIMAL_RE.sub(_decimal_sub, t)

    # Symbols.
    t = re.sub(
        r"(?<![\w.])(\d{1,3})\s?\u00a2",
        lambda m: (
            f"{int_to_words(int(m.group(1)))} cent{'' if m.group(1) == '1' else 's'}"
        ),
        t,
    )
    for pattern, repl in _SYMBOLS:
        t = pattern.sub(repl, t)
    t = _PER_RE.sub(" per ", t)
    t = _PLUS_RE.sub(" plus ", t)
    t = _EQ_RE.sub(" equals ", t)
    t = _APPROX_RE.sub("about ", t)
    t = _MULT_RE.sub(" times ", t)
    t = _SLASH_WORDS_RE.sub(_slash_sub, t)
    t = _DASHES_RE.sub(", ", t)

    t = re.sub(r",(?:\s*,)+", ",", t)
    t = re.sub(r"\s+([,;.!?])", r"\1", t)
    return re.sub(r"[ \t]{2,}", " ", t).strip()


_RESIDUAL_RE = re.compile(r"\S*(?:\d|[$%&@#^~<>=+*/\\|\u00b0\u00d7\u00f7\u2192])\S*")


def find_unspoken(text: str) -> list[str]:
    """Tokens that still contain digits or symbols after normalization.

    Not every hit is a bug (a version tag or a part number may be fine for
    espeak), but this is the worklist: anything here is something the engine
    will have to guess at. Used by scripts/tts_text_audit.py and the corpus
    tests to keep the unknown unknowns visible.
    """
    return _RESIDUAL_RE.findall(normalize_for_speech(text))
