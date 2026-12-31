'use strict';

function initPage() {
  const get = selector => document.querySelector(selector);
  const byId = id => document.getElementById(id);
  const pressed = button => button.getAttribute('aria-pressed') === 'true';
  const press = (button, state) => button.setAttribute('aria-pressed', String(state));

  for (const copy of document.querySelectorAll('.copy')) {
    let timer;
    const reset = () => {
      clearTimeout(timer);
      copy.classList.remove('stamp');
      copy.textContent = 'copy';
    };
    copy.closest('.install')?.addEventListener('click', event => {
      if (event.target.matches('[role=tab]')) reset();
    });
    copy.onclick = async () => {
      const command = copy.parentElement.querySelector('span:not([hidden])');
      reset();
      try {
        await navigator.clipboard.writeText(command.textContent);
        if (command.hidden) return;
        copy.textContent = 'copied';
        copy.classList.add('stamp');
        timer = setTimeout(reset, 1380);
      } catch {
        window.getSelection().selectAllChildren(command);
        copy.textContent = '⌘C';
      }
    };
  }

  const video = get('video');
  const play = byId('play-film');
  play.onclick = async () => {
    video.muted = false;
    video.controls = true;
    try {
      await video.play();
    } catch {
      play.textContent = 'retry film';
      play.hidden = false;
      window.bloodfallFluid?.setVideoPlaying(false);
    }
  };
  video.onplaying = () => {
    play.hidden = true;
    window.bloodfallFluid?.setVideoPlaying(true);
  };
  video.onpause = () => window.bloodfallFluid?.setVideoPlaying(false);
  video.onended = () => {
    window.bloodfallFluid?.setVideoPlaying(false);
    video.controls = false;
    play.textContent = 'play film ▸';
    play.hidden = false;
    video.load();
  };

  for (const list of document.querySelectorAll('[role=tablist]')) {
    const tabs = [...list.querySelectorAll('[role=tab]')];
    function select(tab) {
      for (const item of tabs) {
        const active = item === tab;
        item.setAttribute('aria-selected', String(active));
        item.tabIndex = active ? 0 : -1;
        const panel = byId(item.getAttribute('aria-controls'));
        item.id = `${panel.id}-tab`;
        panel.setAttribute('aria-labelledby', item.id);
        panel.hidden = !active;
      }
    }
    for (const [index, tab] of tabs.entries()) {
      tab.onclick = () => {
        select(tab);
        if (list.closest('#verify')) replay();
      };
      tab.onkeydown = event => {
        const next = { ArrowRight: index + 1, ArrowLeft: index - 1, Home: 0, End: tabs.length - 1 }[event.key];
        if (next === undefined) return;
        event.preventDefault();
        const target = tabs[(next + tabs.length) % tabs.length];
        target.focus();
        target.click();
      };
    }
    select(list.querySelector('[aria-selected=true]'));
  }

  const { stage } = window.bloodfallGpuSims;
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const clamp01 = n => Math.max(0, Math.min(1, n));

  function report(output, text, alarm = false) {
    if (output.textContent !== text) output.textContent = text;
    output.classList.toggle('alarm', alarm);
  }

  let pinEnd, researchEnd, yielded = false, elapsed = 0;
  const desktop = stage('background', ms => {
    elapsed = ms;
    const pinMs = Math.max(0, (pinEnd ?? 0) - ms);
    const researchMs = Math.max(0, (researchEnd ?? 0) - ms);
    if (pinEnd !== undefined) {
      const typed = 'gravity'.slice(0, Math.floor((2000 - pinMs) / 130));
      const actions = ['AX · click', `type: ${typed}`, 'scroll', '✓ saved'];
      report(byId('pin-action'), actions[Math.floor((3000 - pinMs) / 1000)]);
    }
    if (researchEnd !== undefined) report(byId('research-time'), researchMs ? `0:0${Math.ceil(researchMs / 1000)}` : 'Ready');
    return [yielded, { pinMs, researchMs }];
  });
  function work(message) {
    report(byId('drive'), message);
    if (pinEnd !== undefined) pinEnd = Math.max(0, pinEnd - elapsed);
    if (researchEnd !== undefined) researchEnd = Math.max(0, researchEnd - elapsed);
    elapsed = 0;
    desktop(Math.max(pinEnd ?? 0, researchEnd ?? 0, 550));
  }
  byId('pin-window').onclick = () => {
    pinEnd = elapsed + 3000;
    yielded = false;
    work('AX · CGWindowID 123 · click, type, scroll');
  };
  byId('yield-drive').onclick = () => {
    yielded = true;
    work('mouse moved · input_epoch changed · foreground drive yielded');
  };
  byId('research').onclick = () => {
    researchEnd = elapsed + 3000;
    work('background research · keep working in Editor');
  };

  const steps = ['watch the apple fall', 'follow the force arrow', 'multiply mass by gravity'];
  let lesson = 1, drawing = 'idle', packed = false;
  const illustrate = stage('draws', ms => {
    const blocked = drawing === 'leak' && ms >= 520;
    report(byId('proxy'), blocked ? 'SRCDOC + DEAD PROXY BLOCKED' : 'srcdoc · SOCKSv5 127.0.0.1:1', blocked);
    if (drawing === 'leak') report(byId('lesson'), blocked ? 'fetch() · blocked before leaving the mini-app' : 'fetch() → dead proxy', blocked);
    if (drawing === 'pack') report(byId('lesson'), ms < 720 ? 'layout_labels · separating labels' : 'layout_labels · 8 labels · 0 overlap');
    return [drawing, { packed, lesson }];
  });
  function guide(step, mode) {
    lesson = step;
    drawing = mode;
    byId('step').textContent = step;
    report(byId('lesson'), `${step} / 3 · ${steps[step - 1]}`);
    illustrate(1500);
  }
  byId('animate').onclick = () => guide(1, 'draw');
  byId('guide').onclick = () => guide(lesson % 3 + 1, 'guide');
  byId('pack').onclick = () => {
    packed = true;
    drawing = 'pack';
    illustrate(720);
  };
  const sandboxFrame = document.createElement('iframe');
  sandboxFrame.hidden = true;
  sandboxFrame.sandbox = 'allow-scripts';
  byId('leak').onclick = () => {
    sandboxFrame.srcdoc = `<meta http-equiv="Content-Security-Policy" content="connect-src 'none'">
      <script>
        fetch('https://example.invalid/', { signal: AbortSignal.abort() })
          .catch(() => parent.postMessage('blocked', '*'));
      </script>`;
    byId('draws').append(sandboxFrame);
  };
  window.addEventListener('message', event => {
    if (!sandboxFrame.isConnected || event.source !== sandboxFrame.contentWindow || event.data !== 'blocked') return;
    sandboxFrame.remove();
    drawing = 'leak';
    illustrate(1100);
  });

  const media = byId('media');
  const voices = [...document.querySelectorAll('[data-score]')];
  let selected;
  const pulse = stage('voice', ms => {
    const score = Number(selected?.dataset.score ?? .89);
    const admitted = score >= Number(byId('floor').textContent);
    const hit = ms >= 720;
    const passed = hit && admitted;
    if (!selected) return ['idle', pressed(media)];
    byId('destination').classList.toggle('active', passed);
    const destination = passed ? 'SHARE PR #482' : 'PR #482';
    if (byId('destination').textContent !== destination) byId('destination').textContent = destination;
    if (!hit) report(byId('admission'), `matching voiceprint · ${score}`);
    else report(byId('admission'), admitted ? 'ADMITTED · SHARE PR #482' : `BLOCKED · ${score} < ${byId('floor').textContent}`, !admitted);
    return [admitted ? 'admit' : 'reject', pressed(media)];
  });
  for (const button of voices) button.onclick = () => {
    selected = button;
    for (const voice of voices) press(voice, voice === button);
    byId('score').textContent = `${button.textContent.split(':')[0].toUpperCase()} · ${button.dataset.score}`;
    pulse(1600);
  };
  media.onclick = () => {
    press(media, !pressed(media));
    media.querySelector('b').textContent = pressed(media) ? 'on' : 'off';
    byId('floor').textContent = pressed(media) ? '0.48' : '0.42';
    pulse(selected ? 1600 : 0);
  };

  let preference;
  const airlock = stage('memory', ms => {
    const rejected = preference?.key === 'screen';
    if (!preference) return ['idle'];
    if (rejected && ms >= 360) report(byId('saved'), 'NOT HEARD · REJECTED', true);
    else if (!rejected && ms >= 900) {
      const { key, value } = preference;
      if (byId(key).textContent !== value) byId(key).textContent = value;
      report(byId('saved'), `SAVED · ${key} → ${value} · 0600`);
    } else report(byId('saved'), rejected ? 'screen text · checking origin' : '.Heard · opening mic door');
    return [rejected ? 'reject' : 'admit'];
  });
  function send(key, value) {
    preference = { key, value };
    airlock(1450);
  }
  byId('spoken').onclick = () => send('calendar', 'Outlook');
  byId('injection').onclick = () => send('screen');
  byId('cycle-calendar').onclick = () => send('calendar', byId('calendar').textContent === 'Apple' ? 'Outlook' : 'Apple');
  byId('cycle-editor').onclick = () => send('editor', byId('editor').textContent === 'Zed' ? 'Cursor' : 'Zed');

  const hold = byId('hold');
  const taint = byId('taint');
  let sandbox = 'idle';
  const race = stage('codemode', ms => {
    const racing = sandbox === 'race';
    const clicks = racing ? Math.floor(ms / 200) : 0;
    const done = racing ? Math.floor(24 * clamp01(ms / 142)) : 0;
    const blocked = sandbox === 'blocked';
    const locked = blocked && !hold.hidden;
    byId('target').hidden = racing || sandbox === 'idle';
    if (racing || sandbox === 'idle') {
      const label = `${clicks} ${clicks === 1 ? 'click' : 'clicks'}`;
      if (byId('clicks').textContent !== label) byId('clicks').textContent = label;
      const time = `${racing ? Math.min(Math.floor(ms), 142) : 142} ms`;
      if (byId('elapsed').textContent !== time) byId('elapsed').textContent = time;
      report(byId('url'), racing ? `${done}/24 files · 142 ms · 0 clicks · 0 API keys` : '0 clicks · 0 API keys');
      return [sandbox];
    }
    if (sandbox === 'approved') {
      report(byId('url'), 'APPROVED · simulated URL only');
    } else if (sandbox === 'blocked' && (locked || ms >= 450)) {
      hold.hidden = false;
      report(byId('url'), 'GRANT TAINTED · BLOCKED · hold Tab to approve', true);
    } else if (sandbox === 'blocked') report(byId('url'), 'script output · opening URL');
    return [sandbox, locked];
  });
  byId('race').onclick = () => {
    sandbox = 'race';
    hold.hidden = true;
    race(4800);
  };
  taint.onclick = () => {
    sandbox = 'blocked';
    hold.hidden = true;
    taint.focus({ preventScroll: true });
    race(1000);
  };
  let approval;
  function startHold() {
    if (sandbox !== 'blocked' || hold.hidden) return;
    clearTimeout(approval);
    sandbox = 'holding';
    report(byId('url'), 'GRANT TAINTED · keep holding to approve');
    race(800);
    approval = setTimeout(() => {
      if (sandbox !== 'holding') return;
      sandbox = 'approved';
      hold.hidden = true;
      race(0);
    }, 800);
  }
  function release() {
    clearTimeout(approval);
    if (sandbox !== 'holding') return;
    sandbox = 'blocked';
    race(0);
  }
  hold.onpointerdown = event => {
    hold.setPointerCapture(event.pointerId);
    startHold();
  };
  hold.onlostpointercapture = release;
  taint.onkeydown = event => {
    if (event.key === 'Tab' && !event.shiftKey && !event.repeat) startHold();
  };
  hold.onkeydown = event => {
    if (event.key === ' ' || event.key === 'Enter') {
      event.preventDefault();
      if (!event.repeat) startHold();
    }
  };
  window.addEventListener('keyup', event => {
    if (['Tab', ' ', 'Enter'].includes(event.key)) release();
  });
  window.addEventListener('blur', release);
  hold.onblur = release;
  new IntersectionObserver(([entry]) => {
    if (!entry.isIntersecting) release();
  }).observe(byId('codemode'));

  const trace = stage('verify', ms => {
    const proved = byId('bug').hidden;
    const changed = ms >= 650;
    const stopped = proved && ms >= 1020;
    const landed = !proved && ms >= 1300;
    const result = get('#verify [role=tabpanel]:not([hidden]) output');
    if (stopped) report(result, 'PROVED · 29/29 VM PROOFS · 0 VIOLATIONS');
    else if (landed) report(result, 'CORRUPTION · STALE CLICK LANDED', true);
    else report(result, changed ? 'mouse moved · epoch 8' : 'mint Permit · epoch 7');
    return [proved ? 'proved' : 'bug'];
  });
  function replay() { trace(1800); }
  byId('replay').onclick = replay;
  replay();

  const toggle = byId('mic');
  const hint = byId('mic-hint');
  const idleLabel = toggle.textContent;
  const idleHint = hint.textContent;
  function setDemoActive(active) {
    press(toggle, active);
    toggle.textContent = active ? 'stop voice demo' : idleLabel;
    hint.textContent = active ? 'say "play film", "run race", or point & ask "what is this?"' : idleHint;
  }
  const pill = byId('bf-hud-pill');
  const status = byId('bf-mission');
  const overlay = byId('bf-ink-overlay');
  const capsules = Array.from({ length: 12 }, () => document.createElement('i'));
  byId('bf-wave').append(...capsules);
  const audioOnly = 'Mic live (voice tearing active)';
  let session, notice, missionFrame;

  function showStatus(label) {
    clearTimeout(notice);
    status.textContent = label;
    pill.hidden = false;
  }

  function clearMission() {
    cancelAnimationFrame(missionFrame);
    overlay.setAttribute('hidden', '');
    overlay.classList.remove('fading');
    overlay.querySelector('text').textContent = '';
    window.bloodfallFluid?.setMissionState('idle');
  }

  function stopMic() {
    const current = session;
    session = null;
    clearTimeout(notice);
    clearMission();
    pill.hidden = true;
    setDemoActive(false);
    if (!current) return;
    cancelAnimationFrame(current.frame);
    clearTimeout(current.restart);
    clearTimeout(current.interimTimer);
    current.recognition?.stop();
    for (const track of current.stream?.getTracks() ?? []) track.stop();
    current.context?.close();
    for (const bar of capsules) bar.style.removeProperty('height');
    window.bloodfallFluid?.setVoiceBands(0, 0, 0, 0, 0, false);
  }

  function listen(current) {
    const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
    function fallback(reason = audioOnly) {
      current.recognition = null;
      clearTimeout(current.interimTimer);
      if (session === current) showStatus(reason);
    }
    if (!Recognition) return fallback();
    let retries = 0;
    let lastHandled = '';
    let lastHandledAt = 0;
    function dispatch(text) {
      const norm = text.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
      if (!norm) return;
      if (norm === lastHandled && performance.now() - lastHandledAt < 1800) return;
      if (runVoiceCommand(text)) {
        lastHandled = norm;
        lastHandledAt = performance.now();
      }
    }
    function start() {
      if (session !== current || !current.recognition) return;
      try {
        current.recognition.start();
      } catch (err) {
        if (err && err.name === 'InvalidStateError') return;
        fallback();
      }
    }
    try {
      current.recognition = new Recognition();
    } catch {
      return fallback();
    }
    const recognition = current.recognition;
    recognition.continuous = true;
    recognition.interimResults = true;
    recognition.lang = 'en-US';
    recognition.onstart = () => { retries = 0; };
    recognition.onresult = event => {
      if (session !== current || !current.recognition) return;
      let interim = '';
      for (let i = event.resultIndex; i < event.results.length; i++) {
        const chunk = event.results[i][0].transcript;
        if (event.results[i].isFinal) {
          clearTimeout(current.interimTimer);
          dispatch(chunk);
        } else {
          interim += chunk;
        }
      }
      const clean = interim.trim();
      if (clean) {
        showStatus(`"${clean.slice(-34)}"`);
        clearTimeout(current.interimTimer);
        current.interimTimer = setTimeout(() => {
          if (session === current) dispatch(clean);
        }, 420);
      }
    };
    recognition.onerror = event => {
      if (event.error === 'no-speech') return;
      if (event.error === 'aborted' || event.error === 'audio-capture') {
        if (++retries <= 3) return;
      }
      if (event.error === 'network') return fallback('Speech API blocked (mic FFT live)');
      fallback();
    };
    recognition.onend = () => {
      if (session === current && current.recognition) current.restart = setTimeout(start, 320);
    };
    start();
  }

  function analyse(current) {
    const { context, stream } = current;
    const analyser = context.createAnalyser();
    analyser.fftSize = 512;
    analyser.smoothingTimeConstant = 0.55;
    context.createMediaStreamSource(stream).connect(analyser);
    const spectrum = new Uint8Array(analyser.frequencyBinCount);
    const samples = new Float32Array(analyser.fftSize);
    const bin = hz => Math.ceil(hz * analyser.fftSize / context.sampleRate);
    function band(from, to) {
      const start = bin(from);
      const end = Math.min(spectrum.length, Math.max(start + 1, bin(to)));
      return () => {
        let sum = 0;
        for (let i = start; i < end; i++) sum += spectrum[i];
        return sum / (255 * (end - start));
      };
    }
    const low = band(80, 250), lowMid = band(250, 700);
    const hiMid = band(700, 2200), high = band(2200, 6000);
    const edge = i => 80 + 5920 * (i / capsules.length) ** 1.65;
    const channels = capsules.map((_, i) => band(edge(i), edge(i + 1)));
    let noiseFloor = 0.014;
    function update() {
      analyser.getByteFrequencyData(spectrum);
      analyser.getFloatTimeDomainData(samples);
      const rms = Math.sqrt(samples.reduce((sum, sample) => sum + sample * sample, 0) / samples.length);
      const b0 = low(), b1 = lowMid(), b2 = hiMid(), b3 = high();
      if (rms < noiseFloor * 1.6) {
        noiseFloor = Math.max(0.008, Math.min(0.045, noiseFloor * 0.96 + rms * 0.04));
      }
      const gate = Math.max(0.020, noiseFloor * 2.6);
      const excess = Math.max(0, rms - gate);
      const level = clamp01((excess * 9.5) ** 1.45);
      const speaking = level > 0.03;
      window.bloodfallFluid?.setVoiceBands(b0, b1, b2, b3, level, speaking);
      for (const [i, bar] of capsules.entries()) {
        const energy = channels[i]();
        const height = level * Math.min(24, 28 * energy);
        bar.style.height = `${3 + height}px`;
      }
      current.frame = requestAnimationFrame(update);
    }
    update();
  }

  async function startMic() {
    const current = {};
    session = current;
    setDemoActive(true);
    showStatus('Starting mic');
    try {
      current.context = new AudioContext();
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
      });
      if (current !== session) {
        for (const track of stream.getTracks()) track.stop();
        return;
      }
      current.stream = stream;
      for (const track of stream.getTracks()) track.onended = () => {
        if (session === current) stopMic();
      };
      await current.context.resume();
      if (current !== session) return;
      analyse(current);
      showStatus('Listening');
      listen(current);
    } catch (error) {
      if (session !== current) return;
      stopMic();
      showStatus(error.name === 'NotAllowedError' ? 'Mic permission denied' : 'Mic unavailable');
      notice = setTimeout(stopMic, 3200);
    }
  }
  toggle.onclick = () => session ? stopMic() : startMic();
  byId('bf-stop').onclick = stopMic;
  window.addEventListener('pagehide', stopMic);

  function annotate(target, message) {
    const [circle, arrow] = overlay.querySelectorAll('path');
    const note = overlay.querySelector('g');
    const text = overlay.querySelector('text');
    const backing = overlay.querySelector('rect');
    overlay.removeAttribute('hidden');
    text.textContent = 'M';
    const advance = text.getComputedTextLength();
    const limit = Math.max(1, Math.floor((innerWidth - 40) / advance));
    const lines = [];
    for (let offset = 0; offset < message.length;) {
      const remaining = message.slice(offset);
      const space = remaining.lastIndexOf(' ', limit - 1);
      const count = remaining.length > limit && space > 0 ? space + 1 : limit;
      const span = document.createElementNS(overlay.namespaceURI, 'tspan');
      span.setAttribute('x', 10);
      span.setAttribute('y', 6 + 23 * lines.length);
      lines.push({ span, offset, content: remaining.slice(0, count) });
      offset += count;
    }
    text.replaceChildren(...lines.map(line => line.span));
    const width = Math.ceil(Math.max(...lines.map(line => line.content.length)) * advance) + 20;
    const extra = (lines.length - 1) * 23;
    backing.setAttribute('width', width);
    backing.setAttribute('height', 34 + extra);
    let previous, anchor;
    return ms => {
      const rect = target.getBoundingClientRect();
      if (rect.width) anchor = { x: rect.left + rect.width / 2, y: rect.top + scrollY + rect.height / 2, w: rect.width, h: rect.height };
      if (!anchor) return;
      const { x, y, w, h } = anchor;
      const cy = y - scrollY;
      const position = [x, cy, w, h, innerWidth, innerHeight].join();
      if (previous !== position) {
        previous = position;
        const rx = Math.min(w / 2 + 13, x - 5, innerWidth - x - 5);
        const ry = h / 2 + 9;
        const points = Array.from({ length: 101 }, (_, i) => {
          const a = i * .066 - 2.1;
          const dx = rx * Math.cos(a) + 1.7 * Math.sin(a * 5);
          const dy = ry * Math.sin(a) + 1.6 * Math.cos(a * 4) - 3 * Math.cos(a);
          return `${x + dx},${cy + dy}`;
        });
        circle.setAttribute('d', `M${points.join(' L')}`);
        const side = x < innerWidth / 2 ? 1 : -1;
        const above = cy - ry > 160 + extra;
        const inside = !above && cy + ry > innerHeight - 90 - extra;
        const direction = above || inside ? -1 : 1;
        const tipY = inside ? Math.min(innerHeight, cy + ry) - 8 : cy + direction * (ry + 5);
        const left = Math.max(8, Math.min(innerWidth - width - 8, x + side * 110 - width / 2));
        const startX = Math.max(left + 12, Math.min(left + width - 12, x + side * 76));
        const startY = tipY + direction * 39;
        const noteY = startY + direction * 22 - (direction < 0 ? extra : 0);
        note.setAttribute('transform', `translate(${left} ${Math.max(20, Math.min(innerHeight - 20 - extra, noteY))})`);
        arrow.setAttribute('d', `M${startX},${startY} Q${x},${startY} ${x},${tipY} m-6,${direction * 11} l6,${-direction * 11} 9,${direction * 9}`);
      }
      const length = motion.matches ? message.length : Math.max(0, Math.floor((ms - 280) / 30));
      for (const { span, offset, content } of lines) {
        const line = content.slice(0, Math.max(0, length - offset));
        if (span.textContent !== line) span.textContent = line;
      }
      note.style.visibility = length ? 'visible' : 'hidden';
    };
  }

  const routes = [
    [/\b(?:background hands|pin (?:the )?window)\b/, '#pin-window', 'Pinning window 123', 'Your cursor stays yours.'],
    [/\bguide\b/, '#guide', 'Advancing the guide', 'One step at a time.'],
    [/\b(?:draws?|mini ?app)\b/, '#animate', 'Drawing gravity', 'Watch the apple fall.'],
    [/\b(?:pause|stop (?:the )?(?:video|film))\b/, 'video', 'Pausing launch film', 'Freeze frame.', () => video.pause()],
    [/\b(?:play|watch) (?:the )?(?:launch )?(?:film|video)\b/, '#play-film', 'Playing launch film', 'Roll the film.'],
    [/\b(?:co ?worker|delete prod(?:uction)?)\b/, '[data-score="0.14"]', 'Testing coworker hijack', 'Nice try. Prod lives.'],
    [/\b(?:room video|send (?:500|five hundred))\b/, '[data-score="0.19"]', 'Testing room video', 'Keep the $500.'],
    [/\b(?:your voice|share)\b/, '[data-score="0.89"]', 'Matching your voice', 'That’s your PR.'],
    [/\b(?:inject(?:ion)?|evil)\b/, '#injection', 'Blocking screen injection', 'Screens can’t speak.'],
    [/\b(?:memory|outlook|calendar)\b/, '#spoken', 'Saving calendar preference', 'Outlook it is.'],
    [/\b(?:exfiltrate|taint(?:ed)?)\b/, '#taint', 'Locking tainted output', 'No way out.'],
    [/\b(?:code ?mode|race|sandbox)\b/, '#race', 'Running CodeMode race', '24 files. Zero clicks.'],
    [/\bbug\b/, '#bug-tab', 'Replaying stale click', 'One click too late.'],
    [/\b(?:model check(?:ing)?|verify|proof|proved)\b/, '#proved-tab', 'Checking the proof', 'Stale click denied.'],
    [/\b(?:pure ?blood)\b/, '#pure .pure-proof', 'Showing 100% PureBlood proof', 'Zero C, Obj-C, Swift, or Python.', null],
    [/\b(?:splash|explode|splatter|poke|triple click|(?:click|hit|tap|smack|smash|press|pop|burst|slap|shoot) (?:the )?(?:blood|logo|drop(?:let)?|emblem|orb|blob|it))\b/, '#poke', 'Splattering the hero', 'Mind the spray.', () => window.bloodfallFluid?.splash(3)],
    [/\b(?:clone|copy|install)\b/, '#close .copy', 'Copying clone command', 'One fresh clone.'],
    [/\bfavou?rite colou?r\b/, '#mic', 'Picking a color', 'Sanguine. Blood type O-.', null],
    [/\b(?:fast|benchmarks?|speed|local)\b/, '#fast .chart:not([hidden])', 'Checking benchmarks', 'Blink and you’ll miss it.', command => {
      const tab = command.match(/\b(local)\b/)?.[0] ?? 'speech';
      byId(`${tab}-tab`).click();
    }],
  ];

  let pointerX, pointerY;
  window.addEventListener('pointermove', event => {
    pointerX = event.clientX;
    pointerY = event.clientY;
  }, { passive: true });
  document.documentElement.addEventListener('pointerleave', () => { pointerX = pointerY = undefined; });

  const descriptions = {
    '#poke': '64-particle liquid ruby. Click to shatter it, hold to pull.',
    '.film': '136 BPM launch film built natively in Blood.',
    '#fast': '76.6 ms Metal ASR, 19.1 ms voiceprint, 273 tok/s local.',
    '#background': 'Pin a window and keep working in the editor.',
    '#draws': 'Draw a diagram, run an offline mini-app or follow a guide.',
    '#voice': 'Pure-Blood Accelerate voiceprint. Blocks calls, videos, and coworkers.',
    '#memory': "Local 0600 preferences.json. Hidden web text can't touch it.",
    '#codemode': 'Sandboxed JXA and shell. Zero network, zero API keys, 142 ms.',
    '#verify': '29 formal VM proofs. Stale epochs never land a click.',
    '#pure': 'Zero C, Obj-C, Swift, or Python. 100% Blood 0.0.27.',
    '.clone-btn': '100% open source MIT. Clone and run on Apple Silicon.',
    '.install': 'Copy the setup prompt for your agent or the git command for Terminal.',
  };
  const replies = [
    [/\bskydive\b/, 'Faster, local-first, 100% open source, zero C or Python.'],
    [/\b(?:internet|offline|local)\b/, 'Runs 100% offline on Apple Metal. Hybrid only if you want it.'],
    [/\b(?:garlic|daylight|vampire)\b/, 'Keep garlic and daylight away. Strictly O-negative.'],
    [/\bblood type\b/, 'O-negative. Universal giver, runs every Mac app.'],
    [/\b(?:how big|size)\b/, '8.9 MB signed app. Models download separately.'],
    [/\bwho made\b/, 'Built by Roey in 100% pure Blood 0.0.27.'],
    [/\b(?:hello|hi|hey)\b/, 'Listening. Point at anything and ask, or smash the blood.'],
  ];
  function pointAndAsk(command, asking) {
    const selectors = Object.keys(descriptions);
    const hit = pointerX === undefined ? null : document.elementFromPoint(pointerX, pointerY);
    const pointed = hit?.closest(selectors.join(','));
    const visible = [...document.querySelectorAll('section h2, #poke, .film, #close .clone-btn')]
      .map(element => ({ element, rect: element.getBoundingClientRect() }))
      .filter(({ rect }) => rect.bottom > 0 && rect.top < innerHeight)
      .sort((a, b) => Math.abs(a.rect.top + a.rect.bottom - innerHeight) - Math.abs(b.rect.top + b.rect.bottom - innerHeight));
    const target = pointed ?? visible[0]?.element ?? get('h1');
    const selector = selectors.find(key => target.closest(key));
    const answer = replies.find(([pattern]) => pattern.test(command))?.[1];
    const fallback = `Heard '${command.slice(0, 25)}'. Point at a simulator or say 'run race' or 'splash'.`;
    const message = asking ? descriptions[selector] ?? 'Voice and text control for Mac apps. Written in Blood.' : answer ?? fallback;
    return { target, message };
  }

  function runVoiceCommand(transcript) {
    const command = transcript.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
    if (/^(?:please )?stop(?: listening)?(?: please)?$/.test(command)) { stopMic(); return true; }
    const scroll = command.match(/\b(?:(?:scroll|go) (down|up)|(?:go |back )?to (?:the )?(top|bottom|hero)|\b(hero|top)\b)\b/);
    if (!command) return false;
    const question = /\b(?:what (?:is|s) (?:this|that)|whats (?:this|that)|explain)\b/.test(command);
    const localQuestion = /\blocal\b/.test(command) && /\b(?:is|does|can|work|run|offline|internet)\b/.test(command);
    const route = !question && !localQuestion && routes.find(([pattern]) => pattern.test(command));
    clearMission();
    window.bloodfallFluid?.setMissionState('think');
    const behavior = motion.matches ? 'instant' : 'smooth';
    let target, message, action;
    if (scroll && !route) {
      const [, direction, edge, bare] = scroll;
      const dest = edge ?? bare;
      showStatus(direction ? `Scrolling ${direction}` : dest === 'bottom' ? 'Scrolling to bottom' : 'Going to hero');
      if (direction) window.scrollBy({ top: innerHeight * (direction === 'up' ? -.8 : .8), behavior });
      else window.scrollTo({ top: dest === 'bottom' ? document.body.scrollHeight : 0, behavior });
    } else if (!route) {
      ({ target, message } = pointAndAsk(command, question));
      showStatus('Point and ask');
    } else {
      const [, selector, label, note, perform] = route;
      showStatus(label);
      const control = get(selector);
      target = control === play && play.hidden ? video : control;
      message = note;
      if (perform) action = () => perform(command);
      else if (perform === undefined) action = () => control.click();
      if (target.matches('h1, #poke')) window.scrollTo({ top: 0, behavior });
      else target.scrollIntoView({ behavior, block: 'center' });
    }
    const fadeAt = Math.max(3200, 1900 + (message?.length ?? 0) * 30);
    let lastY = scrollY, settled = performance.now(), started, draw;
    function frame(now) {
      if (lastY !== scrollY) {
        settled = now;
        lastY = scrollY;
      }
      if (started === undefined && (motion.matches || now - settled >= 100)) {
        started = now;
        window.bloodfallFluid?.setMissionState('act');
        if (target) draw = annotate(target, message);
      }
      if (started !== undefined) {
        const elapsed = now - started;
        draw?.(elapsed);
        if (action && (motion.matches || elapsed >= 560)) {
          action();
          action = null;
        }
        if (elapsed >= fadeAt) overlay.classList.add('fading');
        if (elapsed >= fadeAt + 320) {
          clearMission();
          showStatus(session && !session.recognition ? audioOnly : 'Listening');
          return;
        }
      }
      missionFrame = requestAnimationFrame(frame);
    }
    missionFrame = requestAnimationFrame(frame);
    return true;
  }
  if (new URLSearchParams(location.search).has('qa')) window.__bfVoiceQa = { run: runVoiceCommand };
}

initPage();
