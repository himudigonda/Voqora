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
        ("at 3:05 p.m.", "at three oh five P M"),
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
        ("version 1.2.3", "version 1.2.3"),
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
