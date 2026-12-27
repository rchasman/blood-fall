#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

guard=1
installed=0
db=${BLOOD_DB:-/tmp/bf-db-pb-harness}
while (($#)); do
    case $1 in
        --skip-symbol-guard) guard=0 ;;
        --installed) installed=1 ;;
        --db) db=${2:?Expected a Blood database directory}; shift ;;
        *) echo "Usage: $0 [--installed] [--skip-symbol-guard] [--db DIR]" >&2; exit 2 ;;
    esac
    shift
done

if ((guard)); then
    sources=$(find pkg app tests -type f \( -name '*.m' -o -name '*.mm' -o -name '*.c' -o -name '*.h' -o -name '*.swift' \))
    if [[ -n $sources ]]; then
        printf 'Found non-Blood sources:\n%s\n' "$sources" >&2
        exit 1
    fi
    binary=dist/BloodFall.app/Contents/MacOS/BloodFall
    if ((installed)) || [[ ! -x $binary ]]; then binary=$HOME/Applications/BloodFall.app/Contents/MacOS/BloodFall; fi
    exports=$(nm -gU "$binary" | awk '$2 == "T" {print $3}')
    weak=$(nm -gmU "$binary" | awk '/weak/ {print $NF}')
    for symbol in bf_ane_stream_cb bf_audio_vpio_cb bf_ax_observer_cb bf_capture_{content,image}_done \
                  bf_stream_{sample,stopped,error_done} bf_input_tap_{cb,thread} bf_panel_{key,constrain} bf_hud_{action,draw,voice,warm,prefetch}; do
        if ! grep -Fxq "_$symbol" <<<"$exports" || grep -Fxq "_$symbol" <<<"$weak"; then
            echo "Missing strong text symbol $symbol in $binary" >&2
            exit 1
        fi
    done
fi

export BLOODFALL_STREAM_DIR=/tmp/bf-voice-stream-$$
mkdir "$BLOODFALL_STREAM_DIR"
sidecar_pid=''
cleanup() {
    if [[ -n $sidecar_pid ]]; then
        kill "$sidecar_pid" 2>/dev/null || true
        wait "$sidecar_pid" 2>/dev/null || true
    fi
    rm -rf "$BLOODFALL_STREAM_DIR"
}
trap cleanup EXIT

if [[ -z ${BLOODFALL_LOCAL_STT_URL:-} ]]; then
    ./scripts/local-stt.sh --port 18091 --parent-pid $$ &
    sidecar_pid=$!
    deadline=$((SECONDS + 30))
    health="$BLOODFALL_STREAM_DIR/health.json"
    until status=$(curl -s --noproxy '*' --max-time 1 -o "$health" -w '%{http_code}' http://127.0.0.1:18091/health) && [[ $status == 200 ]]; do
        if ! kill -0 "$sidecar_pid" 2>/dev/null; then
            echo 'Qwen ASR exited before it was ready.' >&2
            exit 1
        fi
        if ((SECONDS >= deadline)); then
            echo 'Qwen ASR was not ready on port 18091 within 30 seconds.' >&2
            exit 1
        fi
        sleep 0.2
    done
    if [[ $(plutil -extract parent_pid raw "$health") != "$$" ]]; then
        echo 'Another service is using port 18091.' >&2
        exit 1
    fi
    export BLOODFALL_LOCAL_STT_URL="http://127.0.0.1:18091/v1/audio/transcriptions"
fi

/usr/bin/python3 - "$BLOODFALL_STREAM_DIR" <<'PY'
from pathlib import Path
from random import Random
from subprocess import run
import struct, sys, wave

root = Path(sys.argv[1])
pad = [0.0] * 16000

def save(name, samples):
    (root / (name + '.f32')).write_bytes(struct.pack(f'<{len(samples)}f', *samples))

def speech(name, text):
    aiff, wav = root / 'speech.aiff', root / 'speech.wav'
    run(['say', '-v', 'Samantha', '-o', aiff, text], check=True)
    run(['afconvert', '-f', 'WAVE', '-d', 'LEI16@16000', '-c', '1', aiff, wav], check=True)
    with wave.open(str(wav), 'rb') as audio:
        assert (audio.getframerate(), audio.getnchannels(), audio.getsampwidth()) == (16000, 1, 2)
        data = audio.readframes(audio.getnframes())
    aiff.unlink()
    wav.unlink()
    samples = [x / 32768 for x, in struct.iter_unpack('<h', data)]
    save(name, pad + samples + pad)
    return samples

arcane = speech('arcane_shot', 'arcane shot')
save('arcane_shot_quiet', pad + [x * 0.08 for x in arcane] + pad)
opening = speech('open_2048_now', 'open 2048 now')
speech('what_am_i_doing', 'what am I doing right now')
speech('delete_ads', 'delete the ads using inspect element')
speech('stop_and_run', 'Stop, arcane shot')
left = speech('left', 'left')
speech('down', 'down')
save('silence', pad + pad)
rng = Random(42)
save('noise', pad + [rng.uniform(-0.008, 0.008) for _ in range(32000)] + pad)
save('concat', pad + left + pad + arcane + pad + opening + pad)
PY

blood --db "$db" run fall.macos.voice_stream_probe 2>&1 | tee "$BLOODFALL_STREAM_DIR/probe.log"
if ! grep -q '^stt=qwen3-asr$' "$BLOODFALL_STREAM_DIR/probe.log"; then
    echo 'Expected local Qwen3-ASR backend' >&2
    exit 1
fi
