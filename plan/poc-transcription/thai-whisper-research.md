# Thai Whisper for WhisperKit (research, web only, nothing downloaded)

## 1. Thai fine-tuned Whisper on HF (author-published numbers; not comparable across rows)
- biodatlab/whisper-th-small-combined: WER 13.14 (Deepcut tokenizer), CV13 test (via search snippet; unverified on page) - huggingface.co/biodatlab/whisper-th-small-combined
- biodatlab/whisper-th-medium-combined: WER 7.42 (Deepcut), CV13 test; no CER; 0.8B params - https://huggingface.co/biodatlab/whisper-th-medium-combined
- biodatlab/whisper-th-large-combined: WER 15.51, CV11 Thai test, self-reported; no CER - https://huggingface.co/biodatlab/whisper-th-large-combined
- biodatlab/distill-whisper-th-large-v3 (~0.8B): WER (Deepcut) 6.82 CV13 / 10.65 FLEURS (base large-v3 41.53 / 25.56) - https://huggingface.co/biodatlab/distill-whisper-th-large-v3
- Other: typhoon-ai/typhoon-whisper-large-v3, -turbo, -medium (WER not found; unverified), scb10x/monsoon-whisper-medium-gigaspeech2; tensorops, parinzee, napatswift, juierror (not examined). Search index: https://huggingface.co/api/models?search=whisper-th
- Cross-check from monsoon card (via search snippet): biodatlab Thai large-v3 29.02 WER GigaSpeech2 / 15.72 CV17 (unverified, snippet only).
- Caveat: WER is Deepcut-tokenized (Thai has no spaces), so numbers vary by tokenizer. Unverified which biodatlab model is "large-v3" based.

## 2. Already in WhisperKit CoreML format?
YES, one: **aoiandroid/whisper-th-small-combined-whisperkit-coreml-macos** (also ...-ios). Apache-2.0, base biodatlab/whisper-th-small-combined, converted with whisperkittools commit 84f77a83. Updated 2026-09-29, 28 downloads, 0 likes (third-party, low engagement).
- https://huggingface.co/aoiandroid/whisper-th-small-combined-whisperkit-coreml-macos
- Files are at the REPO ROOT (AudioEncoder.mlmodelc, MelSpectrogram.mlmodelc, TextDecoder.mlmodelc, config.json, generation_config.json, tokenizer.json, tokenizer_config.json). There is NO variant subfolder. Your app's "variant folder" field would need to be empty/root; verify the app supports that, else it needs a subfolder.
- No TextDecoderContextPrefill (card says optional).
- Card quality evidence: custom "coverage" metric on 5 FLEURS clips (0.933 vs PyTorch 0.933); PyTorch fine-tune CER 0.100 on 200 FLEURS utterances vs 0.239 vanilla small. CoreML pack's own CER not measured.
- Only the small model exists in CoreML. No medium/large/turbo Thai WhisperKit repo found (searched api/models?search=whisperkit, first 100 results only; may have missed more).
- Non-WhisperKit Thai conversions exist (ggml, mlx, onnx): tawankri/distill-thonburian-whisper-large-v3-mlx etc. Not usable in WhisperKit.

## 3. Converting yourself
whisperkittools README (https://github.com/argmaxinc/whisperkittools): `pip install -e .`, Python 3.11 suggested, Xcode needed for coremlcompiler, `whisperkit-generate-model --model-version <hf-id> --output-dir <dir>`; examples take a Hub id (including distil-whisper/distil-small.en). README does not explicitly say arbitrary fine-tunes are supported, and gives no timings or hardware specs (unverified). The aoiandroid repo is evidence a biodatlab fine-tune converts with it. Time/RAM for medium/large: unknown.

## 4. Known problems
No WhisperKit-specific Thai bug report found (search only; GitHub issues not opened - unverified). Generic risks: fine-tunes trained on short sentence clips can lose timestamp prediction and fail on long audio (arXiv 2412.15726); biodatlab has a separate "-timestamp" variant (whisper-th-medium-timestamp, WER 15.57). Language token must be passed as th; check generation_config/tokenizer.json copied intact. Thai output has no spaces: WER needs tokenization.
