#!/bin/bash
set -euo pipefail
export PATH="$HOME/Meeting Me/Runtime/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
base="$HOME/Meeting Me"
bin_dir="$base/Runtime/bin"
env="$base/Runtime/mlx"
model="$base/Models/MLX-Nemotron-3.5-8bit"
rev=7279359e4481b5e9e185a318bd618e429c6d86cd
mkdir -p "$model" "$base/Runtime" "$bin_dir"
TMP_UV_DIR=""
cleanup_tmp() {
  if [[ -n "${TMP_UV_DIR:-}" && -d "$TMP_UV_DIR" ]]; then
    rm -rf "$TMP_UV_DIR"
  fi
}
trap cleanup_tmp EXIT

emit_stage() {
  printf '[STAGE] %s\n' "$1"
}

# These files sit next to this script in the app and in Resources/ in the repository.
resource() {
  local folder
  folder="$(dirname "$0")"
  [[ -f "$folder/$1" ]] || folder="$folder/../Resources"
  printf '%s\n' "$folder/$1"
}

# A stalled download blocks starting a meeting and quitting, so curl gives up after a minute without data.
fetch() {
  curl --retry 3 --connect-timeout 20 --speed-limit 100 --speed-time 60 -fsSL "$1" -o "$2"
}

install_uv_if_missing() {
  if command -v uv >/dev/null 2>&1; then
    return 0
  fi
  emit_stage "uv"
  local archive expected actual found_uv tmp
  # Change the version and its checksum together.
  archive="https://github.com/astral-sh/uv/releases/download/0.14.0/uv-aarch64-apple-darwin.tar.gz"
  expected=9f29a3f22aff771cb5695eb5e3f77e359177e6d09ea0278b0aa3928ec6b63fb1
  TMP_UV_DIR="$(mktemp -d)"
  tmp="$TMP_UV_DIR"

  if ! fetch "$archive" "$tmp/uv.tar.gz"; then
    echo "[UV_DOWNLOAD_FAILED] Failed to download uv from GitHub Releases ($archive)." >&2
    exit 2
  fi
  actual="$(shasum -a 256 "$tmp/uv.tar.gz" | awk '{print $1}')"
  if [[ "$expected" != "$actual" ]]; then
    echo "[CHECKSUM_FAILED] uv SHA-256 verification failed." >&2
    exit 3
  fi
  tar -xzf "$tmp/uv.tar.gz" -C "$tmp"
  found_uv="$(find "$tmp" -type f -name uv | head -n 1)"
  if [[ -z "$found_uv" ]]; then
    echo "[UV_DOWNLOAD_FAILED] Extracted uv archive did not contain binary." >&2
    exit 2
  fi
  mv "$found_uv" "$bin_dir/uv"
  chmod 755 "$bin_dir/uv"
  xattr -d com.apple.quarantine "$bin_dir/uv" 2>/dev/null || true
}

install_uv_if_missing
uv_bin="$(command -v uv)"

if [[ ! -x "$env/bin/python" ]]; then
  emit_stage "python"
  if ! "$uv_bin" venv --python 3.12 "$env" >/dev/null; then
    echo "[MLX_ENV_FAILED] Failed to create Python 3.12 runtime via uv." >&2
    exit 4
  fi
fi

emit_stage "mlx"
# The file fixes the version and the checksum of every package. Its first lines say how to renew it.
if ! output="$("$uv_bin" pip install --python "$env/bin/python" --require-hashes -r "$(resource mlx-requirements.txt)" 2>&1)"; then
  printf '%s\n' "$output" >&2
  if [[ "$output" == *"Hash mismatch"* ]]; then
    echo "[CHECKSUM_FAILED] A downloaded package does not match its checksum." >&2
    exit 3
  fi
  echo "[MLX_ENV_FAILED] Failed to install mlx-audio dependencies." >&2
  exit 4
fi

emit_stage "model"
if [[ "${1:-}" == Qwen3-ASR-* ]]; then
  if ! "$env/bin/python" -u "$(resource download_qwen.py)" "$1"; then
    echo "[MODEL_DOWNLOAD_FAILED] Failed to download $1 from Hugging Face." >&2
    exit 5
  fi
  exit 0
fi

while read -r expected file; do
  if [[ -s "$model/$file" ]] && [[ "$(shasum -a 256 "$model/$file" | cut -d' ' -f1)" == "$expected" ]]; then
    continue
  fi
  emit_stage "file:$file"
  if ! fetch "https://huggingface.co/mlx-community/nemotron-3.5-asr-streaming-0.6b-8bit/resolve/$rev/$file" "$model/$file.part"; then
    echo "[MODEL_DOWNLOAD_FAILED] Failed to download $file from Hugging Face." >&2
    exit 5
  fi
  if [[ "$(shasum -a 256 "$model/$file.part" | cut -d' ' -f1)" != "$expected" ]]; then
    echo "[CHECKSUM_FAILED] Checksum mismatch for $file." >&2
    exit 3
  fi
  mv "$model/$file.part" "$model/$file"
done <<'FILES'
f30c7bc469fc01fd5483172b4d7c75075030ddb60f347589c44e216b0a5ea9b6 config.json
ce3895e40806f02a26c3a225161b96ef682d6c0054bae32a245dec4258d7d291 tokenizer.model
d74b60edd1cad792cfce25dcb7e1048d78d717cf4f29acaae2854262d5189f4f vocab.txt
a64a4da048e7d28dde4cd4ff61ce59308a63314bb5563e73e06c24aae50ea941 model.safetensors
FILES
