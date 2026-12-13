import argparse
import concurrent.futures
import statistics
import time

import onnxruntime as ort

from app.services.speech_normalizer import normalize_for_speech
from app.services.supertonic_engine import SupertonicEngine
from app.services.tts import TTSEngine
from benchmarks.engine_bench import RATE, SENTENCES

FIRST_CHUNK = "Voqora reads anything on your Mac aloud"


def options(threads: int, spin: str) -> ort.SessionOptions:
    chosen = ort.SessionOptions()
    chosen.intra_op_num_threads = threads
    chosen.add_session_config_entry(
        "session.intra_op.allow_spinning", "0" if spin == "off" else "1"
    )
    if spin == "run":
        chosen.add_session_config_entry("session.force_spinning_stop", "1")
    return chosen


def rebuild(session: ort.InferenceSession, threads: int, spin: str):
    return ort.InferenceSession(
        session._model_path,
        options(threads, spin),
        providers=["CPUExecutionProvider"],
    )


def kokoro():
    TTSEngine.initialize()
    model = TTSEngine._model

    def configure(threads: int, spin: str) -> None:
        model.sess = rebuild(model.sess, threads, spin)

    def prepare(text: str) -> str:
        return model.tokenizer.phonemize(normalize_for_speech(text, "en-us"), "en-us")

    def speak(phonemes: str) -> float:
        audio, _ = model.create(phonemes, "af_bella", 1.0, "en-us", is_phonemes=True)
        return len(audio) / RATE

    return configure, prepare, speak


def supertonic():
    SupertonicEngine.initialize()
    model = SupertonicEngine._model
    style = model.get_voice_style("F1")
    names = ("dp_ort", "text_enc_ort", "vector_est_ort", "vocoder_ort")

    def configure(threads: int, spin: str) -> None:
        for name in names:
            setattr(
                model.model, name, rebuild(getattr(model.model, name), threads, spin)
            )

    def speak(text: str) -> float:
        wav, _ = model.synthesize(text, style, speed=1.0, lang="en")
        return wav.shape[-1] / model.sample_rate

    return configure, lambda text: normalize_for_speech(text, "en"), speak


ENGINES = {"kokoro": kokoro, "supertonic": supertonic}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", choices=ENGINES, default="kokoro")
    parser.add_argument("--threads", type=int, nargs="+", default=[1, 2, 4, 6, 8])
    parser.add_argument("--workers", type=int, nargs="+", default=[1, 2, 4, 6])
    parser.add_argument("--spin", nargs="+", default=["off", "run"])
    arguments = parser.parse_args()
    configure, prepare, speak = ENGINES[arguments.engine]()
    first = prepare(FIRST_CHUNK)
    sentences = [prepare(text) for text in SENTENCES * 3]
    print("engine threads spin workers first_chunk_s x_realtime")
    for spin in arguments.spin:
        for threads in arguments.threads:
            configure(threads, spin)
            speak(first)
            times = []
            for _ in range(5):
                started = time.perf_counter()
                speak(first)
                times.append(time.perf_counter() - started)
            for workers in arguments.workers:
                started = time.perf_counter()
                with concurrent.futures.ThreadPoolExecutor(workers) as pool:
                    seconds = sum(pool.map(speak, sentences))
                speed = seconds / (time.perf_counter() - started)
                print(
                    f"{arguments.engine} {threads} {spin} {workers} "
                    f"{statistics.median(times):.3f} {speed:.2f}",
                    flush=True,
                )


if __name__ == "__main__":
    main()
