"""Human-fidelity regression corpus for spoken-form normalization.

Every expectation is what an articulate narrator would actually say. Cases are
grouped by the daily-use scenario they protect; a failure here is a speech bug,
not a style nit. Rules that espeak-ng already gets right (acronyms like "API",
heteronyms like "have read") are deliberately not rewritten and are covered by
the phonemizer, not this table.
"""

import random
import re

import pytest

from app.services.speech_normalizer import find_unspoken
from app.services.speech_normalizer import normalize_for_speech as n
from app.services.speech_segments import split_segments

CURRENCY = [
    ("$1,253.50", "one thousand two hundred fifty-three dollars and fifty cents"),
    (
        "It costs $1,253.50 today.",
        "It costs one thousand two hundred fifty-three dollars and fifty cents today.",
    ),
    ("$1", "one dollar"),
    ("$0.01", "one cent"),
    ("$0.99", "ninety-nine cents"),
    ("$5.00", "five dollars"),
    ("$100.5", "one hundred dollars and fifty cents"),
    ("$0.002 per call", "zero point zero zero two dollars per call"),
    ("$1.005", "one point zero zero five dollars"),
    ("£20", "twenty pounds"),
    ("£1", "one pound"),
    ("£3.50", "three pounds and fifty pence"),
    ("€15.99", "fifteen euros and ninety-nine cents"),
    ("€1", "one euro"),
    ("¥500", "five hundred yen"),
    ("¥1,000,000", "one million yen"),
    ("₹2,000", "two thousand rupees"),
    ("₹1", "one rupee"),
    ("₩5,000", "five thousand won"),
    ("₽100", "one hundred rubles"),
    ("₪50", "fifty shekels"),
    ("CAD $50", "fifty Canadian dollars"),
    ("C$1.50", "one Canadian dollar and fifty cents"),
    ("US$5", "five dollars"),
    ("A$20M", "twenty million Australian dollars"),
    ("HK$100", "one hundred Hong Kong dollars"),
    ("$10M raised", "ten million dollars raised"),
    ("$2.5B deal", "two point five billion dollars deal"),
    ("$5M", "five million dollars"),
    ("$3bn", "three billion dollars"),
    ("$100k salary", "one hundred thousand dollars salary"),
    ("$1.5 million", "one point five million dollars"),
    ("$3 billion", "three billion dollars"),
    ("$10-$20 each", "ten to twenty dollars each"),
    ("$10–20 each", "ten to twenty dollars each"),
    ("$10 - $20", "ten to twenty dollars"),
    ("$10M-$20M", "ten to twenty million dollars"),
    ("$5.50-$7", "five dollars and fifty cents to seven dollars"),
    ("£5-£10", "five to ten pounds"),
    ("-$45.00", "negative forty-five dollars"),
    ("Balance: -$45.00", "Balance: negative forty-five dollars"),
    ("($5)", "(five dollars)"),
    ("50¢", "fifty cents"),
    ("1¢", "one cent"),
    ("USD 20", "twenty dollars"),
    ("20 USD", "twenty dollars"),
    ("100 EUR", "one hundred euros"),
    ("GBP 1", "one pound"),
    ("GBP 5.50", "five pounds and fifty pence"),
    ("GBP 1.01", "one pound and one penny"),
    ("EUR 5.50", "five euros and fifty cents"),
    ("INR 1,000", "one thousand rupees"),
    ("INR 5.50", "five rupees and fifty paise"),
    ("Rs. 1.01", "one rupee and one paisa"),
    ("Rs. 500", "five hundred rupees"),
    ("JPY 500", "five hundred yen"),
    ("500 JPY", "five hundred yen"),
    ("100 CHF", "one hundred Swiss francs"),
    ("CHF 1", "one Swiss franc"),
    ("CNY 88", "eighty-eight yuan"),
]

