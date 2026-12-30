import pytest

from app.services.speech_normalizer import normalize_for_speech as n


@pytest.mark.parametrize(
    ("raw", "spoken"),
    [
        (
            "It cost $1,253 today.",
            "It cost one thousand two hundred fifty-three dollars today.",
        ),
        ("$1,253.50", "one thousand two hundred fifty-three dollars and fifty cents"),
        ("$0.99", "ninety-nine cents"),
        ("$5M", "five million dollars"),
        ("$2.5 million", "two point five million dollars"),
        ("€1", "one euro"),
        ("In 1999", "In nineteen ninety-nine"),
        ("Born 1985", "Born nineteen eighty-five"),
        ("1253 dogs", "1253 dogs"),
        ("the 21st", "the twenty-first"),
        ("the 1990s", "the nineteen nineties"),
        ("Dr. Smith met Mr. Lee", "Doctor Smith met Mister Lee"),
        ("at 3:30pm", "at three thirty P M"),
        ("at 3:05 p.m.", "at three oh five P M."),
        ("at 15:45", "at fifteen forty-five"),
        ("Jan. 5, 2024", "January fifth, twenty twenty-four"),
        ("5 km/h", "five kilometers per hour"),
        ("1 kg", "one kilogram"),
        ("72°F", "seventy-two degrees Fahrenheit"),
        ("3x faster", "three times faster"),
        ("1/2 cup", "one half cup"),
        ("scored 3-2", "scored three to two"),
        ("pp. 12-15", "pages twelve to fifteen"),
        ("call 555-1234", "call 555-1234"),
        ("1,253,000 users", "one million two hundred fifty-three thousand users"),
        ("12.5%", "twelve point five percent"),
        ("R&D", "R and D"),
        ("e.g. this", "for example, this"),
        ("version 1.2.3", "version one point two point three"),
        ("the U.S. plan", "the U S plan"),
    ],
)
def test_written_forms_become_spoken_forms(raw, spoken):
    assert n(raw) == spoken


def test_idempotent():
    s = "Dr. Smith paid $1,253.50 on Jan. 5, 2024 at 3:30pm for 5 km/h of 20% fun."
    assert n(n(s)) == n(s)


def test_non_english_untouched():
    assert n("Cuesta $1,253", "fr-fr") == "Cuesta $1,253"
    assert n("", "en-us") == ""


@pytest.mark.parametrize(
    ("raw", "spoken"),
    [
        ("Email john.doe@example.com", "Email john dot doe at example dot com"),
        (
            "Visit https://www.nytimes.com/2024/01/story today",
            "Visit nytimes dot com today",
        ),
        ("Follow @elonmusk and #AI", "Follow at elonmusk and hashtag AI"),
        (
            "up 15% from $1.05B",
            "up fifteen percent from one point zero five billion dollars",
        ),
        ("1.5M users", "one point five million users"),
        ("3.5k stars", "three thousand five hundred stars"),
        ("Open 9-5, Mon-Fri", "Open nine to five, Monday to Friday"),
        ("9am-5pm", "nine A M to five P M"),
        ("He is 5'10\" tall", "He is five foot ten tall"),
        ("12ft x 10ft", "twelve feet by ten feet"),
        ("Chapter IV", "Chapter four"),
        ("Henry VIII", "Henry the eighth"),
        ("Pope Leo XIV spoke.", "Pope Leo the fourteenth spoke."),
        ("John Lennon and Louis Vuitton sang.", "John Lennon and Louis Vuitton sang."),
        (
            "Chapter Index, Table Mix, Part Ivory",
            "Chapter Index, Table Mix, Part Ivory",
        ),
        ("World War II", "World War two"),
        ("x >= 5", "x greater than or equal to 5"),
        ("2^10", "2 to the power of 10"),
        ("ratio 3:1", "ratio three to one"),
        ("pace 7:30/mile", "pace seven thirty per mile"),
        (
            "Call (555) 123-4567",
            "Call five five five, one two three, four five six seven",
        ),
        ("ZIP 94107", "ZIP nine four one oh seven"),
        ("Room 101", "Room one oh one"),
        ("Rs. 500", "five hundred rupees"),
        ("99¢", "ninety-nine cents"),
        ("24/7 service", "twenty-four seven service"),
        ("on 10/12/2024", "on October twelfth, twenty twenty-four"),
        ("5th St. and Main St.", "fifth Street and Main Street."),
        ("St. Louis", "Saint Louis"),
        ("Mt. Everest", "Mount Everest"),
        ("Jones Jr. and Lee", "Jones Junior and Lee"),
        ("see [1], [2-4] here", "see, here"),
        ("in 1066", "in ten sixty-six"),
        ("The year 1066", "The year ten sixty-six"),
        ("the '90s and the 80s", "the nineties and the eighties"),
        ("Q3 2024", "Q three twenty twenty-four"),
        ("3.14159", "three point one four one five nine"),
        ("Python v3.1.4", "Python version three point one point four"),
        ("100,000+", "one hundred thousand plus"),
        ("A -- B", "A, B"),
        ("Washington, D.C. now", "Washington, D C now"),
    ],
)
def test_edge_case_corpus(raw, spoken):
    assert n(raw) == spoken


def test_fuzz_never_crashes_loses_words_or_breaks_idempotence():
    import random
    import re

    rng = random.Random(1234)
    atoms = [
        "$1,253",
        "3:30pm",
        "Dr.",
        "St.",
        "1999",
        "12-15",
        "5'10\"",
        "IV",
        "#7",
        "@me",
        "x.com",
        "50%",
        "1/2",
        "e.g.",
        "U.S.",
        "1,2,3",
        "3.14",
        "-5",
        "--",
        "&",
        "...",
        "hello",
        "world",
        "The",
        "of",
        "(a)",
        "[1]",
        "10K",
        "0",
        "00",
        "9999999999999999999999",
    ]
    for _ in range(3000):
        text = " ".join(rng.choice(atoms) for _ in range(rng.randint(1, 12)))
        once = n(text)
        assert once == n(once), (text, once)
        for word in re.findall(r"[a-z]{4,}", text):
            assert word in once.lower(), (text, once)


@pytest.mark.parametrize(
    ("text", "spoken"),
    [
        ("A $50 fee applies.", "A fifty dollars fee applies."),
        ("Vitamin C $5 off", "Vitamin C five dollars off"),
        ("A$50", "fifty Australian dollars"),
        ("US $50", "fifty dollars"),
        ("50.25 CAD", "fifty Canadian dollars and twenty-five cents"),
        ("50.25 AUD", "fifty Australian dollars and twenty-five cents"),
        ("50.5 CHF", "fifty Swiss francs and fifty cents"),
        ("1.00 CNY", "one yuan"),
    ],
)
def test_currency_keeps_the_article_and_the_minor_unit(text, spoken):
    assert n(text) == spoken
