#!/usr/bin/env bash
set -euo pipefail
umask 077

seed=''
check=0
while (($#)); do
    case $1 in
        --fresh) seed='' ;;
        --regression) seed=20261227 ;;
        --seed) seed=${2:?Expected a uint32 seed}; shift ;;
        --self-check) check=1 ;;
        *) echo "Usage: $0 [--fresh | --regression | --seed NUMBER] [--self-check]" >&2; exit 2 ;;
    esac
    shift
done
if [[ -z $seed ]]; then seed=$(python3 -c 'import secrets; print(secrets.randbits(32))'); fi
if [[ ! $seed =~ ^(0|[1-9][0-9]{0,9})$ ]] || ((seed > 4294967295)); then
    echo 'Expected a uint32 seed' >&2
    exit 2
fi

tmp=$(mktemp -d)
server=''
cleanup() {
    if [[ -n $server ]]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
mkdir "$tmp/site"
cp "$(dirname "$0")/random-bench.html" "$tmp/site/"
python3 - "$tmp/site" >"$tmp/port" <<'PY' &
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import sys

class Handler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

with ThreadingHTTPServer(('127.0.0.1', 0), partial(Handler, directory=sys.argv[1])) as server:
    print(server.server_port, flush=True)
    server.serve_forever()
PY
server=$!
for ((i=0; i<200; i++)); do
    if [[ -s $tmp/port ]]; then break; fi
    kill -0 "$server"
    sleep 0.05
done
read -r port <"$tmp/port" || { echo 'Server failed to start' >&2; exit 1; }
url="http://127.0.0.1:$port/random-bench.html?seed=$seed"
printf '%s\n' "$url"
if (( ! check )); then
    wait "$server"
    exit 0
fi

chrome=${CHROME_BIN:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
# Use Chrome's private DevTools pipe so no debugging port or browser profile is shared.
node --input-type=module - "$chrome" "$tmp/profile" "$url" <<'JS'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
const [chrome, profile, url] = process.argv.slice(2)
const child = spawn(chrome, ['--headless', '--no-first-run', '--disable-background-networking',
  `--user-data-dir=${profile}`, '--remote-debugging-pipe', 'about:blank'],
  {stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe']})
const exited = once(child, 'exit')
const timeout = setTimeout(() => child.kill('SIGKILL'), 20000)
let id = 0
let errors = 0
let sessionId
let buffer = ''
const pending = new Map()
function send(method, params = {}) {
  return new Promise((resolve, reject) => {
    pending.set(++id, {resolve, reject})
    child.stdio[3].write(JSON.stringify({id, sessionId, method, params}) + '\0')
  })
}
child.stdio[4].setEncoding('utf8').on('data', chunk => {
  const packets = (buffer + chunk).split('\0')
  buffer = packets.pop()
  for (const packet of packets) {
    const {id, error, result, method, params} = JSON.parse(packet)
    if (method === 'Page.loadEventFired') child.emit('loaded')
    if (method === 'Runtime.exceptionThrown' || (method === 'Runtime.consoleAPICalled' && params.type === 'error')) errors++
    if (!pending.has(id)) continue
    const request = pending.get(id)
    pending.delete(id)
    if (error) request.reject(new Error(error.message))
    else request.resolve(result)
  }
})
async function check() {
  const {targetId} = await send('Target.createTarget', {url: 'about:blank'})
  ;({sessionId} = await send('Target.attachToTarget', {targetId, flatten: true}))
  await send('Runtime.enable')
  await send('Page.enable')
  const loaded = once(child, 'loaded')
  const {errorText} = await send('Page.navigate', {url})
  if (errorText) throw new Error(errorText)
  await loaded
  const {result} = await send('Runtime.evaluate', {awaitPromise: true, expression: `
    new Promise(resolve => requestAnimationFrame(() => resolve(
      document.querySelector('h1')?.textContent === 'Exact match' &&
      document.querySelectorAll('main button').length === 12 &&
      [...document.querySelectorAll('main button')].every(b => b.getBoundingClientRect().height > 0))))`})
  if (!result.value || errors) throw new Error(`Render check failed; ${errors} JS errors`)
  console.log('Chrome rendered 12 buttons with zero JS errors.')
}
try {
  await Promise.race([check(), exited.then(() => { throw new Error('Chrome exited before the check completed') })])
} finally {
  child.kill()
  await exited
  clearTimeout(timeout)
}
JS