NUMBERS_AND_DATES = [
    ("May 2", "May second"),
    ("on May 2, 2024", "on May second, twenty twenty-four"),
    ("Jan. 5th", "January fifth"),
    ("January 2024", "January twenty twenty-four"),
    ("Dec 31, 1999", "December thirty-first, nineteen ninety-nine"),
    ("2024-03-15", "March fifteenth, twenty twenty-four"),
    ("03/15/2024", "March fifteenth, twenty twenty-four"),
    ("in 1998", "in nineteen ninety-eight"),
    ("in 2000", "in two thousand"),
    ("in 2005", "in two thousand five"),
    ("in 2024", "in twenty twenty-four"),
    ("since 1900", "since nineteen hundred"),
    ("in 1066", "in ten sixty-six"),
    ("during 1215.", "during twelve fifteen."),
    ("1066 AD", "ten sixty-six A D"),
    ("476 AD", "four seventy-six A D"),
    ("500 BC", "five hundred B C"),
    ("1,998 users", "one thousand nine hundred ninety-eight users"),
    ("1999-2001", "nineteen ninety-nine to two thousand one"),
    ("the 1990s", "the nineteen nineties"),
    ("the '90s", "the nineties"),
    ("Q3 2024", "Q three twenty twenty-four"),
    ("FY2025", "F Y twenty twenty-five"),
    ("1st", "first"),
    ("2nd", "second"),
    ("3rd", "third"),
    ("11th", "eleventh"),
    ("12th", "twelfth"),
    ("21st", "twenty-first"),
    ("101st", "one hundred first"),
    ("Henry VIII", "Henry the eighth"),
    ("World War II", "World War two"),
    ("Chapter IV", "Chapter four"),
    ("Type C hepatitis, Class D and Part L", "Type C hepatitis, Class D and Part L"),
    ("Type I and Type V", "Type one and Type five"),
    ("#1 hit", "number one hit"),
    ("No. 5", "Number 5"),
    ("10%", "ten percent"),
    ("10.5%", "ten point five percent"),
    ("-10%", "minus ten percent"),
    ("98.6", "ninety-eight point six"),
    ("-3.5", "minus three point five"),
    (
        "Item 1,234,567.89",
        "Item one million two hundred thirty-four thousand five hundred sixty-seven point eight nine",
    ),
    ("100k users", "one hundred thousand users"),
    ("1.5k", "one thousand five hundred"),
    ("Pages 100-200", "Pages one hundred to two hundred"),
    ("ages 5-10", "ages five to ten"),
    ("score 3-2", "score three to two"),
]

TECHNICAL = [
    ("v2.4.1", "version two point four point one"),
    ("v2.4", "version two point four"),
    ("version 2.4", "version two point four"),
    ("version 1.2.3.4", "version one point two point three point four"),
    ("192.168.1.1", "one nine two dot one six eight dot one dot one"),
    ("ping 10.0.0.1 now", "ping one zero dot zero dot zero dot one now"),
    ("999.1.1.1", "nine hundred ninety-nine point one point one point one"),
    ("See https://www.nytimes.com/2024/01/01/foo?x=1 now.", "See nytimes dot com now."),
    ("Visit nytimes.com.", "Visit nytimes dot com."),
    ("mail a@b.com", "mail a at b dot com"),
    ("As shown [1] and [12-15].", "As shown and."),
    ("the CLI", "the C L I"),
    ("on AWS", "on ay W S"),
    ("an IDE", "an I D E"),
    ("good UX", "good U X"),
    ("IoT devices", "I O T devices"),
    ("ONNX model", "onyx model"),
    ("a SaaS app", "a sass app"),
    ("two IDs", "two I D's"),
    ("four CPUs", "four C P U's"),
    ("many PDFs", "many P D F's"),
    ("API", "API"),
    ("JSON", "JSON"),
    ("x = y + 1", "x equals y plus 1"),
    ("a != b", "a is not equal to b"),
    ("x >= 3", "x greater than or equal to 3"),
    ("24/7", "twenty-four seven"),
]

MATH_AND_UNITS = [
    ("1/2 cup", "one half cup"),
    ("1/3", "one third"),
    ("2/3", "two thirds"),
    ("3/4 inch", "three quarters inch"),
    ("2/5 of people", "two fifths of people"),
    ("7/8 inch", "seven eighths inch"),
    ("5/8", "five eighths"),
    ("1/16", "one sixteenth"),
    ("3/16 inch", "three sixteenths inch"),
    ("1/5 of", "one fifth of"),
    ("4/5 stars", "four out of five stars"),
    ("3/10", "three out of ten"),
    ("9/11", "9/11"),
    ("72°F", "seventy-two degrees Fahrenheit"),
    ("-5°C", "minus five degrees Celsius"),
    ("1°", "one degree"),
    ("120km/h", "one hundred twenty kilometers per hour"),
    ("120 km/h", "one hundred twenty kilometers per hour"),
    ("10 mph", "ten miles per hour"),
    ("5 kg", "five kilograms"),
    ("1 kg", "one kilogram"),
    ("8 GB", "eight gigabytes"),
    ("500 MB", "five hundred megabytes"),
    ("40 mins", "forty minutes"),
    ("2 hrs", "two hours"),
    ("6 ft", "six feet"),
    ("5'10\"", "five foot ten"),
    ("16:9 ratio", "sixteen to nine ratio"),
    ("2x faster", "two times faster"),
    ("1.5x", "one point five times"),
]

