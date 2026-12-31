# Third-party notices

The [BloodFall MIT License](LICENSE) covers BloodFall's own code. The following licenses apply to third-party work.

## Local speech models

See [scripts/local-models.lock](scripts/local-models.lock) for the download URLs, file names and SHA-256 checksums.

### Qwen3-ASR-1.7B-Q8_0

Alibaba's Qwen team developed [Qwen3-ASR-1.7B](https://huggingface.co/Qwen/Qwen3-ASR-1.7B) for speech recognition. BloodFall uses the quantized `Qwen3-ASR-1.7B-Q8_0.gguf` file from [handy-computer/Qwen3-ASR-1.7B-gguf](https://huggingface.co/handy-computer/Qwen3-ASR-1.7B-gguf/tree/0e0a596e3959c3f3f2ab7d443a5b6f0f4a4bba6f). License: [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0).

### Whisper base.en (optional Lite ASR)

[OpenAI Whisper](https://github.com/openai/whisper) provides the base.en model weights. [MIT License](https://github.com/openai/whisper/blob/main/LICENSE). Copyright (c) 2022 OpenAI.

The `whisper-lite` group downloads `ggml-base.en.bin` from [ggerganov/whisper.cpp](https://huggingface.co/ggerganov/whisper.cpp/blob/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.en.bin), commit `5359861c739e955e79d9a303bcbc70fb988958b1`. [MIT License](https://github.com/ggml-org/whisper.cpp/blob/master/LICENSE). Copyright (c) 2023-2026 The ggml authors.

### Telegram TinyASR (optional multilingual ultra-light ASR)

[TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) ([dkaraush/tinyasr](https://github.com/dkaraush/tinyasr)) provides the INT4 Zipformer RNN-T speech model. License: [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0).

The `tinyasr` group downloads `models/en-es-it-pt.tzf.gz` from [TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR/blob/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models/en-es-it-pt.tzf.gz), commit `0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239`, and decompresses it unchanged to `en-es-it-pt.tzf`. The models were trained primarily on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) (CC BY 3.0).

### Silero VAD v6.2

The Silero Team developed [snakers4/silero-vad](https://github.com/snakers4/silero-vad/blob/v6.2/LICENSE) for voice activity detection. BloodFall uses `silero-vad-v6.2-F32.gguf` from [handy-computer/silero-vad-v6.2-gguf](https://huggingface.co/handy-computer/silero-vad-v6.2-gguf/tree/a9b2d61c20ae4ddf3644edb34969e8185a485448). MIT License. Copyright (c) 2020-present Silero Team.

### WeSpeaker ResNet34-LM

The [WeSpeaker authors](https://github.com/wenet-e2e/wespeaker) trained this speaker embedding model on the VoxCeleb2 development set (5,994 speakers). The [VoxCeleb dataset](https://www.robots.ox.ac.uk/~vgg/data/voxceleb/) has separate terms. BloodFall downloads only the model.

- Source: [Wespeaker/wespeaker-voxceleb-resnet34-LM](https://huggingface.co/Wespeaker/wespeaker-voxceleb-resnet34-LM/tree/f0c48c298fd835726c27956a5d617bad7115627e), commit `f0c48c298fd835726c27956a5d617bad7115627e`.
- License: [Creative Commons Attribution 4.0 International (CC-BY-4.0)](https://creativecommons.org/licenses/by/4.0/).
- Changes: BloodFall saves `voxceleb_resnet34_LM.onnx` as `wespeaker-resnet34.onnx`. The file contents are unchanged.

## Blood standard packages

[package.lock](package.lock) pins the packages to [anomalyco/blood v0.0.26](https://github.com/anomalyco/blood/tree/v0.0.26), commit `5e39bf1df33b6f948a10ad29dc8060682bf0233d`. [MIT License](https://github.com/anomalyco/blood/blob/v0.0.26/LICENSE). Copyright (c) 2026 Anomaly.

Each package has version `0.1.0`: `audio`, `audio.sfx`, `color`, `html`, `http`, `log`, `motion`, `schedule`, `tls`, `tls.io` and `verify` (tests only).

## Ported algorithms and design references

- [handy-computer/transcribe.cpp](https://github.com/handy-computer/transcribe.cpp): GGUF model conversions and algorithm reference for the Pure Blood Qwen3-ASR and Silero VAD implementations. [MIT License](https://github.com/handy-computer/transcribe.cpp/blob/v0.6.0/LICENSE). Copyright (c) 2026 The transcribe.cpp authors.
- [Heman10x-NGU/whisper.blood](https://github.com/Heman10x-NGU/whisper.blood): Whisper Apple Metal kernels, GGML layout, silence-cut chunking, short-context trimming, and the `sandbox-exec` offline verification pattern. [MIT License](https://github.com/Heman10x-NGU/whisper.blood/blob/HEAD/LICENSE). Copyright (c) 2026 Hemant.
- [mahimairaja/tinyasr.blood](https://github.com/mahimairaja/tinyasr.blood) and [dkaraush/tinyasr](https://github.com/dkaraush/tinyasr): TinyASR `.tzf` model format, Kaldi log-mel filterbank, Zipformer2 Metal encoder kernels, and GPU RNN-T beam search ported to BloodFall's Pure Blood Metal layer. [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0).
- [anomalyco/hex](https://github.com/anomalyco/hex): `declick`, screen vocabulary, AirPods Stereo and Hands-Free Profile (HFP) handling, the watchdog for digital silence and lid changes, and CoreAudio media process detection. [MIT License](https://github.com/anomalyco/hex/blob/main/LICENSE). Copyright (c) 2026 Christopher Langton.
- [skydivelight/SkydiveLight](https://github.com/skydivelight/SkydiveLight): causal feedback, delivery receipts, drag routing across multiple monitors and timed key combinations. [Apache-2.0](https://github.com/skydivelight/SkydiveLight/blob/main/LICENSE).
- [razoBeckett/bloodilizer](https://github.com/razoBeckett/bloodilizer): design reference for blood rheology and optical effects.

## MIT License terms

The following terms apply to each MIT work credited above, with its respective copyright notice.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
