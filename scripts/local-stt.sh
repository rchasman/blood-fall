#!/usr/bin/env bash
set -euo pipefail

VENV_DIR="${BLOODFALL_STT_VENV:-$HOME/Library/Application Support/BloodFall/venv/qwen-asr}"
SERVER_PY="$(cd "$(dirname "$0")" && pwd)/qwen-asr-server.py"
PORT=${BLOODFALL_LOCAL_STT_PORT:-8090}
MODEL=${BLOODFALL_LOCAL_STT_MODEL:-mlx-community/Qwen3-ASR-1.7B-8bit}
PARENT_PID=0
mode=serve
allow_online=0

usage() {
    cat <<EOF
Usage: $0 [--help | --install | --print-env] [--port P] [--model M]
       $0 [--parent-pid N] [--port P] [--model M] [--allow-online]
Install the Apple Silicon dependencies and model once with --install.
Start the loopback server offline by default. Use --allow-online to fetch files.
Use --print-env to print the settings for ~/.config/blood-fall/config.env.
Defaults: BLOODFALL_LOCAL_STT_PORT=$PORT, BLOODFALL_LOCAL_STT_MODEL=$MODEL
EOF
}

while (( $# )); do
    case $1 in
        --help|-h) usage; exit 0 ;;
        --install|--print-env) mode=$1 ;;
        --allow-online) allow_online=1 ;;
        --parent-pid|--port|--model)
            if [[ -z ${2-} ]]; then usage >&2; exit 2; fi
            case $1 in
                --parent-pid) PARENT_PID=$2 ;;
                --port) PORT=$2 ;;
                --model) MODEL=$2 ;;
            esac
            shift ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done

if [[ ! $PORT =~ ^[1-9][0-9]{0,4}$ ]] || (( PORT > 65535 )); then
    echo 'Set the port to a number from 1 to 65535.' >&2
    exit 2
fi
if [[ $mode == --print-env ]]; then
    printf 'BLOODFALL_LOCAL_STT_URL=http://127.0.0.1:%s/v1/audio/transcriptions\n' "$PORT"
    printf 'BLOODFALL_LOCAL_STT_MODEL=%s\n' "$MODEL"
    exit 0
fi

if [[ $mode == --install ]]; then
    if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]]; then
        echo 'Run this script in a native arm64 terminal on an Apple Silicon Mac.' >&2
        exit 1
    fi
    if [[ -x /opt/homebrew/bin/uv ]]; then
        uv=/opt/homebrew/bin/uv
    elif [[ -x $HOME/.local/bin/uv ]]; then
        uv=$HOME/.local/bin/uv
    elif ! uv=$(command -v uv); then
        echo 'Install uv with brew install uv, then run this script again.' >&2
        exit 1
    fi
    if [[ ! -x $VENV_DIR/bin/python ]]; then
        "$uv" venv --python 3.12 "$VENV_DIR"
    fi
    "$uv" pip install --python "$VENV_DIR/bin/python" 'mlx-audio[stt]==0.6.13'
    exec "$VENV_DIR/bin/python" -c 'import sys; from huggingface_hub import snapshot_download; snapshot_download(sys.argv[1])' "$MODEL"
fi

if [[ ! -x $VENV_DIR/bin/python ]]; then
    echo 'Run ./scripts/local-stt.sh --install first' >&2
    exit 1
fi
if (( allow_online )); then
    unset HF_HUB_OFFLINE
else
    export HF_HUB_OFFLINE=1
fi
exec "$VENV_DIR/bin/python" "$SERVER_PY" --host 127.0.0.1 --port "$PORT" --model "$MODEL" --parent-pid "$PARENT_PID"