TIME = [
    ("10:30", "ten thirty"),
    ("3:30pm", "three thirty P M"),
    ("3:30 PM", "three thirty P M"),
    ("at 5pm", "at five P M"),
    ("11:59 p.m.", "eleven fifty-nine P M."),
    ("12:00", "twelve o'clock"),
    ("Mon-Fri 9am-5pm", "Monday to Friday nine A M to five P M"),
    ("1:23:45", "one hour, twenty-three minutes, forty-five seconds"),
    ("0:05:00", "five minutes"),
    ("2:00:30", "two hours, thirty seconds"),
    ("10:15:30 AM", "ten fifteen and thirty seconds A M"),
    ("10:15:00 AM", "ten fifteen A M"),
    ("10:00:01 PM", "ten and one second P M"),
    (
        "It starts at 10:15:30 a.m. today.",
        "It starts at ten fifteen and thirty seconds A M today.",
    ),
    ("It was 3 a.m. The dog barked.", "It was three A M. The dog barked."),
    ("Meet at 5 p.m. tomorrow.", "Meet at five P M tomorrow."),
]

ABBREVIATIONS = [
    ("St. Jude", "Saint Jude"),
    ("visit St. Louis", "visit Saint Louis"),
    ("5th St.", "fifth Street."),
    ("on Main St. today", "on Main Street today"),
    ("on Main St. It is nice.", "on Main Street. It is nice."),
    ("Dr. Smith", "Doctor Smith"),
    ("Call Dr. Who", "Call Doctor Who"),
    ("123 Lake Dr.", "123 Lake Drive."),
    ("Lake Dr., Austin", "Lake Drive, Austin"),
    ("Mr. and Mrs. Smith", "Mister and Missus Smith"),
    ("Dr. and Mrs. Lee", "Doctor and Missus Lee"),
    ("King Jr. He spoke.", "King Junior. He spoke."),
    ("King Jr., the leader", "King Junior, the leader"),
    ("Apple Inc. announced", "Apple Incorporated announced"),
    ("Apple Inc.", "Apple Incorporated."),
    ("She said no. Then left.", "She said no. Then left."),
    ("cats vs. dogs", "cats versus dogs"),
    ("apples, etc.", "apples, et cetera."),
    ("e.g. this", "for example, this"),
    ("i.e. that", "that is, that"),
    ("pp. 12-14", "pages twelve to fourteen"),
    ("p. 7", "page 7"),
    ("Fig. 3", "Figure 3"),
    ("Vol. 2", "Volume 2"),
    ("U.S.A.", "U S A"),
    ("Ph.D.", "P H D"),
    ("A & B", "A and B"),
    ("AT&T", "AT and T"),
]

HETERONYMS = [
    ("pencil lead", "pencil led"),
    ("made of lead.", "made of led."),
    ("lead poisoning", "led poisoning"),
    ("lead-free paint", "led-free paint"),
    ("lead the team", "lead the team"),
    ("the lead singer", "the lead singer"),
    ("Please excuse me.", "Please excuze me."),
    ("Excuse the mess.", "Excuze the mess."),
    ("a valid excuse", "a valid excuse"),
    ("an excuse for me", "an excuse for me"),
    ("no excuse", "no excuse"),
    ("I read it yesterday.", "I red it yesterday."),
    ("She read the report last week.", "She red the report last week."),
    ("I read books.", "I read books."),
    ("I like to read.", "I like to read."),
]

EMOJI = [
    ("Great job 🎉 see you 👋!", "Great job see you!"),
    ("👍🏽 ok", "ok"),
    ("🇺🇸 flag", "flag"),
    ("Done ✅", "Done"),
    ("family 👨‍👩‍👧 trip", "family trip"),
    ("1️⃣ first", "1 first"),
]

CORPUS = (
    CURRENCY
    + NUMBERS_AND_DATES
    + TECHNICAL
    + MATH_AND_UNITS
    + TIME
    + ABBREVIATIONS
    + HETERONYMS
    + EMOJI
)


