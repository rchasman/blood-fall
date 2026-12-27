#!/usr/bin/env bash
set -euo pipefail

PORT=${BLOODFALL_LOCAL_STT_PORT:-8090}
MODEL=${BLOODFALL_LOCAL_STT_MODEL:-mlx-community/Qwen3-ASR-1.7B-8bit}

usage() {
    cat <<EOF
Usage: $0 [--help | --print-env]
Start MLX Audio on 127.0.0.1 using Apple Silicon macOS and uv.
Set BLOODFALL_LOCAL_STT_PORT (default 8090) and BLOODFALL_LOCAL_STT_MODEL
(default mlx-community/Qwen3-ASR-1.7B-8bit) before running --print-env.
Copy its output to ~/.config/blood-fall/config.env. Blood Fall sends the
model name with each transcription request. MLX loads it on first use.
EOF
}

if (( $# > 1 )); then usage >&2; exit 2; fi
case ${1-} in
    --help|-h) usage; exit 0 ;;
    --print-env|'') ;;
    *) usage >&2; exit 2 ;;
esac

if [[ ! $PORT =~ ^[1-9][0-9]{0,4}$ ]] || (( PORT > 65535 )); then
    echo 'Set BLOODFALL_LOCAL_STT_PORT to a port from 1 to 65535.' >&2
    exit 2
fi
if [[ ${1-} == --print-env ]]; then
    printf 'BLOODFALL_LOCAL_STT_URL=http://127.0.0.1:%s/v1/audio/transcriptions\n' "$PORT"
    printf 'BLOODFALL_LOCAL_STT_MODEL=%s\n' "$MODEL"
    exit 0
fi

if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]]; then
    echo 'Run this script in a native arm64 terminal on an Apple Silicon Mac.' >&2
    exit 1
fi
if ! command -v uv >/dev/null; then
    echo 'Install uv with brew install uv, then run this script again.' >&2
    exit 1
fi

exec uv run --with 'mlx-audio[server,stt]==0.6.13' mlx_audio.server --host 127.0.0.1 --port "$PORT"
