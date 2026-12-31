#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

guard=1
sandbox=1
installed=0
db=${BLOOD_DB:-/tmp/bf-db-pb-harness}
while (($#)); do
    case $1 in
        --skip-symbol-guard) guard=0 ;;
        --installed) installed=1 ;;
        --no-sandbox) sandbox=0 ;;
        --db) db=${2:?Expected a Blood database directory}; shift ;;
        *) echo "Usage: $0 [--installed] [--skip-symbol-guard] [--no-sandbox] [--db DIR]" >&2; exit 2 ;;
    esac
    shift
done

if ((guard)); then
    sources=$(find pkg app tests -type f \( -name '*.m' -o -name '*.mm' -o -name '*.c' -o -name '*.h' -o -name '*.swift' -o -name '*.py' -o -name '*.metal' -o -name '*.metallib' \))
    if [[ -n $sources ]]; then
        printf 'Found non-Blood sources:\n%s\n' "$sources" >&2
        exit 1
    fi
    for manifest in pkg/{core,sim}/package.blood; do
        if ! grep -Eq '^[[:space:]]*caps:[[:space:]]*\[\][[:space:]]*$' "$manifest" || grep -Fq '.Net' "$manifest"; then
            echo "Expected caps: [] and no .Net in $manifest" >&2
            exit 1
        fi
    done
    binary=dist/BloodFall.app/Contents/MacOS/BloodFall
    if ((installed)) || [[ ! -x $binary ]]; then binary=$HOME/Applications/BloodFall.app/Contents/MacOS/BloodFall; fi
    exports=$(nm -gU "$binary" | awk '$2 == "T" {print $3}')
    weak=$(nm -gmU "$binary" | awk '/weak/ {print $NF}')
    for symbol in bf_audio_vpio_cb bf_ax_observer_cb bf_lid_cb bf_capture_{content,image}_done \
                  bf_stream_{sample,stopped,error_done} bf_input_tap_{cb,thread} bf_panel_{key,constrain} bf_hud_{action,draw,voice,warm,prefetch} \
                  bf_transcribe_abort_cb bf_transcribe_log_cb; do
        if ! grep -Fxq "_$symbol" <<<"$exports" || grep -Fxq "_$symbol" <<<"$weak"; then
            echo "Missing strong text symbol $symbol in $binary" >&2
            exit 1
        fi
    done
fi

if ((installed)); then
    BLOOD_FALL_TRANSCRIBE_LIB="$HOME/Applications/BloodFall.app/Contents/Frameworks/libtranscribe.dylib"
else
    BLOOD_FALL_TRANSCRIBE_LIB="$PWD/build/vendor/libtranscribe.dylib"
fi
if [[ ! -r $BLOOD_FALL_TRANSCRIBE_LIB ]]; then
    echo "Missing transcription library: $BLOOD_FALL_TRANSCRIBE_LIB" >&2
    exit 1
fi
export BLOOD_FALL_TRANSCRIBE_LIB BLOODFALL_CLOUD_STT=0

BLOODFALL_STREAM_DIR=$(mktemp -d /tmp/bf-voice-stream.XXXXXXXX)
export BLOODFALL_STREAM_DIR
trap 'rm -rf "$BLOODFALL_STREAM_DIR"' EXIT

(
    cd "$BLOODFALL_STREAM_DIR"
    speech() {
        say -v Samantha -o "$1.aiff" "$2"
        afconvert -f WAVE -d LEF32@16000 -c 1 "$1.aiff" "$1.wav"
    }
    speech arcane_shot 'arcane shot'
    speech open_2048_now 'open 2048 now'
    speech what_am_i_doing 'what am I doing right now'
    speech delete_ads 'delete the ads using inspect element'
    speech stop_and_run 'Stop, arcane shot'
    speech left 'left'
    speech down 'down'

    /usr/bin/perl <<'PERL'
use strict;
use warnings;
my $pad = "\0" x (16000 * 4);
my %pcm;
for my $file (glob '*.wav') {
    open my $wav, '<:raw', $file or die "$file: $!";
    seek $wav, 12, 0 or die $!;
    # WAVE headers vary. Read each RIFF chunk up to the audio payload.
    while (read($wav, my $header, 8) == 8) {
        my ($id, $size) = unpack 'a4V', $header;
        if ($id eq 'data') {
            die "Invalid PCM in $file" unless $size && $size % 4 == 0 && read($wav, my $data, $size) == $size;
            $file =~ s/\.wav$//;
            $pcm{$file} = $data;
            last;
        }
        seek $wav, $size + ($size % 2), 1 or die $!;
    }
    die "Missing PCM in $file" unless exists $pcm{$file};
}
$pcm{arcane_shot_quiet} = pack 'f<*', map { $_ * 0.08 } unpack 'f<*', $pcm{arcane_shot};
$pcm{silence} = '';
srand 42;
$pcm{noise} = pack 'f<*', map { rand(0.016) - 0.008 } 1..32000;
$pcm{concat} = join $pad, @pcm{qw(left arcane_shot open_2048_now)};
for my $name (keys %pcm) {
    open my $out, '>:raw', "$name.f32" or die "$name: $!";
    print {$out} $pad, $pcm{$name}, $pad or die $!;
    close $out or die $!;
}
PERL
)

log="$BLOODFALL_STREAM_DIR/probe.log"
probe=(blood --db "$db" run --offline fall.macos.voice_stream_probe)
if ((sandbox)); then
    SANDBOX_PROFILE='(version 1)(allow default)(deny network*)'
    # Require EPERM from Perl itself, not a refused connection or a sandbox startup error.
    # shellcheck disable=SC2016 # Perl owns $s and $!.
    if control=$(LC_ALL=C sandbox-exec -p "$SANDBOX_PROFILE" /usr/bin/perl -MIO::Socket::INET -e '
        my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => 9, Proto => "tcp", Timeout => 1) or die $!; exit 0' 2>&1) ||
        [[ $control != 'Operation not permitted at -e line '* ]]; then
        echo "Expected sandbox to deny localhost TCP connect: ${control:-connect succeeded}" >&2
        exit 1
    fi
    probe=(sandbox-exec -p "$SANDBOX_PROFILE" "${probe[@]}")
else
    echo "offline proof: skipped (--no-sandbox)" >&2
fi
"${probe[@]}" 2>&1 | tee "$log"

# Match parse_asr_backend_pref without Bash 4 case conversion. Keep internal spaces.
pref=$(printf '%s' "${BLOODFALL_ASR_BACKEND:-}" | tr '[:upper:]' '[:lower:]')
pref=${pref#"${pref%%[![:space:]]*}"}
pref=${pref%"${pref##*[![:space:]]}"}
case $pref in
    whisper-lite|whisper_lite|whisper|lite) stt=whisper-lite ;;
    auto) stt='(qwen3-asr|whisper-lite)' ;;
    *) stt=qwen3-asr ;;
esac
for backend in vad=silero "stt=$stt"; do
    if ! grep -Exq "$backend" "$log"; then
        echo "Expected $backend" >&2
        exit 1
    fi
done
if ! awk '
    /^FAIL / { failed = 1 }
    /^PASS / && $3 ~ /^(10ms|100ms|random)$/ && !seen[$2, $3]++ { passed++ }
    END { exit (failed || passed != 33) }
' "$log"; then
    echo 'Expected all 33 voice streaming scenarios to pass' >&2
    exit 1
fi
