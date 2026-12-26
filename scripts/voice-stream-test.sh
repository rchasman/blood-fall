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
    forbidden='_sileroSpeech|endSilence|isNoiseTranscript|isInstantVoiceCommand|isClosedReflexCommand|isStopWord|isVoiceStop|voiceWords|hasExplicitVoiceAction|pausedForSleep|voiceSessionWanted|voiceStopped'
    if grep -nE "$forbidden" pkg/macos/csrc/*.{m,h}; then
        echo 'Found obsolete Objective-C voice logic' >&2
        exit 1
    else
        [[ $? == 1 ]] || exit 1
    fi
    binary=dist/BloodFall.app/Contents/MacOS/BloodFall
    if ((installed)) || [[ ! -x $binary ]]; then binary=$HOME/Applications/BloodFall.app/Contents/MacOS/BloodFall; fi
    exports=$(nm -gU "$binary" | awk '$2 == "T" {print $3}')
    weak=$(nm -gmU "$binary" | awk '/weak/ {print $NF}')
    for symbol in bf_voice_{open,feed,level,commit_len,take_commit,close,classify} \
                  bf_voice_{spec_len,take_spec,enable_hold,clear_hold,rewrite,split_stop,is_incomplete,carry_verb} \
                  bf_hud_{open,event,view,close} bf_ane_{warmup,is_command,stream_cb} \
                  bf_parakeet_{open,transcribe,close}; do
        if ! grep -Fxq "_$symbol" <<<"$exports" || grep -Fxq "_$symbol" <<<"$weak"; then
            echo "Missing strong text symbol $symbol in $binary" >&2
            exit 1
        fi
    done
fi

export BLOODFALL_STREAM_DIR=/tmp/bf-voice-stream-$$
mkdir "$BLOODFALL_STREAM_DIR"
trap 'rm -rf "$BLOODFALL_STREAM_DIR"' EXIT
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
speech('self_correct', 'Open Chrome, actually Safari')
speech('stop_and_run', 'Stop, arcane shot')
left = speech('left', 'left')
speech('down', 'down')
save('silence', pad + pad)
rng = Random(42)
save('noise', pad + [rng.uniform(-0.008, 0.008) for _ in range(32000)] + pad)
save('concat', pad + left + pad + arcane + pad + opening + pad)
PY

blood --db "$db" run fall.macos.voice_stream_probe 2>&1 | tee "$BLOODFALL_STREAM_DIR/probe.log"
if ! grep -Eq '^(stt=parakeet|whisper_backend_init_gpu: using MTL[0-9]+ backend)' "$BLOODFALL_STREAM_DIR/probe.log"; then
    echo 'Expected local Parakeet or Metal Whisper backend' >&2
    exit 1
fi
