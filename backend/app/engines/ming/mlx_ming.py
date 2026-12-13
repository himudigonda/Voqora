"""Ming's speech loop on Apple's MLX: same weights, steps and guidance as the
PyTorch code it stands in for, several times faster on an Apple GPU."""

import math
from dataclasses import dataclass
from pathlib import Path

import mlx.core as mx
import numpy as np

LLM_LAYERS = 24
ENCODER_LAYERS = 24
ENCODER_AGGREGATOR_LAYERS = 4
DECODER_LAYERS = 24
DIT_LAYERS = 8
HEAD_DIM = 64
DIT_HEADS = 16
ATTENTION_HEADS = 14
KEY_VALUE_HEADS = 2
LATENT_DIM = 64
FRAMES_PER_LATENT = 4
AUDIO_ATTENTION_WINDOW = 64
CACHE_BLOCK = 256
REFERENCE_SEED = 1234
NORM_EPS = 1e-6
ROPE_BASE = 1_000_000.0
DIT_ROPE_BASE = 10_000.0
FLOW_TIMES = (0, 2, 4, 6, 8, 12, 16, 20, 24, 28, 32)
GUIDANCE = 2.0
MIN_STEPS_BEFORE_STOP = 4
MODEL_RATE = 44100
MODEL_HOP = 882
WINDOW_HOPS = 4
MAX_MAGNITUDE = 100.0
BUFFER_CACHE_BYTES = 256 * 1024 * 1024


def flow_schedule():
    times = []
    for step in FLOW_TIMES:
        t = step / FLOW_TIMES[-1]
        times.append(t - (math.cos(math.pi / 2 * t) - 1 + t))
    return times


class Weights:
    def __init__(self, path, *prefixes):
        self.values = {
            name: value
            for name, value in mx.load(str(path)).items()
            if name.startswith(prefixes)
        }
        mx.eval(self.values)

    def __getitem__(self, name):
        return self.values[name]

    def linear(self, name, x):
        bias = self.values.get(f"{name}.bias")
        if bias is None:
            return x @ self.values[f"{name}.weight"].T
        return mx.addmm(bias, x, self.values[f"{name}.weight"].T)

    def norm(self, name, x):
        return mx.fast.rms_norm(x, self.values[f"{name}.weight"], NORM_EPS)


def split_heads(x, heads):
    batch, length, _ = x.shape
    return x.reshape(batch, length, heads, HEAD_DIM).transpose(0, 2, 1, 3)


def join_heads(x):
    batch, heads, length, _ = x.shape
    return x.transpose(0, 2, 1, 3).reshape(batch, length, heads * HEAD_DIM)


def empty_cache(layers, capacity, dtype):
    shape = (1, KEY_VALUE_HEADS, capacity, HEAD_DIM)
    return [(mx.zeros(shape, dtype), mx.zeros(shape, dtype)) for _ in range(layers)]


def causal_mask(length, capacity, offset, window=None):
    columns = mx.arange(capacity)[None]
    rows = (mx.arange(length) + offset)[:, None]
    mask = columns <= rows
    return mask if window is None else mask & (columns > rows - window)


def transformer(weights, prefix, layers, x, mask, offset=0, cache=None):
    updated = []
    for index in range(layers):
        layer = f"{prefix}.layers.{index}"
        h = weights.norm(f"{layer}.input_layernorm", x)
        q, k, v = (
            split_heads(weights.linear(f"{layer}.self_attn.{name}_proj", h), heads)
            for name, heads in (
                ("q", ATTENTION_HEADS),
                ("k", KEY_VALUE_HEADS),
                ("v", KEY_VALUE_HEADS),
            )
        )
        q, k = (
            mx.fast.rope(
                part,
                HEAD_DIM,
                traditional=False,
                base=ROPE_BASE,
                scale=1.0,
                offset=offset,
            )
            for part in (q, k)
        )
        if cache is not None:
            keys, values = cache[index]
            k = mx.slice_update(keys, k, offset, axes=(2,))
            v = mx.slice_update(values, v, offset, axes=(2,))
            updated.append((k, v))
        attended = mx.fast.scaled_dot_product_attention(
            q, k, v, scale=HEAD_DIM**-0.5, mask=mask
        )
        x = x + weights.linear(f"{layer}.self_attn.o_proj", join_heads(attended))
        h = weights.norm(f"{layer}.post_attention_layernorm", x)
        gate = weights.linear(f"{layer}.mlp.gate_proj", h)
        hidden = gate * mx.sigmoid(gate) * weights.linear(f"{layer}.mlp.up_proj", h)
        x = x + weights.linear(f"{layer}.mlp.down_proj", hidden)
    return weights.norm(f"{prefix}.norm", x), updated


