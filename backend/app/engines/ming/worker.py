import argparse
import base64
import json
import os
import queue
import sys
import threading
import time

PARENT = os.getppid()
PROTOCOL = os.fdopen(os.dup(1), "w", buffering=1, encoding="utf-8")
os.dup2(2, 1)
sys.stdout = sys.stderr

os.environ["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
os.environ["TQDM_DISABLE"] = "1"
os.environ["LOGURU_AUTOINIT"] = "False"

DEFAULT_SEED = 1234
MAX_DECODE_STEPS = 250
STEP_SECONDS = 0.08
FIRST_CHUNK_STEPS = 5
CHUNK_STEPS = 8
WARMUP_TEXT = "Hello."
WARMUP_LANGUAGE = "en"
MODEL_TYPE = "dense"
MODEL_RATE = 44100
SPEAKER_RATE = 16000
MAX_FRAGMENT_LENGTH = 50
SILENCE_FRAME_SECONDS = 0.1
SILENCE_THRESHOLD = 1e-3
SILENCE_TAIL_SECONDS = 0.3
REFERENCE_FRAME_SECONDS = 0.02
REFERENCE_MARGIN_SECONDS = 0.05
REFERENCE_SILENCE_RATIO = 0.1
PARENT_POLL_SECONDS = 2.0


class Cancelled(Exception):
    pass


def exit_with_parent(parent):
    """The backend can be killed while a load or a decode ignores stdin."""
    while os.getppid() == parent:
        time.sleep(PARENT_POLL_SECONDS)
    os._exit(0)


def parse_arguments():
    parser = argparse.ArgumentParser()
    parser.add_argument("--code", required=True)
    parser.add_argument("--model", required=True)
    return parser.parse_args()


def cast_inputs_to_parameter_dtype(module, args):
    dtype = next(module.parameters()).dtype
    return tuple(
        (
            arg.to(dtype)
            if hasattr(arg, "is_floating_point") and arg.is_floating_point()
            else arg
        )
        for arg in args
    )


def trim_trailing_silence(audio, sample_rate):
    import numpy as np

    frame = int(sample_rate * SILENCE_FRAME_SECONDS)
    tail = int(sample_rate * SILENCE_TAIL_SECONDS)
    count = len(audio) // frame
    levels = np.abs(audio[: count * frame]).reshape(count, frame).mean(axis=1)
    audible = np.flatnonzero(levels > SILENCE_THRESHOLD)
    if not audible.size:
        return audio[:tail]
    return audio[: (int(audible[-1]) + 1) * frame + tail]


def trim_reference(samples, sample_rate):
    """Drop silence around a recording: Ming continues a reference that ends in
    silence with more silence instead of speech."""
    import numpy as np

    frame = int(sample_rate * REFERENCE_FRAME_SECONDS)
    margin = int(sample_rate * REFERENCE_MARGIN_SECONDS)
    count = len(samples) // frame
    if not count:
        return samples
    levels = np.sqrt((samples[: count * frame].reshape(count, frame) ** 2).mean(axis=1))
    spoken = np.flatnonzero(
        levels > REFERENCE_SILENCE_RATIO * np.percentile(levels, 95)
    )
    if not spoken.size:
        return samples
    start = int(spoken[0]) * frame - margin
    end = (int(spoken[-1]) + 1) * frame + margin
    return samples[max(0, start) : end]


class Tokenizer:
    def __init__(self, path):
        from tokenizers import Tokenizer as FastTokenizer

        self._tokenizer = FastTokenizer.from_file(path)

    def encode(self, value, add_special_tokens=False):
        return self._tokenizer.encode(value, add_special_tokens=add_special_tokens).ids

    def convert_tokens_to_ids(self, token):
        return self._tokenizer.token_to_id(token)


class MlxSpeaker:
    """Runs the speech loop on MLX and decodes audio while it is generated."""

    streams = True

    def __init__(self, code_dir, model_dir):
        from mlx_ming import MingModel

        sys.path.insert(0, code_dir)
        import prompt_contract

        self._model_dir = model_dir
        self._model = MingModel(model_dir)
        self._tokenizer = Tokenizer(os.path.join(model_dir, "tokenizer.json"))
        prompt_contract.validate_tokenizer(self._tokenizer, MODEL_TYPE)
        self._references = {}

    def prepare_reference(self, path):
        import soundfile

        modified = os.stat(path).st_mtime_ns
        known = self._references.get(path)
        if known is not None and known[0] == modified:
            return known[1]
        samples, rate = soundfile.read(path, dtype="float32", always_2d=True)
        if not len(samples):
            raise ValueError("the reference voice is empty")
        samples = trim_reference(samples.mean(axis=1), rate)
        reference = self._model.encode_reference(
            self._resample(samples, rate, MODEL_RATE),
            self._identify_speaker(self._resample(samples, rate, SPEAKER_RATE)),
        )
        self._references[path] = (modified, reference)
        return reference

    @staticmethod
    def _resample(samples, source_rate, target_rate):
        import torch
        import torchaudio

        if source_rate == target_rate:
            return samples
        resampler = torchaudio.transforms.Resample(source_rate, target_rate)
        return resampler(torch.from_numpy(samples)[None])[0].numpy()

    def _identify_speaker(self, samples):
        import torch
        from spkemb_extractor import SpkembExtractor

        extractor = SpkembExtractor(os.path.join(self._model_dir, "campplus.onnx"))
        return extractor(torch.from_numpy(samples)[None]).numpy()

    def _fragments(self, request):
        import tts_tasks
        from frontend.text_segment_cut import cut_text_by_semantic_length
        from frontend.toolkit import add_period, preprosess_text

        text = preprosess_text(request["text"]).strip()
        if not tts_tasks.preserve_multilingual_text(request["text_language"]):
            text = add_period(text)
            if request["taskname"] == "STYLE":
                return [text]
        fragments = cut_text_by_semantic_length(text, MAX_FRAGMENT_LENGTH)["fragments"]
        spoken = [fragment for fragment in fragments if fragment.strip()]
        if not spoken:
            raise ValueError("the text has nothing to say")
        return spoken

    def speak(self, seed, max_steps, sample_rate, cancelled, **synthesis):
        """Yield one list of audio chunks per text fragment."""
        import prompt_contract
        import tts_tasks

        request = tts_tasks.build_task_generation_kwargs(**synthesis)
        path = request["prompt_wav_path"]
        reference = self.prepare_reference(path) if path else None
        prompt_text = request["prompt_text"] if reference else None
        for fragment in self._fragments(request):
            token_ids, speakers, latents = prompt_contract.build_input_ids(
                self._tokenizer,
                MODEL_TYPE,
                request["prompt"],
                fragment,
                num_speakers=1 if reference and request["use_spk_emb"] else 0,
                instruction=request["instruction"],
                prompt_text=prompt_text,
                prompt_latent_steps=(
                    reference.latent.shape[1] if prompt_text is not None else 0
                ),
            )
            steps = self._model.sample(
                token_ids,
                speakers[0] if speakers else None,
                latents if latents >= 0 else None,
                reference,
                seed,
                max_steps,
            )
            yield self._decode(steps, max_steps, sample_rate, cancelled)

    def _decode(self, steps, max_steps, sample_rate, cancelled):
        import mlx.core as mx

        decoder = self._model.decoder(max_steps, sample_rate)
        pending = []
        wanted = FIRST_CHUNK_STEPS
        for latent, finished in steps:
            if cancelled():
                raise Cancelled
            pending.append(latent)
            if finished:
                break
            if len(pending) > wanted:
                held = pending.pop()
                yield decoder.feed(mx.concatenate(pending, axis=1), last=False)
                pending = [held]
                wanted = CHUNK_STEPS
        yield decoder.feed(mx.concatenate(pending, axis=1), last=True)


class TorchSpeaker:
    """The published pipeline, for installs whose runtime predates MLX."""

    streams = False

    def __init__(self, code_dir, model_dir):
        self._tts = load_torch_model(code_dir, model_dir)

    def prepare_reference(self, path):
        self._tts.prepare_prompt(path, use_spk_emb=True)

    def speak(self, seed, max_steps, sample_rate, cancelled, **synthesis):
        import torch
        import torchaudio

        torch.manual_seed(seed)
        audio = self._tts.synthesize(
            max_decode_steps=max_steps, trim_silence=False, **synthesis
        )
        audio = audio.float().cpu()
        if sample_rate != self._tts.sample_rate:
            audio = torchaudio.transforms.Resample(self._tts.sample_rate, sample_rate)(
                audio
            )
        yield iter([audio.numpy().reshape(-1)])


def load_torch_model(code_dir, model_dir):
    import torch

    sys.path.insert(0, code_dir)
    from ming_tts import MingTTS

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    tts = MingTTS(model_dir, device=device, text_normalization=False)
    tts.model.spk_head.register_forward_pre_hook(cast_inputs_to_parameter_dtype)
    tts.model.linear_proj_audio.register_forward_pre_hook(
        cast_inputs_to_parameter_dtype
    )
    return tts


def load_speaker(code_dir, model_dir):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    try:
        import mlx.core as mx

        usable = mx.metal.is_available()
    except ImportError:
        usable = False
    return (MlxSpeaker if usable else TorchSpeaker)(code_dir, model_dir)


def speak(speaker, request, cancelled, send, **synthesis):
    import numpy as np

    sample_rate = int(request.get("sample_rate", MODEL_RATE))
    max_steps = MAX_DECODE_STEPS
    if request.get("max_seconds"):
        max_steps = min(max_steps, int(request["max_seconds"] / STEP_SECONDS) + 1)
    fragments = speaker.speak(
        int(request.get("seed", DEFAULT_SEED)),
        max_steps,
        sample_rate,
        cancelled,
        **synthesis,
    )
    total = 0
    whole = []
    for chunks in fragments:
        if request.get("stream"):
            for chunk in chunks:
                if chunk.size:
                    total += chunk.size
                    send({"chunk": encode_samples(chunk), "sample_rate": sample_rate})
        else:
            whole.append(
                trim_trailing_silence(np.concatenate(list(chunks)), sample_rate)
            )
    if whole:
        samples = np.concatenate(whole).astype("<f4")
        samples.tofile(request["out_path"])
        total = samples.size
    return {"ok": True, "samples": int(total), "sample_rate": sample_rate}


def encode_samples(samples):
    return base64.b64encode(samples.astype("<f4").tobytes()).decode("ascii")


def synthesize(speaker, request, cancelled, send):
    reference_wav = request.get("reference_wav")
    task = request.get("task", "TTS")
    if task == "FREEFORM" and not reference_wav:
        raise ValueError("a style needs a reference voice")
    return speak(
        speaker,
        request,
        cancelled,
        send,
        task=task,
        text=request["text"],
        language_id=request.get("language"),
        instruction=request.get("instruction"),
        controls=request.get("controls"),
        prompt_wav_path=reference_wav,
        prompt_text=request.get("reference_text") if reference_wav else None,
        use_spk_emb=bool(reference_wav),
    )


def design(speaker, request, cancelled, send):
    return speak(
        speaker,
        request,
        cancelled,
        send,
        task="VOICE_DESIGN",
        text=request["text"],
        language_id=request.get("language"),
        controls={"style": request["description"]},
    )


def ip_reference(speaker, request, cancelled, send):
    return speak(
        speaker,
        request,
        cancelled,
        send,
        task="IP",
        text=request["text"],
        language_id=request.get("language"),
        controls={"ip": request["ip"]},
    )


def prepare(speaker, request, cancelled, send):
    speaker.prepare_reference(request["reference_wav"])
    return {"ok": True}


OPERATIONS = {
    "synthesize": synthesize,
    "design": design,
    "ip_reference": ip_reference,
    "prepare": prepare,
}


def reply(message):
    PROTOCOL.write(json.dumps(message, ensure_ascii=False) + "\n")
    PROTOCOL.flush()


class Inbox:
    """Reads requests on a thread so a cancel lands while speech is generated."""

    def __init__(self, stream):
        self._requests = queue.Queue()
        self._cancelled = set()
        self._stream = stream
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self._stream:
            if not line.strip():
                continue
            try:
                request = json.loads(line)
            except ValueError:
                request = {}
            if request.get("op") == "cancel":
                self._cancelled.add(request.get("id"))
            else:
                self._requests.put(request)
        self._requests.put(None)

    def __iter__(self):
        return iter(self._requests.get, None)

    def is_cancelled(self, request_id):
        return request_id in self._cancelled

    def forget(self, request_id):
        self._cancelled.discard(request_id)


def handle(speaker, request, inbox):
    request_id = request.get("id")
    try:
        answer = OPERATIONS[request["op"]](
            speaker,
            request,
            lambda: inbox.is_cancelled(request_id),
            lambda message: reply({**message, "id": request_id}),
        )
    except Cancelled:
        answer = {"ok": False, "error": "cancelled"}
    except Exception as error:
        answer = {"ok": False, "error": type(error).__name__}
    inbox.forget(request_id)
    reply({**answer, "id": request_id})


def serve(speaker, inbox):
    for request in inbox:
        if request.get("op") == "shutdown":
            reply({"ok": True, "id": request.get("id")})
            return
        handle(speaker, request, inbox)


def main():
    arguments = parse_arguments()
    threading.Thread(target=exit_with_parent, args=(PARENT,), daemon=True).start()
    speaker = load_speaker(arguments.code, arguments.model)
    synthesize(
        speaker,
        {
            "out_path": os.devnull,
            "text": WARMUP_TEXT,
            "language": WARMUP_LANGUAGE,
        },
        lambda: False,
        reply,
    )
    reply({"ok": True, "ready": True, "streams": speaker.streams})
    serve(speaker, Inbox(sys.stdin))


if __name__ == "__main__":
    main()
