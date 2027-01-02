#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
export LC_ALL=C

# Core and simulator must stay environment-free, including their tests.
if grep -rnF 'std.sys.Env' pkg/core/src pkg/sim/src; then
    echo 'std.sys.Env is forbidden in core and sim. Pass explicit inputs instead.' >&2
    exit 1
else
    test "$?" -eq 1
fi

scan_sources() {
    # Only grep status 1 means an empty result. Never hide scan errors.
    grep -rE --include='*.blood' --exclude='*_tests.blood' "$@" pkg app || test "$?" -eq 1
}

associated_objects() {
    scan_sources -l 'objc_(get|set)AssociatedObject'
}

env_reads() {
    local path line
    scan_sources -H 'Env\.var|config_env|objectForKey:|stt_setting|brain_var' |
        while IFS=: read -r path line; do
            # A single expression can read several settings.
            while [[ $line =~ BLOODFALL_[A-Z0-9_]+ ]]; do
                printf '%s:%s\n' "$path" "${BASH_REMATCH[0]}"
                line=${line#*"${BASH_REMATCH[0]}"}
            done
        done
}

check_allowlist() {
    local label=$1 scanner=$2 allowed actual added stale
    allowed=$(sort -u)
    actual=$("$scanner" | sort -u)
    added=$(comm -13 <(echo "$allowed") <(echo "$actual"))
    stale=$(comm -23 <(echo "$allowed") <(echo "$actual"))
    if [[ -n $added ]]; then
        printf 'Unapproved %s:\n%s\n' "$label" "$added" >&2
    fi
    if [[ -n $stale ]]; then
        printf 'Remove stale %s allowlist entries:\n%s\n' "$label" "$stale" >&2
    fi
    [[ -z $added && -z $stale ]]
}

# The package manifest declares the FFI getter symbol.
check_allowlist 'objc_getAssociatedObject or objc_setAssociatedObject references' associated_objects <<'EOF'
pkg/macos/package.blood
pkg/macos/src/ax_sys.blood
pkg/macos/src/dl.blood
pkg/macos/src/input_sys.blood
pkg/macos/src/macos.blood
pkg/macos/src/objc_rt.blood
pkg/macos/src/process_slot.blood
pkg/macos/src/stream_sys.blood
EOF

check_allowlist 'BLOODFALL_* reads (use MacConfig instead)' env_reads <<'EOF'
app/blood-fall/src/duplex_omni_host.blood:BLOODFALL_DUPLEX_MODEL
app/blood-fall/src/eval_live.blood:BLOODFALL_LOCAL_MODEL
app/blood-fall/src/eval_live.blood:BLOODFALL_OMLX_KEY
app/blood-fall/src/eval_live.blood:BLOODFALL_OMLX_URL
app/blood-fall/src/main.blood:BLOODFALL_EVAL_CAPTURE
app/blood-fall/src/main.blood:BLOODFALL_TRACE
app/blood-fall/src/walk_host.blood:BLOODFALL_SIM
pkg/macos/src/airpods_stereo.blood:BLOODFALL_AIRPODS_STEREO
pkg/macos/src/audio_sys.blood:BLOODFALL_MIC_MODE
pkg/macos/src/audio_sys.blood:BLOODFALL_MIC_UID
pkg/macos/src/audio_sys.blood:BLOODFALL_PREFER_BUILT_IN
pkg/macos/src/brain.blood:BLOODFALL_API_KEY
pkg/macos/src/brain.blood:BLOODFALL_BASE_URL
pkg/macos/src/brain.blood:BLOODFALL_DISABLE_JEV
pkg/macos/src/brain.blood:BLOODFALL_FAST_MODEL
pkg/macos/src/brain.blood:BLOODFALL_JEV_URL
pkg/macos/src/brain.blood:BLOODFALL_LOCAL
pkg/macos/src/brain.blood:BLOODFALL_LOCAL_BASE_URL
pkg/macos/src/brain.blood:BLOODFALL_LOCAL_MODEL
pkg/macos/src/brain.blood:BLOODFALL_LOCAL_OFF
pkg/macos/src/brain.blood:BLOODFALL_MODEL
pkg/macos/src/brain.blood:BLOODFALL_PLANNER_MODEL
pkg/macos/src/brain.blood:BLOODFALL_USAGE_PROXY_URL
pkg/macos/src/brain_sys.blood:BLOODFALL_LOCAL_MODEL
pkg/macos/src/cloud_stt.blood:BLOODFALL_CLOUD_STT
pkg/macos/src/cloud_stt.blood:BLOODFALL_LOCAL_STT
pkg/macos/src/cloud_stt.blood:BLOODFALL_LOCAL_STT_MODEL
pkg/macos/src/cloud_stt.blood:BLOODFALL_LOCAL_STT_TIMEOUT_MS
pkg/macos/src/cloud_stt.blood:BLOODFALL_LOCAL_STT_URL
pkg/macos/src/cloud_stt.blood:BLOODFALL_STT_MODEL
pkg/macos/src/cloud_stt.blood:BLOODFALL_STT_TIMEOUT_MS
pkg/macos/src/cloud_stt.blood:BLOODFALL_STT_URL
pkg/macos/src/duplex_worker_sys.blood:BLOODFALL_DUPLEX_CHILD_AUDIO
pkg/macos/src/duplex_worker_sys.blood:BLOODFALL_DUPLEX_CHILD_TOKEN2WAV
pkg/macos/src/duplex_worker_sys.blood:BLOODFALL_DUPLEX_CHILD_TTS
pkg/macos/src/duplex_worker_sys.blood:BLOODFALL_DUPLEX_CHILD_VISION
pkg/macos/src/duplex_worker_sys.blood:BLOODFALL_MINICPM_TOKEN2WAV_DIR
pkg/macos/src/duplex_worker_sys.blood:BLOODFALL_MINICPM_TTS_GGUF
pkg/macos/src/duplex_worker_sys.blood:BLOODFALL_NEURAL_TTS
pkg/macos/src/local_omni_model.blood:BLOODFALL_DUPLEX_MODEL
pkg/macos/src/local_omni_model.blood:BLOODFALL_MINICPM_GGUF
pkg/macos/src/local_omni_model.blood:BLOODFALL_MINICPM_VISION_GGUF
pkg/macos/src/local_venus_model.blood:BLOODFALL_DUPLEX_CHILD
pkg/macos/src/local_venus_model.blood:BLOODFALL_DUPLEX_CHILD_AUDIO
pkg/macos/src/local_venus_model.blood:BLOODFALL_DUPLEX_CHILD_VISION
pkg/macos/src/local_venus_model.blood:BLOODFALL_VENUS_GGUF
pkg/macos/src/local_venus_model.blood:BLOODFALL_VENUS_MAX_PIXELS
pkg/macos/src/local_venus_model.blood:BLOODFALL_VENUS_MMPROJ
pkg/macos/src/mac_config.blood:BLOODFALL_FENCE_SHADOW
pkg/macos/src/mac_config.blood:BLOODFALL_NO_PASTE
pkg/macos/src/mac_config.blood:BLOODFALL_SIM
pkg/macos/src/mac_config.blood:BLOODFALL_SKYCUA_CASCADE
pkg/macos/src/mac_config.blood:BLOODFALL_SKYCUA_DIR
pkg/macos/src/mac_config.blood:BLOODFALL_SKYCUA_MAX_PIXELS
pkg/macos/src/mac_config.blood:BLOODFALL_SKYCUA_PRECISION
pkg/macos/src/mac_config.blood:BLOODFALL_TIMELINE_OFF
pkg/macos/src/omni_vision_metal.blood:BLOODFALL_FORCE_METAL3
pkg/macos/src/prefs_sys.blood:BLOODFALL_SIM
pkg/macos/src/shortcut_store.blood:BLOODFALL_SIM
pkg/macos/src/skycua_model.blood:BLOODFALL_DUPLEX_CHILD
pkg/macos/src/sound_sys.blood:BLOODFALL_SIM_CONTROL
pkg/macos/src/sound_sys.blood:BLOODFALL_SOUNDS
pkg/macos/src/speaker_sys.blood:BLOODFALL_SIM
pkg/macos/src/speech_sys.blood:BLOODFALL_SIM
pkg/macos/src/speech_sys.blood:BLOODFALL_SIM_CONTROL
pkg/macos/src/speech_sys.blood:BLOODFALL_STREAM_DIR
pkg/macos/src/speech_sys.blood:BLOODFALL_TTS
pkg/macos/src/stream_sys.blood:BLOODFALL_HISTORY
pkg/macos/src/stream_sys.blood:BLOODFALL_RECORD_SENSE
pkg/macos/src/stream_sys.blood:BLOODFALL_STREAM
pkg/macos/src/transcribe_asr.blood:BLOODFALL_ASR_BACKEND
pkg/macos/src/transcribe_sys.blood:BLOODFALL_LANGUAGE
pkg/macos/src/transcribe_vad.blood:BLOODFALL_VAD_BACKEND
pkg/macos/src/ui_shortcut.blood:BLOODFALL_SIM
pkg/macos/src/ui_sim.blood:BLOODFALL_SIM
pkg/macos/src/ui_sim.blood:BLOODFALL_SIM_CMD
pkg/macos/src/ui_sim.blood:BLOODFALL_SIM_CONTROL
pkg/macos/src/ui_sim.blood:BLOODFALL_SIM_EVENTS
pkg/macos/src/ui_sim.blood:BLOODFALL_SIM_TOKEN
pkg/macos/src/ui_sys.blood:BLOODFALL_SIM
pkg/macos/src/ui_voice.blood:BLOODFALL_AMBIENT_GATE
pkg/macos/src/ui_voice.blood:BLOODFALL_LOCAL
pkg/macos/src/ui_voice.blood:BLOODFALL_LOCAL_BASE_URL
pkg/macos/src/ui_voice.blood:BLOODFALL_LOCAL_OFF
pkg/macos/src/ui_voice.blood:BLOODFALL_VOICE_SPEC_STATS
pkg/macos/src/voice_stream_probe.blood:BLOODFALL_STREAM_DIR
EOF
