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

  byId('splash-hero').onclick = () => {
    byId('poke').scrollIntoView({ block: 'center', behavior: 'instant' });
    requestAnimationFrame(() => window.bloodfallFluid?.splash(2));
  };

  const BAYER4 = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
  const palette = ['#0a0a0a', '#20060a', '#4a0912', '#8f0f20', '#dc1f3a', '#f2efe9'];
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const clamp01 = n => Math.max(0, Math.min(1, n));
  const progress = (ms, start, duration) => clamp01((ms - start) / duration);

  function pixels(canvas) {
    const ctx = canvas.getContext('2d', { alpha: false });
    const tones = Array.from({ length: 81 }, (_, i) => {
      if (i % 16 === 0) return palette[i / 16];
      const tile = document.createElement('canvas');
      tile.width = tile.height = 4;
      const brush = tile.getContext('2d');
      for (const [j, threshold] of BAYER4.entries()) {
        brush.fillStyle = palette[Math.floor(i / 16) + Number(i % 16 > threshold)];
        brush.fillRect(j % 4, Math.floor(j / 4), 1, 1);
      }
      return ctx.createPattern(tile, 'repeat');
    });
    function rect(x, y, w, h, tone) {
      ctx.fillStyle = tones[Math.round(tone * 16)];
      ctx.fillRect(Math.round(x), Math.round(y), Math.round(w), Math.round(h));
    }
    function disc(x, y, radius, tone) {
      for (let row = -radius; row <= radius; row++) {
        const dx = Math.floor(Math.sqrt(radius * radius - row * row));
        rect(x - dx, y + row, dx * 2 + 1, 1, tone);
      }
    }
    function plate(x, y, w, h, tone) {
      rect(x, y, w, h, tone);
      rect(x + 2, y + 2, w - 4, h - 4, tone * .48);
      rect(x + 4, y + 4, w - 8, h - 8, 0);
      for (const left of [x + 1, x + w - 3]) {
        for (const top of [y + 1, y + h - 3]) rect(left, top, 2, 2, 4.5);
      }
    }
    function sparks(x, y, t, direction = -1) {
      if (t <= 0 || t >= 1) return;
      for (let i = 0; i < 65; i++) {
        const dx = (5 + i * 23 % 60) * Math.sqrt(t) * direction;
        const dy = Math.sin(i * 31) * (12 + i % 40) * t + 22 * t * t;
        rect(x + dx, y + dy, i % 4 + 1, i % 2 + 1, (5 - i % 3) * (1 - t * .8));
      }
    }
    function door(x, y, height, closure) {
      const length = Math.round(4 + (height / 2 - 4) * closure);
      for (const side of [-1, 1]) {
        const edge = y + side * height / 2;
        rect(x - 9, edge, 18, -side * length, 3.25);
        rect(x - 7, edge, 12, -side * length, 1.75);
        for (let i = 0; i < length - 3; i += 5) rect(x - 6, edge - side * i, 10, 2, 3.75);
        rect(x - 10, edge - side * length, 20, side * 3, 4.5);
      }
    }
    function packet(x, y) {
      disc(x, y, 10, 2.5);
      disc(x, y, 7, 4);
      disc(x, y, 4, 4.5);
      rect(x - 3, y - 3, 3, 3, 5);
    }
    function backdrop() {
      rect(0, 0, 320, 130, 0);
      for (let y = 0; y < 130; y += 8) {
        rect(0, y, 320, 8, .75 * Math.abs(y - 64) / 64);
        for (let x = 0; x < 320; x += 8) rect(x, y, 1, 1, 2);
      }
      for (const y of [0, 129]) rect(0, y, 320, 1, 3);
    }
    return { rect, disc, plate, sparks, door, packet, backdrop };
  }

  // Each stage owns one interruptible timeline. Paused time does not count.
  function stage(id, paint) {
    const canvas = get(`#${id} canvas`);
    const art = pixels(canvas);
    let visible = false;
    let frame, last, elapsed = 0, duration = 0;
    function draw(now) {
      if (motion.matches) elapsed = duration;
      else if (last !== undefined) elapsed = Math.min(duration, elapsed + Math.max(0, now - last));
      last = now;
      art.backdrop();
      paint(art, elapsed);
      if (elapsed < duration) frame = requestAnimationFrame(draw);
    }
    function resume() {
      cancelAnimationFrame(frame);
      last = undefined;
      if (visible && !document.hidden) draw(performance.now());
    }
    new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      resume();
    }).observe(canvas);
    document.addEventListener('visibilitychange', resume);
    motion.addEventListener('change', resume);
    art.backdrop();
    paint(art, 0);
    return ms => {
      elapsed = 0;
      duration = ms;
      if (visible && !document.hidden) {
        resume();
      } else {
        art.backdrop();
        paint(art, duration);
      }
    };
  }

  function report(output, text, alarm = false) {
    if (output.textContent !== text) output.textContent = text;
    output.classList.toggle('alarm', alarm);
  }

  const media = byId('media');
  const voices = [...document.querySelectorAll('[data-score]')];
  let selected;
  const pulse = stage('voice', ({ rect, disc, sparks }, ms) => {
    const score = Number(selected?.dataset.score ?? .89);
    const admitted = score >= Number(byId('floor').textContent);
    const hit = ms >= 720;
    const passed = hit && admitted;
    const gate = 176;
    for (let x = 0; x < 320; x += 4) {
      rect(x, 65, 2, 1, 3);
      rect(x, 26, 1, x % 20 ? 2 : 5, 2.75);
      rect(x, 104, 1, x % 20 ? -2 : -5, 2.75);
    }
    for (let r = 26; r > 0; r--) rect(gate - r, 24, 2 * r, 82, 4 * (1 - r / 26) ** 2);
    rect(gate - 1, 24, 2, 82, passed ? 5 : 4.5);
    for (let y = 24; y < 107; y += 8) rect(gate - 5, y, 10, 1, 4.5);
    const center = selected ? 32 + Math.min(ms, 1160) * .2 : 76;
    for (let x = 4; x < 316; x += 2) {
      if (!admitted && x >= gate) break;
      const d = x - center;
      const envelope = Math.exp(-d * d / 1800) * (1 - Number(hit && !admitted) * progress(ms, 720, 150));
      const amplitude = Math.abs(Math.sin(d * .38) * Math.cos(d * .09 + score)) * 34 + 4;
      const h = Math.round(envelope * amplitude);
      if (!h) continue;
      rect(x, 65 - h, 2, 2 * h, 2.5 + 1.5 * envelope);
      rect(x, 65 - h * .55, 1, h * 1.1, 4.75);
    }
    if (!admitted) sparks(gate, 65, progress(ms, 720, 570));
    if (!passed) {
      disc(266, 65, 14, 2.5);
      disc(266, 65, 12, 0);
      rect(261, 64, 11, 3, 4);
    }
    if (!selected) return;
    byId('destination').classList.toggle('active', passed);
    const destination = passed ? 'SHARE PR #482' : 'PR #482';
    if (byId('destination').textContent !== destination) byId('destination').textContent = destination;
    if (!hit) report(byId('admission'), `matching voiceprint · ${score}`);
    else report(byId('admission'), admitted ? 'ADMITTED · SHARE PR #482' : `BLOCKED · ${score} < ${byId('floor').textContent}`, !admitted);
  });
  for (const button of voices) button.onclick = () => {
    selected = button;
    for (const voice of voices) press(voice, voice === button);
    byId('score').textContent = `${button.textContent.split(':')[0].toUpperCase()} · ${button.dataset.score}`;
    pulse(1290);
  };
  media.onclick = () => {
    press(media, !pressed(media));
    media.querySelector('b').textContent = pressed(media) ? 'on' : 'off';
    byId('floor').textContent = pressed(media) ? '0.48' : '0.42';
    if (selected) pulse(1290);
  };

  let preference;
  const airlock = stage('memory', ({ plate, rect, disc, door, packet, sparks }, ms) => {
    const rejected = preference?.key === 'screen';
    const open = progress(ms, 260, 180) - progress(ms, 750, 210);
    for (const y of [41, 101]) {
      const screen = y === 101;
      const active = preference && screen === rejected;
      plate(6, y - 19, 148, 38, active ? 4 : 2.75);
      rect(16, y - 1, 167, 2, 2.5);
      for (let x = 23; x < 176; x += 12) rect(x, y - 2, 2, 4, 3);
      const alarm = active && screen && ms >= 360;
      disc(143, y - 12, 3, alarm && Math.sin(ms / 80) > 0 ? 5 : 4);
      if (active && !alarm && ms < 900) packet(21 + ms * .18, y);
      if (!active) packet(21, y);
      let closure = 1;
      if (screen) closure = active ? progress(ms, 270, 90) : .45;
      else if (active) closure = 1 - open;
      door(94, y, 30, closure);
      if (alarm) sparks(85, y, progress(ms, 360, 640));
    }
    plate(180, 11, 131, 108, !rejected && ms >= 900 ? 4.25 : 3);
    if (!preference) return;
    if (rejected && ms >= 360) report(byId('saved'), 'NOT HEARD · REJECTED', true);
    else if (!rejected && ms >= 900) {
      const { key, value } = preference;
      if (byId(key).textContent !== value) byId(key).textContent = value;
      report(byId('saved'), `SAVED · ${key} → ${value} · 0600`);
    } else report(byId('saved'), rejected ? 'screen text · checking origin' : '.Heard · opening mic door');
  });
  function send(key, value) {
    preference = { key, value };
    airlock(1100);
  }
  byId('spoken').onclick = () => send('calendar', 'Outlook');
  byId('injection').onclick = () => send('screen');
  byId('cycle-calendar').onclick = () => send('calendar', byId('calendar').textContent === 'Apple' ? 'Outlook' : 'Apple');
  byId('cycle-editor').onclick = () => send('editor', byId('editor').textContent === 'Zed' ? 'Cursor' : 'Zed');

  function cursor(rect, x, y) {
    for (let i = 0; i < 12; i++) rect(x, y + i, i + 1, 1, 5);
    rect(x, y + 12, 4, 2, 5);
    rect(x + 5, y + 12, 3, 3, 5);
    rect(x + 7, y + 15, 3, 2, 5);
  }

  const hold = byId('hold');
  const taint = byId('taint');
  let sandbox = 'idle';
  const race = stage('codemode', ({ plate, rect, packet, door, sparks }, ms) => {
    const racing = sandbox === 'race';
    const clicks = racing ? Math.floor(ms / 200) : 0;
    const done = racing ? Math.floor(24 * progress(ms, 0, 142)) : 0;
    const blocked = sandbox === 'blocked';
    const locked = blocked && !hold.hidden;
    byId('target').hidden = racing || sandbox === 'idle';
    plate(5, 12, 310, 106, 3);
    for (const y of [15, 113]) {
      for (let x = 10; x < 309; x += 6) rect(x, y, 3, 2, 4);
    }
    for (const y of [38, 84]) {
      for (let i = 0; i < 24; i++) {
        const x = 18 + i * 12;
        const complete = i < (y === 38 ? clicks : done);
        rect(x, y, 7, 14, complete ? 4 : 2.5);
        rect(x + 7, y + 3, 3, 11, complete ? 4 : 2.5);
        rect(x + 7, y, 1, 3, 4.5);
        rect(x + 2, y + 6, 6, 1, complete ? 5 : 1);
        rect(x + 2, y + 9, 4, 1, complete ? 5 : 1);
      }
    }
    if (racing || sandbox === 'idle') {
      cursor(rect, 21 + Math.min(clicks, 23) * 12, 46 + 3 * Math.sin(ms * Math.PI / 100));
      if (racing && done < 24) rect(18 + done * 12, 80, 2, 24, 5);
      const label = `${clicks} ${clicks === 1 ? 'click' : 'clicks'}`;
      if (byId('clicks').textContent !== label) byId('clicks').textContent = label;
      const time = `${racing ? Math.min(Math.floor(ms), 142) : 142} ms`;
      if (byId('elapsed').textContent !== time) byId('elapsed').textContent = time;
      report(byId('url'), racing ? `${done}/24 files · 142 ms · 0 clicks · 0 API keys` : '0 clicks · 0 API keys');
      return;
    }
    rect(10, 19, 300, 91, .5);
    rect(17, 65, 287, 2, 3);
    const approved = sandbox === 'approved';
    const closure = blocked && !locked ? progress(ms, 310, 100) : 1;
    door(183, 65, 84, approved ? 0 : closure);
    if (blocked && !locked && ms < 450) packet(26 + ms * .32, 65);
    if (blocked) sparks(174, 65, progress(ms, 450, 550));
    if (approved) {
      packet(200, 65);
      report(byId('url'), 'APPROVED · simulated URL only');
    } else if (sandbox === 'holding') {
      rect(18, 85, 143 * ms / 800, 4, 4.5);
    } else if (locked || ms >= 450) {
      hold.hidden = false;
      report(byId('url'), 'GRANT TAINTED · BLOCKED · hold Tab to approve', true);
    } else report(byId('url'), 'script output · opening URL');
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

  const trace = stage('verify', ({ rect, disc, door, packet, sparks }, ms) => {
    const proved = byId('bug').hidden;
    const changed = ms >= 650;
    const stopped = proved && ms >= 1020;
    const landed = !proved && ms >= 1300;
    const flash = landed && ms < 1750 && Math.cos(ms / 85) > 0;
    rect(51, 52, 218, 5, 2.5);
    for (const x of [51, 160, 269]) {
      const lit = x === 51 || (x === 160 && changed) || (x === 269 && landed);
      disc(x, 54, 28, lit ? 3.5 : 2);
      disc(x, 54, 25, 0);
      disc(x, 54, 22, lit ? 2.75 : 1.5);
      disc(x, 54, 19, flash ? 4 : 0);
    }
    rect(40, 47, 23, 15, 4.5);
    rect(43, 50, 17, 9, 1);
    rect(46, 53, 11, 3, 5);
    cursor(rect, 151 + 8 * progress(ms, 550, 150), 44);
    rect(258, 46, 23, 17, 3.5);
    rect(260, 48, 19, 13, 0);
    rect(265, 65, 9, 2, 4);
    door(232, 54, 56, proved ? progress(ms, 650, 120) : 0);
    if (stopped) sparks(222, 54, progress(ms, 1020, 620));
    else packet(51 + 218 * progress(ms, 0, 1300), 54);
    const result = get('#verify [role=tabpanel]:not([hidden]) output');
    if (stopped) report(result, 'PROVED · 29/29 VM PROOFS · 0 VIOLATIONS');
    else if (landed) report(result, 'CORRUPTION · STALE CLICK LANDED', true);
    else report(result, changed ? 'mouse moved · epoch 8' : 'mint Permit · epoch 7');
  });
  function replay() { trace(1800); }
  byId('replay').onclick = replay;
  replay();

  const extensions = [...document.querySelectorAll('.extensions button')];
  const stats = byId('purged').textContent;
  let batch = [];
  const shred = stage('pure', ({ rect, plate, sparks }, ms) => {
    for (let y = 0; y < 130; y++) {
      const offset = Math.round(18 * Math.sin(y * .03));
      rect(0, y, 75 + offset, 1, 2 + Math.sin(y / 43) * 1.5);
      rect(78 + offset, y, 3, 1, 4);
      rect(84 + offset, y, 9, 1, 2.5);
    }
    let remaining = 0;
    for (const [i, button] of extensions.entries()) {
      const x = 115 + 67 * (i % 3);
      const y = 13 + 57 * Math.floor(i / 3);
      const index = batch.indexOf(button);
      const time = ms - index * 90;
      const sliced = index >= 0 && time >= 140;
      if (index >= 0 && !sliced) remaining++;
      if (index >= 0) button.classList.toggle('cut', sliced);
      plate(x, y, 58, 47, button.classList.contains('cut') ? 2 : 3.75);
      if (index < 0 || time < 0) continue;
      const tip = 58 * progress(time, 0, 140);
      for (let k = 0; k < tip; k++) {
        const row = y + 41 - Math.floor(k * .64);
        rect(x + k, row - 3, 1, 7, 3.5);
        rect(x + k, row, 1, 2, time < 190 ? 5 : 4);
      }
      sparks(x + 42, y + 19, progress(time, 100, 440));
    }
    if (byId('count').textContent !== String(remaining)) byId('count').textContent = remaining;
    if (batch.length) report(byId('purged'), remaining ? `shredding ${batch.map(item => item.textContent).join(' ')}` : stats);
  });
  function purge(items) {
    batch = items;
    shred(540 + (items.length - 1) * 90);
  }
  for (const button of extensions) button.onclick = () => purge([button]);
  byId('purge').onclick = () => purge(extensions);

  const toggle = byId('mic');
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
    press(toggle, false);
    toggle.textContent = 'Use Mic';
    if (!current) return;
    cancelAnimationFrame(current.frame);
    clearTimeout(current.restart);
    current.recognition?.stop();
    for (const track of current.stream?.getTracks() ?? []) track.stop();
    current.context?.close();
    for (const bar of capsules) bar.style.removeProperty('height');
    window.bloodfallFluid?.setVoiceBands(0, 0, 0, 0, 0, false);
  }

  function listen(current) {
    const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
    function fallback() {
      current.recognition = null;
      if (session === current) showStatus(audioOnly);
    }
    if (!Recognition) return fallback();
    function start() {
      if (session !== current) return;
      try {
        current.recognition.start();
      } catch {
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
    recognition.onresult = event => {
      for (let i = event.resultIndex; i < event.results.length; i++) {
        if (session !== current || !current.recognition) return;
        if (event.results[i].isFinal) runVoiceCommand(event.results[i][0].transcript);
      }
    };
    recognition.onerror = event => {
      if (event.error !== 'no-speech') fallback();
    };
    recognition.onend = () => {
      if (session === current && current.recognition) current.restart = setTimeout(start, 300);
    };
    start();
  }

  function analyse(current) {
    const { context, stream } = current;
    const analyser = context.createAnalyser();
    analyser.fftSize = 512;
    analyser.smoothingTimeConstant = 0.65;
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
    function update() {
      analyser.getByteFrequencyData(spectrum);
      analyser.getFloatTimeDomainData(samples);
      const rms = Math.sqrt(samples.reduce((sum, sample) => sum + sample * sample, 0) / samples.length);
      const level = clamp01(rms * 4);
      const speaking = level > 0.045;
      window.bloodfallFluid?.setVoiceBands(low(), lowMid(), hiMid(), high(), level, speaking);
      for (const [i, bar] of capsules.entries()) {
        const height = speaking ? 23 * channels[i]() : 0;
        bar.style.height = `${3 + height}px`;
      }
      current.frame = requestAnimationFrame(update);
    }
    update();
  }

  async function startMic() {
    const current = {};
    session = current;
    press(toggle, true);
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
      toggle.textContent = 'Listening';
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
    text.textContent = message;
    const width = Math.ceil(text.getComputedTextLength()) + 20;
    text.textContent = '';
    text.setAttribute('x', 10);
    backing.setAttribute('width', width);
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
        const above = cy - ry > 160;
        const inside = !above && cy + ry > innerHeight - 90;
        const direction = above || inside ? -1 : 1;
        const tipY = inside ? Math.min(innerHeight, cy + ry) - 8 : cy + direction * (ry + 5);
        const left = Math.max(8, Math.min(innerWidth - width - 8, x + side * 110 - width / 2));
        const startX = Math.max(left + 12, Math.min(left + width - 12, x + side * 76));
        const startY = tipY + direction * 39;
        note.setAttribute('transform', `translate(${left} ${startY + direction * 22})`);
        arrow.setAttribute('d', `M${startX},${startY} Q${x},${startY} ${x},${tipY} m-6,${direction * 11} l6,${-direction * 11} 9,${direction * 9}`);
      }
      const length = motion.matches ? message.length : Math.max(0, Math.floor((ms - 280) / 30));
      const line = message.slice(0, length);
      if (text.textContent !== line) text.textContent = line;
      note.style.visibility = line ? 'visible' : 'hidden';
    };
  }

  const routes = [
    [/\b(?:pause|stop (?:the )?(?:video|film))\b/, 'video', 'Pausing launch film', 'Freeze frame.', () => video.pause()],
    [/\b(?:play|watch) (?:the )?(?:launch )?(?:film|video)\b/, '#play-film', 'Playing launch film', 'Roll Cut 9.'],
    [/\b(?:co ?worker|delete prod(?:uction)?)\b/, '[data-score="0.14"]', 'Testing coworker hijack', 'Nice try. Prod lives.'],
    [/\b(?:room video|send (?:500|five hundred))\b/, '[data-score="0.19"]', 'Testing room video', 'Keep the $500.'],
    [/\b(?:your voice|share)\b/, '[data-score="0.89"]', 'Matching your voice', 'That’s your PR.'],
    [/\b(?:inject(?:ion)?|evil)\b/, '#injection', 'Blocking screen injection', 'Screens can’t speak.'],
    [/\b(?:memory|outlook|calendar)\b/, '#spoken', 'Saving calendar preference', 'Outlook it is.'],
    [/\b(?:exfiltrate|taint(?:ed)?)\b/, '#taint', 'Locking tainted output', 'No way out.'],
    [/\b(?:code ?mode|race|sandbox)\b/, '#race', 'Running CodeMode race', '24 files. Zero clicks.'],
    [/\bbug\b/, '#bug-tab', 'Replaying stale click', 'One click too late.'],
    [/\b(?:model check(?:ing)?|verify|proof|proved)\b/, '#proved-tab', 'Checking the proof', 'Stale click denied.'],
    [/\b(?:pure ?blood|purge|shred)\b/, '#purge', 'Purging foreign code', 'Six clean cuts.'],
    [/\b(?:splash|explode|splatter|poke)\b/, 'h1', 'Splattering the hero', 'Mind the spray.', () => window.bloodfallFluid?.splash(3)],
    [/\b(?:clone|copy|install)\b/, '#close .copy', 'Copying clone command', 'One fresh clone.'],
    [/\bfavou?rite colou?r\b/, '#mic', 'Picking a color', 'Sanguine. Blood type O-.', null],
    [/\b(?:fast|benchmarks?|speed|local|bundle)\b/, '#fast .chart:not([hidden])', 'Checking benchmarks', 'Blink and you’ll miss it.', command => {
      const tab = command.match(/\b(local|bundle)\b/)?.[0] ?? 'speech';
      byId(`${tab}-tab`).click();
    }],
  ];

  function runVoiceCommand(transcript) {
    const command = transcript.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
    if (/^(?:please )?stop(?: listening)?(?: please)?$/.test(command)) return stopMic();
    const scroll = command.match(/\b(?:scroll (down|up)|go to (?:the )?(top|bottom))\b/);
    const route = routes.find(([pattern]) => pattern.test(command));
    if (!route && !scroll) return;
    clearMission();
    window.bloodfallFluid?.setMissionState('think');
    const behavior = motion.matches ? 'instant' : 'smooth';
    let target, message, action;
    if (scroll) {
      const [, direction, edge] = scroll;
      showStatus(`Scrolling ${direction ?? `to ${edge}`}`);
      if (direction) window.scrollBy({ top: innerHeight * (direction === 'up' ? -.8 : .8), behavior });
      else window.scrollTo({ top: edge === 'top' ? 0 : document.body.scrollHeight, behavior });
    } else {
      const [, selector, label, note, perform] = route;
      showStatus(label);
      const control = get(selector);
      target = control === play && play.hidden ? video : control;
      message = note;
      if (perform) action = () => perform(command);
      else if (perform === undefined) action = () => control.click();
      if (target.matches('h1')) window.scrollTo({ top: 0, behavior });
      else target.scrollIntoView({ behavior, block: 'center' });
    }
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
        if (elapsed >= 3200) overlay.classList.add('fading');
        if (elapsed >= 3520) {
          clearMission();
          showStatus(session && !session.recognition ? audioOnly : 'Listening');
          return;
        }
      }
      missionFrame = requestAnimationFrame(frame);
    }
    missionFrame = requestAnimationFrame(frame);
  }
  if (new URLSearchParams(location.search).has('qa')) window.__bfVoiceQa = { run: runVoiceCommand };
}

initPage();
