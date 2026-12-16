# Third-party notices

Team Recorder's transcription (the `transcriber` binary, v3.0) is built on the work below. Full licence texts are in each project's repository; the binary links WhisperKit and FluidAudio statically.

| Component | Used for | Licence | Source |
|---|---|---|---|
| WhisperKit 1.1.1 (Argmax, Inc.) | Speech-to-text on Apple silicon | MIT (with Apache-2.0 notices for bundled parts, see its `NOTICES`) | https://github.com/argmaxinc/WhisperKit |
| FluidAudio 0.18.5 (FluidInference) | Speaker separation | Apache-2.0; bundles fastcluster (BSD-2-Clause), VBx (Apache-2.0), NeMo text processing (Apache-2.0), see its `ThirdPartyLicenses` | https://github.com/FluidInference/FluidAudio |
| swift-argument-parser (Apple) | Build dependency of the above | Apache-2.0 | https://github.com/apple/swift-argument-parser |
| Meeting Transcriber (pasrom) | Design reference; derived code listed below | MIT, Copyright (c) 2025 pasrom | https://github.com/pasrom/meeting-transcriber |

## Models (downloaded or copied separately, not in this repository)
| Model | Licence, as stated on its model card | Source |
|---|---|---|
| Whisper large-v3 Core ML (`argmaxinc/whisperkit-coreml`) | MIT | https://huggingface.co/argmaxinc/whisperkit-coreml |
| Speaker diarization Core ML (`FluidInference/speaker-diarization-coreml`, based on pyannote community-1) | CC-BY-4.0 — attribution: pyannote.audio and FluidInference | https://huggingface.co/FluidInference/speaker-diarization-coreml |

Licence names for the models were read from the model cards on 2026-12-16 by an automated read and were not re-checked by hand.

## Code derived from Meeting Transcriber (MIT)
- `transcriber/Sources/transcriber/main.swift`: the decoding options (`language`, `detectLanguage`, `wordTimestamps: false`), the Whisper special-token strip, the consecutive-repeat filter, the model-folder and download-base configuration — after `WhisperKitEngine.swift`, `WhisperKitEngine+Segments.swift`, `WhisperKitModelSource.swift`.
- `transcriber/Sources/transcriber/Diarize.swift`: CPU + Neural Engine compute units for the offline diarizer — after `FluidDiarizer.swift`.
- `transcriber/Sources/transcriber/Labels.swift`: merging consecutive lines of one speaker within 2 s and the `[MM:SS] Speaker: text` line format — after `DiarizationProcess.swift`.

MIT License (Meeting Transcriber): Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.