def gelu_tanh(x):
    scale = math.sqrt(2 / math.pi)
    return 0.5 * x * (1 + mx.tanh(scale * (x + 0.044715 * x * x * x)))


def dit(weights, prefix, x):
    for index in range(DIT_LAYERS):
        block = f"{prefix}.blocks.{index}"
        h = weights.norm(f"{block}.norm1", x)
        q, k, v = (
            split_heads(weights.linear(f"{block}.attn.to_{name}", h), DIT_HEADS)
            for name in "qkv"
        )
        q, k = (
            mx.fast.rope(
                part,
                HEAD_DIM,
                traditional=True,
                base=DIT_ROPE_BASE,
                scale=1.0,
                offset=0,
            )
            for part in (q, k)
        )
        attended = mx.fast.scaled_dot_product_attention(q, k, v, scale=HEAD_DIM**-0.5)
        x = x + weights.linear(f"{block}.attn.to_out.0", join_heads(attended))
        h = weights.linear(f"{block}.mlp.ff.0.0", weights.norm(f"{block}.norm2", x))
        x = x + weights.linear(f"{block}.mlp.ff.2", gelu_tanh(h))
    return weights.linear(
        f"{prefix}.final_layer.linear",
        weights.norm(f"{prefix}.final_layer.norm_final", x),
    )


@dataclass(frozen=True)
class Reference:
    latent: mx.array
    speaker: mx.array


class SpeechDecoder:
    """Turns latents into audio as they arrive, matching a whole-utterance decode.

    `sample_rate` picks the synthesis frame size, so the inverse transform
    resamples on its own.
    """

    def __init__(self, weights, capacity_latents, sample_rate):
        self._weights = weights
        self._hop = MODEL_HOP * sample_rate // MODEL_RATE
        self._size = self._hop * WINDOW_HOPS
        self._scale = sample_rate / MODEL_RATE
        self._window = np.hanning(self._size + 1)[:-1].astype(np.float32)
        self._capacity = capacity_latents * FRAMES_PER_LATENT
        self._cache = empty_cache(
            DECODER_LAYERS, self._capacity, weights["audio.decoder.fc1.weight"].dtype
        )
        self._offset = 0
        self._previous = None
        self._pending = None
        self._overlap = np.zeros(self._size - self._hop, dtype=np.float32)
        self._envelope = np.zeros(self._size - self._hop, dtype=np.float32)
        self._skip = (self._size - self._hop) // 2

    def feed(self, latents, last):
        features = self._weights.linear("audio.decoder.fc1", latents)
        if self._pending is not None:
            features = mx.concatenate([self._pending, features], axis=1)
        before = features[:, :1] if self._previous is None else self._previous
        if last:
            current, after = features, features[:, -1:]
        else:
            current, after = features[:, :-1], features[:, -1:]
            self._pending = after
        if not current.shape[1]:
            return np.zeros(0, dtype=np.float32)
        self._previous = current[:, -1:]
        return self._synthesize(self._upsample(before, current, after), last)

    @staticmethod
    def _upsample(before, current, after):
        earlier = mx.concatenate([before, current[:, :-1]], axis=1)
        later = mx.concatenate([current[:, 1:], after], axis=1)
        frames = mx.stack(
            [
                0.375 * earlier + 0.625 * current,
                0.125 * earlier + 0.875 * current,
                0.875 * current + 0.125 * later,
                0.625 * current + 0.375 * later,
            ],
            axis=2,
        )
        batch, length, _, width = frames.shape
        return frames.reshape(batch, length * FRAMES_PER_LATENT, width)

    def _synthesize(self, frames, last):
        count = frames.shape[1]
        offset = mx.array(self._offset)
        mask = causal_mask(count, self._capacity, offset, AUDIO_ATTENTION_WINDOW)
        hidden, self._cache = transformer(
            self._weights,
            "audio.decoder.decoder",
            DECODER_LAYERS,
            frames,
            mask,
            offset,
            self._cache,
        )
        self._offset += count
        spectrum = self._weights.linear("audio.decoder.head.out", hidden)[0]
        spectrum = spectrum.astype(mx.float32)
        mx.eval(spectrum, self._cache, self._previous, self._pending)
        return self._overlap_add(np.array(spectrum), last)

    def _overlap_add(self, spectrum, last):
        log_magnitude, phase = np.split(spectrum, 2, axis=1)
        bins = self._size // 2 + 1
        magnitude = np.minimum(np.exp(log_magnitude[:, :bins]), MAX_MAGNITUDE)
        frames = np.fft.irfft(
            magnitude * np.exp(1j * phase[:, :bins]), self._size, axis=1
        )
        frames = (frames * self._scale * self._window).astype(np.float32)
        length = (len(frames) - 1) * self._hop + self._size
        audio = np.zeros(length, dtype=np.float32)
        envelope = np.zeros(length, dtype=np.float32)
        audio[: len(self._overlap)] = self._overlap
        envelope[: len(self._envelope)] = self._envelope
        for index, frame in enumerate(frames):
            start = index * self._hop
            audio[start : start + self._size] += frame
            envelope[start : start + self._size] += self._window**2
        kept = length - len(self._overlap)
        self._overlap, self._envelope = audio[kept:], envelope[kept:]
        end = length - (self._size - self._hop) // 2 if last else kept
        start = min(self._skip, end)
        self._skip -= start
        return audio[start:end] / np.maximum(envelope[start:end], 1e-11)


