#!/usr/bin/env bash
set -euo pipefail
umask 077

seed=''
mode=canvas
stroke=0
check=0
while (($#)); do
    case $1 in
        --fresh) seed='' ;;
        --mode) mode=${2:?Expected canvas or dom}; shift ;;
        --stroke) stroke=1 ;;
        --seed) seed=${2:?Expected a uint32 seed}; shift ;;
        --self-check) check=1 ;;
        *) echo "Usage: $0 [--mode canvas|dom] [--fresh | --seed NUMBER] [--stroke] [--self-check]" >&2; exit 2 ;;
    esac
    shift
done
if [[ $mode != canvas && $mode != dom ]]; then
    echo 'Expected canvas or dom' >&2
    exit 2
fi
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
cp "$(dirname "$0")/"{grid,stroke}-bench.html "$tmp/site/"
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
base="http://127.0.0.1:$port"
url="$base/grid-bench.html?seed=$seed&mode=$mode&duration=60"
if ((stroke)); then url="$base/stroke-bench.html"; fi
printf '%s\n' "$url"
if (( ! check )); then
    wait "$server"
    exit 0
fi

chrome=${CHROME_BIN:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
# Use Chrome's private DevTools pipe so no debugging port or browser profile is shared.
node --input-type=module - "$chrome" "$tmp/profile" "$base" "$seed" <<'JS'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
const [chrome, profile, base, seed] = process.argv.slice(2)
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
  const canvas = await grid('canvas')
  const dom = await grid('dom')
  if (canvas !== dom) throw new Error('Seeded targets differ between modes')
  await stroke()
  if (errors) throw new Error(`${errors} JS errors`)
  console.log('Canvas, DOM and stroke passed trusted input and synthetic rejection checks with zero JS errors.')
}
async function load(path) {
  const loaded = once(child, 'loaded')
  const {errorText} = await send('Page.navigate', {url: base + path})
  if (errorText) throw new Error(errorText)
  await loaded
  await evaluate('new Promise(resolve => requestAnimationFrame(() => resolve(true)))')
}
async function evaluate(expression) {
  const {result, exceptionDetails} = await send('Runtime.evaluate', {expression, awaitPromise: true, returnByValue: true})
  if (exceptionDetails) throw new Error(exceptionDetails.exception?.description || exceptionDetails.text)
  return result.value
}
function mouse(type, x, y) {
  return send('Input.dispatchMouseEvent', {type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1})
}
async function grid(mode) {
  await load(`/grid-bench.html?seed=${seed}&mode=${mode}&duration=60`)
  const target = `(() => {
    const board = document.querySelector('canvas, #grid')
    const rect = board.getBoundingClientRect()
    const buttons = [...document.querySelectorAll('button')]
    const canvas = board instanceof HTMLCanvasElement
    if (__gridStats.mode !== '${mode}' || __gridStats.seed !== ${seed} ||
        canvas !== ('${mode}' === 'canvas') || buttons.length !== (canvas ? 0 : 256) ||
        rect.width <= 0 || rect.height !== rect.width) throw Error('Invalid board')
    const cells = Array.from({length: 256}, (_, i) => {
      const u = (i % 16 + .5) / 16, v = (Math.floor(i / 16) + .5) / 16
      const x = rect.left + rect.width * u, y = rect.top + rect.height * v
      const cell = document.elementFromPoint(x, y)
      if (cell !== (canvas ? board : buttons[i])) throw Error('Cell out of position')
      const red = canvas ? board.getContext('2d').getImageData(board.width*u, board.height*v, 1, 1).data[0]
                         : Number(getComputedStyle(cell).backgroundColor.match(/\\d+/)[0])
      return {x, y, i, red}
    })
    const hits = cells.filter(c => c.red > 200)
    if (hits.length !== 1) throw Error('Expected one crimson target')
    const {x, y} = hits[0]
    document.elementFromPoint(x, y).dispatchEvent(new MouseEvent('click', {clientX:x, clientY:y, bubbles:true}))
    return hits[0]
  })()`
  const {x, y, i} = await evaluate(target)
  if (await evaluate('__gridStats.correctClicks || __gridStats.wrongClicks')) throw Error('Synthetic click counted')
  await mouse('mousePressed', x, y)
  await mouse('mouseReleased', x, y)
  const next = await evaluate(target)
  if (next.i === i) throw Error('Target did not move')
  await mouse('mousePressed', x, y)
  await mouse('mouseReleased', x, y)
  const stats = await evaluate('__gridStats')
  if (stats.correctClicks !== 1 || stats.wrongClicks !== 1 || stats.errorRate !== .5 ||
      !(stats.clicksPerMin > 0 && stats.elapsedMs > 0 && stats.p50Ms > 0 && stats.p95Ms === stats.p50Ms)) {
    throw Error(`${mode}: ${JSON.stringify(stats)}`)
  }
  return `${i}:${next.i}`
}
async function stroke() {
  await load('/stroke-bench.html')
  const clean = await evaluate(`(() => {
    const canvas = document.querySelector('canvas')
    for (const type of ['pointerdown','pointermove','pointerup','click']) {
      canvas.dispatchEvent(new PointerEvent(type, {bubbles:true}))
    }
    const {moves, down, up, points} = __strokeStats
    return canvas.clientWidth === innerWidth && canvas.clientHeight === innerHeight &&
      moves === 0 && down === 0 && up === 0 && points.length === 0
  })()`)
  if (!clean) throw Error('Stroke render or synthetic input check failed')
  await mouse('mousePressed', 20, 20)
  await mouse('mouseMoved', 80, 80)
  await mouse('mouseReleased', 80, 80)
  const {moves, down, up, points} = await evaluate('__strokeStats')
  if (moves !== 1 || down !== 1 || up !== 1 || points.length !== 3) throw Error('Missing stroke input')
  const red = await evaluate(`document.querySelector('canvas').getContext('2d')
    .getImageData(50 * devicePixelRatio, 50 * devicePixelRatio, 1, 1).data[0]`)
  if (red < 200) throw Error('Missing stroke pixels')
}
try {
  await Promise.race([check(), exited.then(() => { throw new Error('Chrome exited before the check completed') })])
} finally {
  child.kill()
  await exited
  clearTimeout(timeout)
}
JS
