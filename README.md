# azookey-tools

A kana-kanji conversion CLI powered by `AzooKeyKanaKanjiConverter`. It reads one JSON object per line from stdin and writes one JSON object per line to stdout.

This repository is highly experimental. Compatibility and stability are not guaranteed.

## Build (Fedora)

This CLI enables the `Zenzai` trait of `AzooKeyKanaKanjiConverter`, so linking requires `libllama` (`-llama`).

### 1) Prepare libllama (CPU)

See the official build instructions for `llama.cpp`:
https://github.com/ggml-org/llama.cpp/blob/master/docs/build.md

`AzooKeyKanaKanjiConverter (0.8.x)` expects specific `llama` C APIs (`llama_kv_cache_seq_rm` / `llama_kv_cache_seq_pos_max`, etc.).
If you build `libllama` from the latest `ggml-org/llama.cpp`, you may hit API mismatches at link time.
Use tag `b4846` from `azooKey/llama.cpp` for compatibility.

Minimal example (CPU build):

```bash
sudo dnf install -y git cmake gcc gcc-c++ make
# llama.cpp enables libcurl by default; install it if you need it
sudo dnf install -y libcurl-devel

git clone https://github.com/azooKey/llama.cpp
cd llama.cpp
git checkout b4846

cmake -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DGGML_CCACHE=OFF -DLLAMA_CURL=OFF
cmake --build build --config Release

# Optional: install to /usr/local (makes libllama easier to find)
sudo cmake --install build --prefix /usr/local
sudo ldconfig
```

### 2) Build the CLI

```bash
swift build -c release -Xswiftc -Onone
```

#### If `-lobjc` is missing

When resolving `AzooKeyKanaKanjiConverter`, SwiftPM may probe `clang ... -lobjc`. On Fedora, install:

```bash
sudo dnf install -y libobjc libobjc-devel
```

## Run

Without Zenzai (normal conversion):

```bash
echo '{"input":"きょうはいいてんき"}' | .build/release/azookey-cli
```

With Zenzai (`weight` is a `.gguf` path; models are not bundled):

```bash
echo '{"input":"きょうはいいてんき","context":"昨日は雨だった。","zenzai":{"weight":"/path/to/model.gguf","version":3}}' \
  | .build/release/azookey-cli
```

## I/O Spec

### Input JSON (one line)

```json
{
  "input": "きょうはいいてんき",
  "context": "昨日は雨だった。",
  "zenzai": {
    "weight": "/path/to/model.gguf",
    "inferenceLimit": 10,
    "requestRichCandidates": false,
    "version": 3,
    "maxLeftSideContextLength": 256,
    "profile": "assistant",
    "topic": "weather",
    "style": "casual",
    "preference": "kanji"
  }
}
```

- `input` is required (UTF-8 string)
- `context` and `zenzai` are optional
- `zenzai.weight` is required when enabling Zenzai

### Output JSON (one line)

```json
{
  "candidates": [
    {
      "text": "今日はいい天気",
      "score": 1234.5,
      "segments": [
        { "text": "今日", "inputRange": { "start": 0, "end": 2 } },
        { "text": "は", "inputRange": { "start": 2, "end": 3 } },
        { "text": "いい天気", "inputRange": { "start": 3, "end": 8 } }
      ]
    }
  ]
}
```

- `candidates` has up to 100 entries (deduplicated)
- On failure, returns an empty list (`{"candidates":[]}`)

## azookeyd (daemon)

### Protocol

- UNIX domain socket (default: `/tmp/azookeyd.sock`)
- Request: 4-byte little-endian length + JSON body (UTF-8)
- Response: 4-byte little-endian length + JSON body (UTF-8)
- Max body size: 1,048,576 bytes (larger requests are rejected)

### Environment variables

- `AZOOKEYD_SOCKET`: override the socket path