class MingModel:
    def __init__(self, model_path):
        mx.set_cache_limit(BUFFER_CACHE_BYTES)
        self._path = Path(model_path) / "model.safetensors"
        self._weights = Weights(
            self._path,
            "model.",
            "flowloss.",
            "linear_proj_audio.",
            "spk_head.",
            "stop_head.",
            "audio.decoder.",
        )
        self._embeddings = self._weights["model.model.embed_tokens.weight"]
        self.dtype = self._embeddings.dtype
        times = flow_schedule()
        self._flow_steps = [b - a for a, b in zip(times, times[1:], strict=False)]
        self._flow_times = self._embed_times(mx.array(times[:-1], dtype=mx.float32))
        mx.eval(self._flow_times)
        self._step = mx.compile(self._decode_step)

    def _embed_times(self, times):
        half = 128
        rates = mx.exp(mx.arange(half) * -(math.log(10_000) / (half - 1)))
        angles = 1000 * times[:, None] * rates[None]
        waves = mx.concatenate([mx.sin(angles), mx.cos(angles)], axis=-1)
        prefix = "flowloss.cfm.model.t_embedder.time_mlp"
        hidden = self._weights.linear(f"{prefix}.0", waves.astype(self.dtype))
        return self._weights.linear(f"{prefix}.2", hidden * mx.sigmoid(hidden))

    def _flow(self, condition, history, noise):
        prefix = "flowloss.cfm.model"
        guided = mx.concatenate([condition, mx.zeros_like(condition)])
        guided = self._weights.linear(f"{prefix}.c_embedder.cond_embedder", guided)
        past = self._weights.linear(f"{prefix}.x_embedder", history)
        past = mx.concatenate([past, past])
        latent = noise
        for time, step in zip(self._flow_times, self._flow_steps, strict=True):
            now = self._weights.linear(f"{prefix}.x_embedder", latent)
            x = mx.concatenate(
                [time[None, None] + guided, past, mx.concatenate([now, now])], axis=1
            )
            conditional, plain = mx.split(dit(self._weights, prefix, x)[:, -1:], 2)
            flow = conditional + (conditional - plain) * GUIDANCE
            latent = latent + flow * step
        return latent.astype(self.dtype)

    def _embed_latents(self, latents):
        prefix = "linear_proj_audio"
        x = self._weights.linear(f"{prefix}.x_embedder", latents)
        summary = self._weights[f"{prefix}.word_embedder.weight"]
        summary = mx.broadcast_to(summary[None], (x.shape[0], 1, x.shape[-1]))
        return dit(self._weights, prefix, mx.concatenate([summary, x], axis=1))[:, :1]

    def _decode_step(self, inputs, cache, offset, history, noise):
        mask = causal_mask(inputs.shape[1], cache[0][0].shape[2], offset)
        hidden, cache = transformer(
            self._weights, "model.model", LLM_LAYERS, inputs, mask, offset, cache
        )
        condition = hidden[:, -1:]
        latent = self._flow(condition, history, noise)
        stop = self._weights.linear("stop_head", condition)[0, 0].astype(mx.float32)
        return latent, mx.softmax(stop)[1], self._embed_latents(latent), cache

    def _embed_prompt(self, token_ids, speaker_position, latent_position, reference):
        x = self._embeddings[mx.array(token_ids)][None]
        if speaker_position is not None:
            x[0, speaker_position] = self._weights.linear(
                "spk_head", reference.speaker.astype(self.dtype)
            )[0]
        if latent_position is not None:
            steps = reference.latent.shape[1]
            patches = reference.latent.reshape(steps, 1, LATENT_DIM)
            x[0, latent_position : latent_position + steps] = self._embed_latents(
                patches
            )[:, 0]
        return x

    def sample(
        self, token_ids, speaker_position, latent_position, reference, seed, max_steps
    ):
        """Yield `(latent, finished)` for each 80 ms of speech."""
        mx.random.seed(seed)
        inputs = self._embed_prompt(
            token_ids, speaker_position, latent_position, reference
        )
        history = (
            mx.zeros((1, 1, LATENT_DIM), self.dtype)
            if latent_position is None
            else reference.latent[:, -1:].astype(self.dtype)
        )
        blocks = math.ceil((len(token_ids) + max_steps) / CACHE_BLOCK)
        cache = empty_cache(LLM_LAYERS, blocks * CACHE_BLOCK, self.dtype)
        offset = 0
        for step in range(max_steps):
            noise = mx.random.normal((1, 1, LATENT_DIM)).astype(self.dtype)
            length = inputs.shape[1]
            history, stop, inputs, cache = self._step(
                inputs, cache, mx.array(offset), history, noise
            )
            mx.eval(history, stop, inputs, cache)
            offset += length
            finished = step >= MIN_STEPS_BEFORE_STOP and stop.item() > 0.5
            yield history, finished
            if finished:
                return

    def decoder(self, capacity_latents, sample_rate):
        return SpeechDecoder(self._weights, capacity_latents, sample_rate)

    def encode_reference(self, waveform, speaker):
        """Latents for a 44.1 kHz mono reference, padded at the front."""
        frame = MODEL_HOP * FRAMES_PER_LATENT
        padding = -len(waveform) % frame
        samples = np.concatenate([np.zeros(padding, np.float32), waveform])
        weights = Weights(self._path, "audio.encoder.")
        x = mx.array(samples.reshape(1, -1, MODEL_HOP)).astype(self.dtype)
        x = weights.linear("audio.encoder.fc2", weights.linear("audio.encoder.fc1", x))
        x = self._encode(weights, "audio.encoder.encoder", ENCODER_LAYERS, x)
        patches = x.reshape(-1, FRAMES_PER_LATENT, x.shape[-1])
        summary = weights["audio.encoder.cls_embed"]
        summary = mx.broadcast_to(summary, (len(patches), 1, x.shape[-1]))
        x = mx.concatenate([patches, summary], axis=1).reshape(1, -1, x.shape[-1])
        x = self._encode(
            weights, "audio.encoder.aggregator", ENCODER_AGGREGATOR_LAYERS, x
        )
        x = x[:, FRAMES_PER_LATENT :: FRAMES_PER_LATENT + 1]
        mean, scale = mx.split(weights.linear("audio.encoder.fc3", x), 2, axis=-1)
        mx.random.seed(REFERENCE_SEED)
        deviation = mx.logaddexp(scale, mx.zeros_like(scale)) + 1e-4
        latent = mean + deviation * mx.random.normal(mean.shape).astype(self.dtype)
        reference = Reference(latent, mx.array(speaker, dtype=mx.float32))
        mx.eval(reference.latent, reference.speaker)
        del weights
        mx.clear_cache()
        return reference

    @staticmethod
    def _encode(weights, prefix, layers, x):
        length = x.shape[1]
        mask = causal_mask(length, length, 0, AUDIO_ATTENTION_WINDOW)
        return transformer(weights, prefix, layers, x, mask)[0]
