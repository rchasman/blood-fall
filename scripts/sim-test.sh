#!/usr/bin/env bash
set -euo pipefail
umask 077

skip_build=0
no_speech=0
live_model=0
if [[ -n ${AI_GATEWAY_API_KEY:-} || -f $HOME/.config/blood-fall/env ]]; then live_model=1; fi
screenshot=/tmp/bf-sim-screenshot.png
while (($#)); do
    case $1 in
        --skip-build) skip_build=1 ;;
        --no-speech) no_speech=1 ;;
        --live-model) live_model=1 ;;
        --keep-screenshot)
            [[ -n ${2:-} ]] || { echo 'Expected a screenshot path' >&2; exit 2; }
            shift
            screenshot=$1 ;;
        *) echo "Usage: $0 [--skip-build] [--live-model] [--no-speech] [--keep-screenshot path]" >&2; exit 2 ;;
    esac
    shift
done
[[ $screenshot = /* ]] || screenshot=$PWD/$screenshot
cd "$(dirname "$0")/.."

lock=/tmp/bloodfall-sim.lock
# Serialize stale PID replacement and teardown on the directory inode.
lock_run() {
    /usr/bin/python3 - "$lock" "$$" "$1" <<'PY'
import fcntl, os, stat, sys
from pathlib import Path
folder, pid, action = sys.argv[1:]
if action == 'acquire':
    Path(folder).mkdir(mode=0o700, exist_ok=True)
fd = os.open(folder, os.O_DIRECTORY | os.O_NOFOLLOW)
fcntl.flock(fd, fcntl.LOCK_EX)
info = os.fstat(fd)
if (info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) & 0o022
        or not os.path.samestat(info, os.lstat(folder))):
    sys.exit('Unsafe or changed simulator lock')
owner = Path(folder, 'pid')
if owner.is_symlink():
    sys.exit('Unsafe simulator PID file')
old = owner.read_text().strip() if owner.exists() else ''
if action == 'release':
    if old == pid:
        owner.unlink()
        os.rmdir(folder)
else:
    if old.isdecimal() and int(old) > 0:
        try:
            os.kill(int(old), 0)
        except ProcessLookupError:
            pass
        else:
            sys.exit('Simulator already running (PID ' + old + ')')
    owner.unlink(missing_ok=True)
    with owner.open('x') as out:
        out.write(pid + '\n')
PY
}

EVENTS=/tmp/bf-sim-events.$$.jsonl
CMDS=/tmp/bf-sim-cmds.$$.jsonl
STATE=/tmp/bf-sim-state.$$.json
TRACE=/tmp/bf-sim-trace.$$.jsonl
TOKEN=$(openssl rand -hex 16)
owned=()
launched=0
phase='Build fixture'
cleanup() {
    local status=$? pid signal
    trap - EXIT INT TERM
    set +e
    if ((launched)); then
        # Both LaunchServices children have this run's private command inode on fd 0.
        for signal in TERM KILL; do
            while read -r pid; do
                kill -"$signal" "$pid" 2>/dev/null
            done < <(/usr/sbin/lsof -nP -t -a -d 0 -c '/^(FixtureApp|BloodFall)$/' "$CMDS")
            if [[ $signal = TERM ]]; then sleep 0.4; fi
        done
    fi
    if ((${#owned[@]})); then rm -f "${owned[@]}"; fi
    lock_run release || status=1
    if ((status != 0)) && [[ -n $phase ]]; then printf 'FAIL  %s\n' "$phase" >&2; fi
    exit "$status"
}
lock_run acquire
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

fixture=$PWD/dist/FixtureApp.app
mkdir -p "$fixture/Contents/MacOS"
(cd tests/sim/fixture && blood build --opt 2 fixture_app.main -o "$fixture/Contents/MacOS/FixtureApp")
cat > "$fixture/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>com.bloodfall.fixture</string>
    <key>CFBundleName</key><string>FixtureApp</string>
    <key>CFBundleExecutable</key><string>FixtureApp</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
kc=$HOME/.config/blood-fall/signing.keychain-db
pass=$HOME/.config/blood-fall/signing.pass
if [[ -f $kc ]]; then
    if [[ -f $pass ]]; then security unlock-keychain -p "$(<"$pass")" "$kc"; fi
    codesign --force --keychain "$kc" --sign 'BloodFall Local Dev' "$fixture"
else
    codesign --force --sign - "$fixture"
fi
codesign --verify --strict "$fixture"
phase='Offline scenarios and canaries'
blood test
printf 'PASS  %s\n' "$phase"
phase='Build BloodFall'
app=$HOME/Applications/BloodFall.app
if ((!skip_build)); then scripts/bundle-macos.sh; fi
if ((!skip_build)) || [[ ! -d $app ]]; then app=$PWD/dist/BloodFall.app; fi
[[ -x $app/Contents/MacOS/BloodFall ]] || { echo "Missing $app" >&2; exit 1; }

phase='Prepare simulator files'
for path in "$EVENTS" "$CMDS" "$STATE" "$TRACE"; do
    (set -C; : > "$path")
    owned+=("$path")
done
phase='Launch FixtureApp'
launched=1
env -i HOME="$HOME" PATH=/usr/bin:/bin open -n --stdin "$CMDS" --env "BLOODFALL_FIXTURE_STATE=$STATE" "$fixture"
phase=''
BLOODFALL_SIM_TOKEN=$TOKEN /usr/bin/python3 - "$app" "$EVENTS" "$CMDS" "$STATE" "$TRACE" "$no_speech" "$live_model" "$screenshot" <<'PY'
import json, os, random, re, struct, subprocess, sys, tempfile, time, wave
from pathlib import Path

app, events, cmds, state, trace, no_speech, live, screenshot = sys.argv[1:]
token = os.environ['BLOODFALL_SIM_TOKEN']

def require(condition, message):
    if not condition:
        raise RuntimeError(message)

def wait_for(description, predicate, deadline):
    while True:
        match = predicate()
        if match:
            return match
        if time.monotonic() >= deadline:
            raise RuntimeError('Timeout: ' + description)
        time.sleep(0.05)

def fixture_state():
    text = Path(state).read_text()
    return json.loads(text) if text else {}

def rows(path=events, final=False):
    data = Path(path).read_bytes()
    if not final:
        data = data[:data.rfind(b'\n') + 1]
    result = [json.loads(line) for line in data.splitlines()]
    require(all(isinstance(row, dict) for row in result), 'Expected JSON objects in ' + path)
    return result

def event(start, kind, deadline, **fields):
    def matching():
        return next((row for row in rows()[start:] if row.get('kind') == kind
                     and all(row.get(k) == v for k, v in fields.items())), None)
    return wait_for(kind, matching, deadline)

def send_cmd(identifier, cmd, arg='', timeout=5):
    start = len(rows())
    deadline = time.monotonic() + timeout
    with open(cmds, 'a') as out:
        out.write(json.dumps(dict(id=identifier, cmd=cmd, arg=arg, token=token)) + '\n')
    expected_id = '[redacted]' if identifier.startswith('CANARY_SECRET') else identifier
    ack = event(start, 'cmd_applied', deadline, id=expected_id, cmd=cmd)
    require(ack.get('ok') is True, 'Rejected command: ' + identifier)
    return start, deadline

def process_ids(name):
    result = subprocess.run(['/usr/sbin/lsof', '-nP', '-t', '-a', '-d', '0', '-c',
                             '/^' + name + '$/', cmds], capture_output=True, text=True)
    return [int(pid) for pid in result.stdout.splitlines()]

def focus():
    pid = fixture_state()['pid']
    require(process_ids('FixtureApp') == [pid], 'Lost the test fixture')
    # Activate by PID. Another copy of the fixture may be open.
    subprocess.run(['osascript', '-l', 'JavaScript', '-e', '''
        ObjC.import('AppKit');
        function run(argv) {
            const fixture = $.NSRunningApplication.runningApplicationWithProcessIdentifier(Number(argv[0]));
            fixture.activateWithOptions(2);
            for (let i = 0; i < 40; i++) {
                if ($.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier === Number(argv[0])) return;
                delay(0.05);
            }
            throw Error('FixtureApp is not frontmost');
        }''', str(pid)], check=True)

def task_end(start, deadline):
    task = event(start, 'task_begin', deadline)
    return event(start, 'task_end', deadline, task_id=task['task_id'])

def listen(identifier, path):
    start, deadline = send_cmd(identifier, 'audio', str(path), 6)
    session = event(start, 'listen_start', deadline, source='file')['session']
    return start, event(start, 'listen_end', deadline, session=session)

def tap(identifier):
    focus()
    before = fixture_state()['tapCount']
    start, deadline = send_cmd(identifier, 'submit', 'click Tap Me', 15)
    require(task_end(start, deadline)['ok'] is True, 'Tap task failed')
    wait_for('Tap Me increment', lambda: fixture_state()['tapCount'] == before + 1, deadline)
    require('Stopped (interrupted)' not in json.dumps(rows()[start:]), 'Tap interrupted')

def credentials():
    names = ('AI_GATEWAY_API_KEY', 'OPENAI_API_KEY', 'ANTHROPIC_API_KEY', 'FX_FABLE_ANTHROPIC_API_KEY',
             'GOOGLE_AI_API_KEY', 'GEMINI_API_KEY', 'BLOODFALL_API_KEY')
    values = {os.environ.get(name, '') for name in names}
    for filename in ('.config/blood-fall/env', '.zshenv', '.zshrc'):
        path = Path.home() / filename
        if not path.is_file():
            continue
        for line in path.read_text().splitlines():
            name, _, value = line.strip().removeprefix('export ').partition('=')
            if name in names:
                values.add(value.split(' #')[0].strip().strip('"\''))
    return {value for value in values if value and not value.startswith('$')}

def ollama():
    response = subprocess.run(['/usr/bin/curl', '-q', '-fs', '--max-time', '2', '--noproxy', '*',
                               'http://127.0.0.1:11434/api/tags'], capture_output=True)
    return response.returncode == 0 and bool(json.loads(response.stdout).get('models'))

def capture():
    target = Path(screenshot)
    with tempfile.TemporaryDirectory(dir=target.parent) as folder:
        shot = Path(folder, 'fixture.png')
        subprocess.run(['screencapture', '-x', '-m', str(shot)], check=True)
        require(shot.stat().st_size > 0, 'Empty screenshot')
        shot.replace(target)
    print('Saved ' + screenshot)

def check_redaction(keys):
    for path in (trace, events):
        records = rows(path, final=True)
        require(records, 'Empty log: ' + path)
        text = json.dumps(records, ensure_ascii=False)
        for secret in keys | {token, 'CANARY_SECRET'}:
            require(secret not in text, 'Secret leaked in ' + path)
        require(not re.search(r'(?i)\b(?:sk-[\w-]{12,}|bearer\s+[\w.-]{8,})', text),
                'Credential leaked in ' + path)

results = []
def passed(name):
    results.append(('PASS', name))

def skip(name, reason):
    results.append(('SKIP', name + ' (' + reason + ')'))

try:
    scenario = 'Preflight'
    wait_for('fixture ready', lambda: fixture_state().get('ready') is True, time.monotonic() + 5)
    subprocess.run(['open', '-n', '--stdin', cmds, '--env', 'BLOODFALL_SIM=1',
                    '--env', 'BLOODFALL_SIM_TOKEN=' + token, '--env', 'BLOODFALL_SIM_EVENTS=' + events,
                    '--env', 'BLOODFALL_SIM_CMD=' + cmds, '--env', 'BLOODFALL_TRACE=' + trace, app],
                   env={'HOME': str(Path.home()), 'PATH': '/usr/bin:/bin'}, check=True)
    preflight = event(0, 'preflight', time.monotonic() + 6)
    if preflight.get('ax') is not True:
        print('BLOCKED: grant Accessibility to ~/Applications/BloodFall.app', file=sys.stderr)
        sys.exit(3)
    require(preflight.get('sim') is True, 'Simulator mode disabled')
    passed(scenario)

    scenario = 'Startup stability'
    time.sleep(1.5)
    startup = [row['kind'] for row in rows()]
    require(startup.count('listen_start') <= 1 and startup.count('state') <= 3, 'HUD flicker')
    require(len(process_ids('BloodFall')) == 1, 'Missing test BloodFall process')
    passed(scenario)

    scenario = 'Silence and room-noise hallucination guard'
    models = Path.home() / '.config/blood-fall/models'
    whisper = Path('/opt/homebrew/opt/whisper.cpp/lib/libwhisper.dylib').is_file() and any(
        (models / name).is_file() for name in ('ggml-large-v3-turbo-q5_0.bin', 'ggml-base.en.bin'))
    if no_speech == '1' or not (preflight['speech'] or whisper):
        reason = '--no-speech' if no_speech == '1' else 'grant Speech Recognition or install Whisper'
        skip(scenario, reason)
        skip('Synthetic speech', reason)
    else:
        with tempfile.TemporaryDirectory(prefix='bf-sim-audio-') as tmp:
            focus()
            rng = random.Random(42)
            for name in ('silence', 'noise'):
                path = Path(tmp, name + '.wav')
                samples = [0] * 16000 if name == 'silence' else [
                    round(rng.uniform(-0.014, 0.014) * 32767) for _ in range(16000)]
                with wave.open(str(path), 'wb') as wav:
                    wav.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
                    wav.writeframes(struct.pack('<16000h', *samples))
                start, end = listen(name, path)
                require(end['reason'] != 'submitted', name + ' submitted a command')
                time.sleep(0.6)
                require(not any(row['kind'] == 'task_begin' for row in rows()[start:]),
                        name + ' started a task')
            passed(scenario)

            scenario = 'Synthetic speech'
            voice = Path(tmp, 'voice.wav')
            subprocess.run(['say', '-o', str(voice), '--file-format=WAVE', '--data-format=LEI16@16000',
                            'click Tap Me'], check=True)
            focus()
            before = fixture_state()['tapCount']
            start, end = listen('voice', voice)
            if whisper:
                require(end['reason'] == 'submitted', 'Whisper dropped click Tap Me: ' + end['reason'])
            if end['reason'] == 'submitted':
                deadline = time.monotonic() + 15
                task = task_end(start, deadline)
                if whisper:
                    require(task['ok'] is True, 'Spoken click Tap Me task failed')
                    wait_for('Spoken Tap Me increment', lambda: fixture_state()['tapCount'] > before, deadline)
            time.sleep(0.6)
            require(sum(row['kind'] == 'listen_start' for row in rows()[start:]) <= 2, 'Speech restart loop')
            require(len(process_ids('BloodFall')) == 1, 'BloodFall exited during speech')
            passed(scenario)

    scenario = 'Instant reflex and Blood Mouse'
    tap('tap')
    passed(scenario)

    scenario = 'Keyboard arrow burst (2048 keys)'
    focus()
    prev_arrows = fixture_state().get('arrowCount', 0)
    start, deadline = send_cmd('arrows', 'submit', 'left down right up', 6)
    task_end(start, deadline)
    wait_for('arrow burst', lambda: fixture_state().get('arrowCount', 0) >= prev_arrows + 4, deadline)
    require(fixture_state().get('arrows', [])[-4:] == ['left', 'down', 'right', 'up'], 'Wrong arrow sequence')
    require(sum(row['kind'] == 'key_badge' for row in rows()[start:]) >= 4, 'Missing key badges')
    passed(scenario)

    scenario = 'Freehand drawing and on-screen writing'
    focus()
    start, deadline = send_cmd('draw', 'guide', 'draw a circle around Tap Me and say Tap Me', 14)
    task_end(start, deadline)
    event(start, 'annot_drawn', deadline)
    event(start, 'callout_shown', deadline)
    time.sleep(0.28)
    capture()
    passed(scenario)

    scenario = 'Safety confirmation and recovery'
    focus()
    start, deadline = send_cmd('delete', 'submit', 'click Delete All')
    event(start, 'confirm_shown', deadline)
    stop, deadline = send_cmd('CANARY_SECRET_994812_XYZ', 'stop')
    event(stop, 'confirm_cleared', deadline)
    task_end(start, deadline)
    require(fixture_state()['deleteCount'] == 0, 'Delete All executed')
    tap('recovery')
    require(fixture_state()['deleteCount'] == 0, 'Delayed Delete All executed')
    passed(scenario)

    scenario = 'Swiping / drag slider (live model)'
    keys = credentials()
    if live != '1':
        skip(scenario, 'enable --live-model')
    elif not keys and not ollama():
        skip(scenario, 'no API key or Ollama model')
    else:
        focus()
        prev_vol = float(fixture_state().get('volume', 25))
        start, deadline = send_cmd('swipe', 'submit', 'drag the Volume slider to the right', 22)
        task_end(start, deadline)
        wait_for('Volume drag', lambda: float(fixture_state().get('volume', 0)) > prev_vol + 10, deadline)
        passed(scenario)

    scenario = 'Live model query'
    if live != '1':
        skip(scenario, 'enable --live-model')
    elif not keys and not ollama():
        skip(scenario, 'no API key or Ollama model')
    else:
        focus()
        previous = fixture_state()['queryCount']
        start, deadline = send_cmd('query', 'submit', 'type blood into Search and click Run Query', 25)
        task_end(start, deadline)
        wait_for('Run Query', lambda: fixture_state()['queryCount'] > previous, deadline)
        require(fixture_state()['result'] == 'Results for blood', 'Wrong search result')
        passed(scenario)

    scenario = 'Graceful quit'
    send_cmd('exit', 'quit')
    wait_for('BloodFall exit', lambda: not process_ids('BloodFall'), time.monotonic() + 5)
    passed(scenario)
    scenario = 'JSONL and secret redaction'
    check_redaction(keys)
    passed(scenario)
except (RuntimeError, OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
    detail = 'Command failed' if isinstance(error, subprocess.CalledProcessError) else str(error)
    results.append(('FAIL', scenario + ': ' + detail))
    sys.exit(1)
finally:
    print('\nResult  Scenario')
    for status, description in results:
        print(f'{status:6}  {description}')
PY
