#!/usr/bin/env python3
"""Loopback Qwen3 transcription service for BloodFall."""

import argparse
import errno
import io
import json
import os
import queue
import re
import select
import signal
import socket
import sys
import tempfile
import threading
import wave
from contextlib import closing
from email.parser import BytesHeaderParser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BODY = 10 * 1024 * 1024


def watch_parent(pid):
    try:
        with closing(select.kqueue()) as kq:
            change = select.kevent(
                pid, filter=select.KQ_FILTER_PROC,
                flags=select.KQ_EV_ADD | select.KQ_EV_ENABLE | select.KQ_EV_ONESHOT,
                fflags=select.KQ_NOTE_EXIT,
            )
            kq.control([change], 0, 0)
            while os.getppid() == pid:
                os.kill(pid, 0)
                if kq.control(None, 1, 0.25):
                    break
    except OSError as exc:
        if exc.errno != errno.ESRCH:
            print('Parent watchdog failed', file=sys.stderr, flush=True)
            os._exit(1)
    os._exit(0)


def parse_form(headers, body):
    boundary = headers.get_boundary()
    if headers.get_content_type() != 'multipart/form-data' or not boundary or len(boundary) > 70:
        raise ValueError
    marker = b'--' + boundary.encode('ascii')
    if not body.startswith(marker + b'\r\n'):
        raise ValueError
    fields = {}
    start = len(marker) + 2
    for match in re.finditer(rb'\r\n' + re.escape(marker) + rb'(--|\r\n)', body):
        raw_headers, sep, data = body[start:match.start()].partition(b'\r\n\r\n')
        if not sep or len(raw_headers) > 8192:
            raise ValueError
        part = BytesHeaderParser().parsebytes(raw_headers)
        name = part.get_param('name', header='Content-Disposition')
        if name in ('file', 'language', 'hotwords'):
            fields[name] = data
        if match[1] == b'--':
            break
        start = match.end()
    else:
        raise ValueError
    if not fields.get('file'):
        raise ValueError
    language = fields.get('language', b'').decode().strip() or 'English'
    raw = fields.get('hotwords', b'').decode().strip()
    words = json.loads(raw) if raw.startswith('[') else re.split(r'[,\r\n]', raw)
    if not isinstance(words, list) or not all(isinstance(word, str) for word in words):
        raise ValueError
    return fields['file'], language, [word.strip() for word in words if word.strip()]


def silence():
    data = io.BytesIO()
    with wave.open(data, 'wb') as wav:
        wav.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
        wav.writeframes(bytes(8000 * 2))
    return data.getvalue()


def transcribe(model, audio, language, hotwords):
    tmp = tempfile.NamedTemporaryFile(suffix='.wav', delete=False)
    try:
        with tmp:
            tmp.write(audio)
        options = {'hotwords': hotwords} if hotwords else {}
        return model.generate(tmp.name, language=language, **options).text.strip()
    finally:
        os.unlink(tmp.name)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, args):
        self.address_family = socket.AF_INET6 if args.host == '::1' else socket.AF_INET
        host = '127.0.0.1' if args.host == 'localhost' else args.host
        super().__init__((host, args.port), Handler)
        self.model_id = args.model
        self.parent_pid = args.parent_pid
        self.state = 'loading'
        self.jobs = queue.Queue(maxsize=4)

    def worker(self):
        try:
            from mlx_audio.stt.utils import load_model
            from tqdm import tqdm

            # Avoid a multiprocessing semaphore and resource tracker on abrupt exit.
            tqdm.set_lock(threading.RLock())
            model = load_model(self.model_id)
            transcribe(model, silence(), 'English', [])
        except Exception as exc:
            self.state = 'failed'
            print(f'Model startup failed: {type(exc).__name__}', file=sys.stderr, flush=True)
            return
        self.state = 'ready'
        print('Qwen ASR ready', file=sys.stderr, flush=True)
        while True:
            self.run_job(model, *self.jobs.get())
            self.jobs.task_done()

    @staticmethod
    def run_job(model, audio, language, words, done, result, disconnected):
        try:
            if not disconnected():
                result['text'] = transcribe(model, audio, language, words)
        except Exception:
            result['error'] = 'Transcription failed'
        finally:
            done.set()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def respond(self, status, payload):
        body = json.dumps(payload, separators=(',', ':')).encode()
        try:
            self.send_response(status)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except ConnectionError:
            pass

    def do_GET(self):
        if self.path != '/health':
            return self.respond(404, {'error': 'Unknown endpoint'})
        state = self.server.state
        self.respond(200 if state == 'ready' else 503, {
            'service': 'bloodfall-qwen-asr', 'protocol': 1, 'model': self.server.model_id,
            'state': state, 'parent_pid': self.server.parent_pid,
        })

    def disconnected(self):
        try:
            return not self.connection.recv(1, socket.MSG_PEEK | socket.MSG_DONTWAIT)
        except BlockingIOError:
            return False
        except OSError:
            return True

    def do_POST(self):
        if 'Origin' in self.headers:
            return self.respond(403, {'error': 'Origin forbidden'})
        if self.path != '/v1/audio/transcriptions':
            return self.respond(404, {'error': 'Unknown endpoint'})
        lengths = self.headers.get_all('Content-Length', [])
        if len(lengths) > 1 or 'Transfer-Encoding' in self.headers:
            return self.respond(400, {'error': 'Invalid framing'})
        raw = self.headers.get('Content-Length', '0')
        if not raw.isascii() or not raw.isdigit():
            return self.respond(400, {'error': 'Invalid length'})
        if len(raw) > 8 or int(raw) > MAX_BODY:
            return self.respond(413, {'error': 'Request too large'})
        if self.server.state != 'ready':
            return self.respond(503, {'error': 'Model unavailable'})
        try:
            audio, language, words = parse_form(self.headers, self.rfile.read(int(raw)))
        except (ValueError, RecursionError):
            return self.respond(400, {'error': 'Invalid multipart form'})
        done = threading.Event()
        result = {}
        try:
            self.server.jobs.put_nowait((audio, language, words, done, result, self.disconnected))
        except queue.Full:
            return self.respond(503, {'error': 'Queue full'})
        done.wait()
        if result:
            self.respond(200 if 'text' in result else 500, result)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--host', choices=('127.0.0.1', 'localhost', '::1'), default='127.0.0.1')
    parser.add_argument('--port', type=int, default=8090)
    parser.add_argument('--model', default='mlx-community/Qwen3-ASR-1.7B-8bit')
    parser.add_argument('--parent-pid', type=int, default=0)
    args = parser.parse_args()
    if not 0 <= args.parent_pid <= 2**31 - 1:
        parser.error('Invalid parent PID')
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: os._exit(0))
    if args.parent_pid:
        threading.Thread(target=watch_parent, args=(args.parent_pid,), daemon=True).start()
    with Server(args) as server:
        print(f'Qwen ASR listening on {server.server_address}', file=sys.stderr, flush=True)
        threading.Thread(target=server.worker, daemon=True).start()
        server.serve_forever()


if __name__ == '__main__':
    main()