@pytest.mark.parametrize(("raw", "spoken"), CORPUS)
def test_spoken_form(raw, spoken):
    assert n(raw) == spoken


@pytest.mark.parametrize(("raw", "spoken"), CORPUS)
def test_spoken_form_is_idempotent(raw, spoken):
    assert n(n(raw)) == n(raw)


def test_corpus_is_large_enough_to_guard_the_release():
    assert len(CORPUS) >= 150


# --- sentence segmentation: a period after an abbreviation is not a stop ---


def _spoken_segments(text: str) -> list[str]:
    return [n(s) for s in split_segments(text, ramp=False)]


@pytest.mark.parametrize(
    ("raw", "segments"),
    [
        (
            "See Fig. 3 and Eq. 2 for details.",
            ["See Figure 3 and Equation 2 for details."],
        ),
        ("Read pp. 12-14 tonight.", ["Read pages twelve to fourteen tonight."]),
        ("Vol. 3 is out.", ["Volume 3 is out."]),
        ("It was No. 5 on the list.", ["It was Number 5 on the list."]),
        ("Check sec. 4 first.", ["Check section 4 first."]),
        ("Meet at 5 p.m. tomorrow.", ["Meet at five P M tomorrow."]),
        ("Apple Inc. announced it.", ["Apple Incorporated announced it."]),
        ("Martin Luther King Jr. spoke.", ["Martin Luther King Junior spoke."]),
        ("It was 3 a.m. The dog barked.", ["It was three A M.", "The dog barked."]),
        (
            "1. Preheat the oven. 2. Mix the flour.",
            ["1. Preheat the oven.", "2. Mix the flour."],
        ),
        (
            "He was born in 1990. 2001 was hard.",
            ["He was born in nineteen ninety.", "2001 was hard."],
        ),
        ("Wait... what happened?", ["Wait...", "what happened?"]),
    ],
)
def test_abbreviation_periods_do_not_split_sentences(raw, segments):
    assert _spoken_segments(raw) == segments


# --- property checks over random everyday text ---

_ATOMS = [
    "$10-$20",
    "₹2,000",
    "CAD $50",
    "$0.002",
    "192.168.1.1",
    "v2.4.1",
    "1:23:45",
    "2/5",
    "4/5",
    "Lake Dr.",
    "CPUs",
    "🎉",
    "👍🏽",
    "Fig.",
    "3",
    "p.m.",
    "Jr.",
    "excuse",
    "me",
    "lead",
    "pencil",
    "read",
    "yesterday",
    "the",
    "and",
    "Smith",
    "1066",
    "in",
    "St.",
    "Main",
    "It",
    "AWS",
    "$5.50",
    "-",
    "to",
    "€1.234,56",
]


def test_fuzz_new_rules_are_idempotent_and_keep_words():
    rng = random.Random(2026)
    for _ in range(3000):
        text = " ".join(rng.choice(_ATOMS) for _ in range(rng.randint(1, 10)))
        once = n(text)
        assert n(once) == once, (text, once)
        for word in re.findall(r"\b(?:Smith|Main|yesterday|pencil)\b", text):
            assert word in once, (text, once)


def test_no_residual_symbols_in_everyday_text():
    text = (
        "On May 2, 2024 at 3:30pm, Dr. Smith paid $1,253.50 (about ₹1,04,000) "
        "for 2/5 of the 8 GB plan at 123 Lake Dr. 🎉"
    )
    leftovers = [
        tok for tok in find_unspoken(text) if not re.fullmatch(r"\(?[\d,]+\)?", tok)
    ]
    assert leftovers == []


@pytest.mark.parametrize(
    ("raw", "spoken"),
    [
        ("₹1,04,000", "one hundred four thousand rupees"),
        (
            "₹12,34,567",
            "one million two hundred thirty-four thousand five hundred sixty-seven rupees",
        ),
        ("₹1,00,00,000", "ten million rupees"),
    ],
)
def test_indian_digit_grouping(raw, spoken):
    assert n(raw) == spoken


@pytest.mark.parametrize("unit", ["1-", "a.", "x@", "1,", "$1-"])
def test_pathological_runs_normalize_in_linear_time(unit):
    import time

    text = unit * 8000
    started = time.perf_counter()
    n(text)
    assert time.perf_counter() - started < 0.5
