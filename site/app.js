'use strict';

const language = document.querySelector('.lang-switch');
language.onchange = () => {
  location.assign(language.value === 'en' ? '/' : `/${language.value}/`);
};

// The three example commands are spoken in the selected recognition language.
const voiceExamples = {
  en: ['en-US', 'play film', 'run race', 'what is this?'],
  zh: ['zh-CN', '播放视频', '开始比赛', '这是什么？'],
  yue: ['yue-HK', '播片', '開始比賽', '呢個係咩嚟？'],
  ar: ['ar-SA', 'شغل الفيديو', 'ابدأ السباق', 'ما هذا؟'],
  de: ['de-DE', 'Film abspielen', 'Rennen starten', 'Was ist das?'],
  fr: ['fr-FR', 'lance le film', 'lance la course', 'qu’est-ce que c’est ?'],
  es: ['es-ES', 'reproduce el vídeo', 'inicia la carrera', '¿qué es esto?'],
  pt: ['pt-BR', 'reproduzir o vídeo', 'iniciar a corrida', 'o que é isso?'],
  id: ['id-ID', 'putar film', 'mulai balapan', 'apa ini?'],
  it: ['it-IT', 'riproduci il film', 'avvia la gara', 'che cos’è?'],
  ko: ['ko-KR', '영상 재생', '경주 시작', '이게 뭐야?'],
  ru: ['ru-RU', 'включи видео', 'начни гонку', 'что это?'],
  th: ['th-TH', 'เล่นวิดีโอ', 'เริ่มแข่ง', 'นี่คืออะไร'],
  vi: ['vi-VN', 'phát phim', 'chạy đua', 'đây là gì?'],
  ja: ['ja-JP', '動画を再生', 'レースを開始', 'これは何？'],
  tr: ['tr-TR', 'filmi oynat', 'yarışı başlat', 'bu nedir?'],
  hi: ['hi-IN', 'वीडियो चलाओ', 'दौड़ शुरू करो', 'यह क्या है?'],
  ms: ['ms-MY', 'mainkan video', 'mulakan perlumbaan', 'apa ini?'],
  nl: ['nl-NL', 'speel de film af', 'start de race', 'wat is dit?'],
  sv: ['sv-SE', 'spela filmen', 'starta loppet', 'vad är det här?'],
  da: ['da-DK', 'afspil filmen', 'start løbet', 'hvad er det her?'],
  fi: ['fi-FI', 'toista video', 'aloita kilpailu', 'mikä tämä on?'],
  pl: ['pl-PL', 'odtwórz film', 'rozpocznij wyścig', 'co to jest?'],
  cs: ['cs-CZ', 'přehraj video', 'spusť závod', 'co to je?'],
  fil: ['fil-PH', 'i-play ang video', 'simulan ang karera', 'ano ito?'],
  fa: ['fa-IR', 'فیلم را پخش کن', 'مسابقه را شروع کن', 'این چیست؟'],
  el: ['el-GR', 'παίξε το βίντεο', 'ξεκίνα τον αγώνα', 'τι είναι αυτό;'],
  ro: ['ro-RO', 'redă filmul', 'începe cursa', 'ce este asta?'],
  hu: ['hu-HU', 'videó lejátszása', 'verseny indítása', 'mi ez?'],
  mk: ['mk-MK', 'пушти го видеото', 'почни ја трката', 'што е ова?'],
};

function initPage(messages = {}) {
  const t = text => Object.hasOwn(messages, text) ? messages[text] : text;
  const get = selector => document.querySelector(selector);
  const byId = id => document.getElementById(id);
  const pressed = button => button.getAttribute('aria-pressed') === 'true';
  const press = (button, state) => button.setAttribute('aria-pressed', String(state));

  for (const copy of document.querySelectorAll('.copy')) {
    const label = copy.textContent;
    let timer;
    const reset = () => {
      clearTimeout(timer);
      copy.classList.remove('stamp');
      copy.textContent = label;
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
        copy.textContent = t('copied');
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
  const playLabel = play.textContent;
  play.onclick = async () => {
    video.muted = false;
    video.controls = true;
    try {
      await video.play();
    } catch {
      play.textContent = t('retry film');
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
    play.textContent = playLabel;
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
      tab.onclick = () => select(tab);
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
    const label = t(text);
    if (output.textContent !== label) output.textContent = label;
    output.classList.toggle('alarm', alarm);
  }

  let task = 'idle', agent;
  const desktop = stage('background', ms => {
    const card = byId('agent-status');
    if (task === 'walkthrough') {
      const recording = ms < 1800, compiling = ms < 3000, finished = ms >= 5000;
      const status = finished ? `${agent} · ${t('Finished · Review changes')}` : `${agent} · ${t('Running · 0:42')}`;
      report(card, compiling ? '' : status);
      report(byId('window-title'), compiling ? 'VISUAL BRIEF' : 'BACKGROUND AGENT');
      if (recording) {
        report(byId('pin-action'), '● REC · 4 notes');
        report(byId('drive'), '“This line saves the same file twice.”');
        return ['record'];
      }
      if (compiling) {
        report(byId('pin-action'), 'compiling visual brief');
        report(byId('drive'), '4 notes + screenshots → visual brief');
        return ['compile', (ms - 1800) / 1200];
      }
      report(byId('pin-action'), 'Fix duplicate saves');
      report(byId('drive'), finished ? 'fix ready · review changes in your editor' : 'visual brief sent · keep typing in Editor');
      return ['agent', (ms - 3000) / 2000];
    }
    report(card, '');
    report(byId('window-title'), 'PINNED · --window 123');
    if (task === 'pin') {
      const typed = 'gravity'.slice(0, Math.floor((ms - 1000) / 130));
      const actions = ['AX · click', `${t('type:')} ${typed}`, 'scroll', '✓ saved'];
      report(byId('pin-action'), actions[Math.floor(ms / 1000)]);
      report(byId('drive'), 'AX · CGWindowID 123 · click, type, scroll');
    } else {
      report(byId('pin-action'), 'AX · CGWindowID');
      if (task === 'yield') report(byId('drive'), 'mouse moved · foreground drive yielded');
    }
    return [task];
  });
  byId('pin-window').onclick = () => {
    task = 'pin';
    desktop(3000);
  };
  byId('yield-drive').onclick = () => {
    task = 'yield';
    desktop(550);
  };
  byId('walkthrough').onclick = () => {
    task = 'walkthrough';
    agent = byId('coding-agent').value;
    desktop(5000);
  };

  let drawing = 'idle', packed = false;
  const drawingStatus = byId('drawing-status');
  const illustrate = stage('draws', ms => {
    const blocked = drawing === 'leak' && ms >= 520;
    report(byId('proxy'), blocked ? 'SRCDOC + DEAD PROXY BLOCKED' : 'srcdoc · SOCKSv5 127.0.0.1:1', blocked);
    if (drawing === 'leak') report(drawingStatus, blocked ? 'fetch() · blocked before leaving the mini-app' : 'fetch() → dead proxy', blocked);
    if (drawing === 'pack') report(drawingStatus, ms < 720 ? 'separating labels' : '8 labels · 0 overlap');
    if (drawing === 'draw') report(drawingStatus, ms < 1200 ? 'drawing the force arrow' : 'gravity · F = mg');
    return [drawing, packed];
  });
  byId('animate').onclick = () => {
    drawing = 'draw';
    illustrate(1500);
  };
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
    const destination = passed ? t('SHARE PR #482') : 'PR #482';
    if (byId('destination').textContent !== destination) byId('destination').textContent = destination;
    if (!hit) report(byId('admission'), `${t('matching voiceprint')} · ${score}`);
    else report(byId('admission'), admitted ? 'ADMITTED · SHARE PR #482' : `${t('BLOCKED')} · ${score} < ${byId('floor').textContent}`, !admitted);
    return [admitted ? 'admit' : 'reject', pressed(media)];
  });
  for (const button of voices) button.onclick = () => {
    selected = button;
    for (const voice of voices) press(voice, voice === button);
    byId('score').textContent = `${button.textContent.split(/[:：]/)[0].toUpperCase()} · ${button.dataset.score}`;
    pulse(1600);
  };
  media.onclick = () => {
    press(media, !pressed(media));
    media.querySelector('b').textContent = pressed(media) ? t('on') : t('off');
    byId('floor').textContent = pressed(media) ? '0.48' : '0.42';
    pulse(selected ? 1600 : 0);
  };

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
      const label = `${clicks} ${t(clicks === 1 ? 'click' : 'clicks')}`;
      if (byId('clicks').textContent !== label) byId('clicks').textContent = label;
      const time = `${racing ? Math.min(Math.floor(ms), 142) : 142} ms`;
      if (byId('elapsed').textContent !== time) byId('elapsed').textContent = time;
      report(byId('url'), racing ? `${done}/24 ${t('files · 142 ms · 0 clicks · 0 API keys')}` : '0 clicks · 0 API keys');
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

  const toggle = byId('mic');
  const hint = byId('mic-hint');
  const idleLabel = toggle.textContent;
  const idleHint = hint.textContent;
  const [speechLanguage, ...examples] = voiceExamples[locale];
  const normalizeSpeech = text => text.normalize('NFC').toLocaleLowerCase(speechLanguage)
    .replace(/[^\p{L}\p{M}\p{N}]+/gu, ' ').trim();
  const aliases = new Map();
  let activeHint = t('say "play film", "run race", or point & ask "what is this?"');
  examples.forEach((example, index) => {
    const command = voiceExamples.en[index + 1];
    aliases.set(normalizeSpeech(example), command);
    activeHint = activeHint.replace(command, example);
  });
  function setDemoActive(active) {
    press(toggle, active);
    toggle.textContent = active ? t('stop voice demo') : idleLabel;
    hint.textContent = active ? activeHint : idleHint;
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
    status.textContent = t(label);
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
      const norm = normalizeSpeech(text);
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
    recognition.lang = speechLanguage;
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
    [/\b(?:walk ?through|report (?:a )?bug)\b/, '#walkthrough', 'Recording a walkthrough', 'Sending a visual brief.'],
    [/\b(?:draws?|mini ?app)\b/, '#animate', 'Drawing gravity', 'Watch the apple fall.'],
    [/\b(?:pause|stop (?:the )?(?:video|film))\b/, 'video', 'Pausing launch film', 'Freeze frame.', () => video.pause()],
    [/\b(?:play|watch) (?:the )?(?:launch )?(?:film|video)\b/, '#play-film', 'Playing launch film', 'Roll the film.'],
    [/\b(?:co ?worker|delete prod(?:uction)?)\b/, '[data-score="0.14"]', 'Testing coworker hijack', 'Nice try. Prod lives.'],
    [/\b(?:room video|send (?:500|five hundred))\b/, '[data-score="0.19"]', 'Testing room video', 'Keep the $500.'],
    [/\b(?:your voice|share)\b/, '[data-score="0.89"]', 'Matching your voice', 'That’s your PR.'],
    [/\b(?:exfiltrate|taint(?:ed)?)\b/, '#taint', 'Locking tainted output', 'No way out.'],
    [/\b(?:code ?mode|race|sandbox)\b/, '#race', 'Running CodeMode race', '24 files. Zero clicks.'],
    [/\b(?:pure ?blood)\b/, '#pure .pure-stats', 'Showing 100% PureBlood proof', 'Zero C, Obj-C, Swift, or Python.', null],
    [/\b(?:splash|explode|splatter|poke|triple click|(?:click|hit|tap|smack|smash|press|pop|burst|slap|shoot) (?:the )?(?:blood|logo|drop(?:let)?|emblem|orb|blob|it))\b/, '#poke', 'Splattering the hero', 'Mind the spray.', () => window.bloodfallFluid?.splash(3)],
    [/\bdownload\b/, '.actions .clone-btn', get('.actions .clone-btn').textContent, 'macOS 15+ · Apple Silicon'],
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
    '#fast': '41.6 ms Pure Blood Metal ASR, 88 µs Metal drop, 98 µs IOSurface diff, 9.1 µs VAD.',
    '#background': 'Pin a window or send a bug walkthrough to a coding agent.',
    '#draws': 'Draw a diagram or run an offline mini-app.',
    '#voice': 'Pure-Blood Accelerate voiceprint. Blocks calls, videos, and coworkers.',
    '#codemode': 'Sandboxed JXA and shell. Zero network, zero API keys, 142 ms.',
    '#pure': 'Zero C, Obj-C, Swift, Python, or vendored dylibs. 100% Blood 0.0.30.',
    '.clone-btn': 'Download the signed 9.4 MB macOS app for Apple Silicon or clone the open-source MIT repo.',
    '.install': 'Copy the setup prompt for your agent or the git command for Terminal.',
  };
  const replies = [
    [/\bskydive\b/, 'Faster, local-first, 100% open source, zero C or Python.'],
    [/\b(?:internet|offline|local)\b/, 'Runs 100% offline on Apple Metal. Hybrid only if you want it.'],
    [/\b(?:garlic|daylight|vampire)\b/, 'Keep garlic and daylight away. Strictly O-negative.'],
    [/\bblood type\b/, 'O-negative. Universal giver, runs every Mac app.'],
    [/\b(?:how big|size)\b/, '9.4 MB signed app, zero vendored dylibs. Models download separately.'],
    [/\bwho made\b/, 'Built by Roey in 100% pure Blood 0.0.30.'],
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
    const command = normalizeSpeech(aliases.get(normalizeSpeech(transcript)) ?? transcript);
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
  // Native WebGL2 50-step workflow + portable on-Mac memory GPU simulator
  {
    const brainEl = byId('wf-brain');
    const memEl = byId('wf-mem');
    const stepEl = byId('wf-step');
    const alertEl = byId('wf-alert');
    const outEl = byId('wf-out');
    const runBtn = byId('wf-run');
    const resumeBtn = byId('wf-resume');
    const brainBtns = [...document.querySelectorAll('#multistep [data-brain]')];
    const hijackBtn = byId('wf-hijack');
    if (brainEl && runBtn) {
      const brains = [
        { label: 'ALL-LOCAL · 0 cloud', note: 'all-local offline (Qwen4-35B oMLX) · 0 bytes leave your Mac · preferences.json local' },
        { label: 'HYBRID · local + frontier', note: 'hybrid mode · local fast path + frontier planner for hard tasks · memory stays on your Mac' },
        { label: 'BYOB · Claude / Gemini / GPT', note: 'any brain (Claude, Gemini, GPT, OpenRouter, Ollama) · swap models anytime, keep 100% of your memory' },
      ];
      const stepCounts = [11, 27, 36, 48, 54];
      const notes = [
        'g1: trailer uploaded · on judge watcher verified thumbnail & HTTP 200',
        'g2: 8 reward tiers filled · FormTracker read back every field',
        'g3: paused at await human for Stripe 2FA · click approve 2FA & resume',
        'g4: NewsLog caught missing shipping country · fixed automatically',
        'g5: Kickstarter draft saved · post-click receipt verified (54 steps done)',
      ];
      let wfMode = 'idle';
      const opt = { step: -1, swapAt: -1e9, brainIdx: 0 };
      let paused = false;
      let timer;

      const wfSim = stage('multistep', ms => {
        if (alertEl) alertEl.hidden = wfMode !== 'hijack';
        return [wfMode, opt];
      });

      const advance = (idx) => {
        clearTimeout(timer);
        opt.step = idx;
        if (idx >= 5) {
          wfMode = 'done';
          stepEl.textContent = t('KICKSTARTER · 54 STEPS DONE');
          report(outEl, notes[4]);
          wfSim(700);
          return;
        }
        stepEl.textContent = `${t('KICKSTARTER · STEP')} ${stepCounts[idx]} / 50+`;
        if (idx === 2) {
          paused = true;
          wfMode = 'wait2fa';
          resumeBtn.hidden = false;
          report(outEl, notes[idx]);
          wfSim(600);
          return;
        }
        wfMode = 'run';
        report(outEl, notes[idx]);
        wfSim(1100);
        timer = setTimeout(() => advance(idx + 1), motion.matches ? 250 : 1150);
      };

      runBtn.onclick = () => {
        paused = false;
        resumeBtn.hidden = true;
        advance(0);
      };
      resumeBtn.onclick = () => {
        if (!paused) return;
        paused = false;
        resumeBtn.hidden = true;
        advance(3);
      };
      for (const btn of brainBtns) {
        btn.onclick = () => {
          const idx = Number(btn.dataset.brain);
          opt.brainIdx = idx;
          opt.swapAt = performance.now();
          brainEl.textContent = t(brains[idx].label);
          brainEl.classList.add('flash');
          memEl.classList.add('flash');
          setTimeout(() => { brainEl.classList.remove('flash'); memEl.classList.remove('flash'); }, 650);
          for (const b of brainBtns) b.setAttribute('aria-pressed', String(b === btn));
          report(outEl, brains[idx].note);
          wfSim(650);
        };
      }
      hijackBtn.onclick = () => {
        clearTimeout(timer);
        if (opt.step < 0 || opt.step > 4) opt.step = 1;
        wfMode = 'hijack';
        report(outEl, 'popup stole focus · linear Approval token shredded (PID mismatch) · stale turn cancelled & replanned', true);
        wfSim(1400);
        timer = setTimeout(() => {
          if (paused) {
            wfMode = 'wait2fa';
            wfSim(400);
          } else {
            advance(opt.step);
          }
        }, motion.matches ? 400 : 1550);
      };
    }
  }

  // Inline interactive Bayer-dithered Bloodshot component explorer (Senses | Intelligence | Abilities)
  {
    const GH = 'https://github.com/rchasman/blood-fall/blob/main/';
    const parts = [
      {
        zone: 'senses',
        pillar: 'I · SENSES // VISION',
        stat: '19.7 ms Metal 4 vision · 36 ms capture · 98 µs diff',
        title: 'Vision capture & Metal 4 encoder',
        desc: 'A persistent ScreenCaptureKit stream records 10 fps into a RAM-only ring buffer with 98 µs Metal tile diffing. On Apple M5, Metal 4 matmul2d (35.9 TFLOPS) encodes 27-layer aspect-preserving frames in 19.7 ms with automatic foveated 1:1 game crops and --vision-hd slicing.',
        files: ['pkg/macos/src/capture_sys.blood', 'pkg/macos/src/omni_vision_metal4_msl.blood', 'pkg/core/src/foveate.blood'],
      },
      {
        zone: 'senses',
        pillar: 'I · SENSES // VOICE',
        stat: '41.6 ms Qwen3-ASR · 6.1x 24 kHz neural speech · <100 ms barge-in',
        title: 'Full-duplex Pure Blood voice',
        desc: 'Both listening (Silero VAD, WeSpeaker voiceprint, Qwen3-ASR, Whisper Lite, TinyASR) and 24 kHz neural speech synthesis (20L TTS + Conformer + 16-block DiT + Causal HiFT) run in-process on Metal with 0 dylibs and echo-cancelled VPIO full-duplex barge-in.',
        files: ['pkg/core/src/duplex_director.blood', 'pkg/macos/src/qwen_decoder_metal.blood', 'pkg/macos/src/omni_speech_metal.blood', 'pkg/macos/src/audio_sys.blood'],
      },
      {
        zone: 'senses',
        pillar: 'I · SENSES // UI TREE & DIFFS',
        stat: '59 ms AX p50 · 99x incremental leaf patch',
        title: 'AX tree + NewsLog',
        desc: 'Handle-first macOS Accessibility inspects controls with capped duty cycle. NewsLog filters out clock-tick churn and streams Appeared, Gone, and Changed UI diffs during inference to wake waits early.',
        files: ['pkg/macos/src/ax_sys.blood', 'pkg/core/src/news.blood', 'pkg/core/src/delta.blood'],
      },
      {
        zone: 'intelligence',
        pillar: 'II · INTELLIGENCE // ROUTING',
        stat: 'Pure Blood ControlLaw · 60 Hz · 0.88 - 15.2 µs/tick',
        title: 'Fast router & live servo',
        desc: 'The router hands live canvases to five strongly typed, deterministic solvers: GridPath, BounceAim, Intercept, ColumnDrop and PotentialField. TagSource (Colors/Track/Like/Mover) binds targets, Drive + AxisPlant calibrate online and a typed WakeRule hands control back. All capability-free (caps: []).',
        files: ['pkg/core/src/regime.blood', 'pkg/core/src/agent_law.blood', 'pkg/core/src/control_law.blood', 'pkg/sim/src/sim_control_law.blood'],
      },
      {
        zone: 'intelligence',
        pillar: 'II · INTELLIGENCE // FAST PATH',
        stat: '33.8 ns deterministic match · 0 LLM round-trips',
        title: 'Reflex & policy VM bypass',
        desc: 'Deterministic reflexes and the policy VM handle routine commands and watchers directly without spending a model turn, firing straight into the Approval gate.',
        files: ['pkg/core/src/policy_vm.blood', 'pkg/core/src/reflex.blood'],
      },
      {
        zone: 'intelligence',
        pillar: 'II · INTELLIGENCE // GOALS & MEMORY',
        stat: '~/.config/blood-fall/ (mode 0600) · survives provider swaps',
        title: 'GoalList & on-Mac memory',
        desc: 'Long 50+ step tasks live in a parent/child GoalList tree with Blocker tracking and evidence per step. Spoken-word verified preferences.json and session.json stay on your Mac so switching Claude, Gemini, GPT, or local Qwen loses zero memory.',
        files: ['pkg/core/src/goals.blood', 'pkg/core/src/blocker.blood', 'pkg/core/src/prefs.blood', 'pkg/core/src/session.blood', 'pkg/core/src/journal.blood', 'pkg/core/src/undo.blood'],
      },
      {
        zone: 'intelligence',
        pillar: 'II · INTELLIGENCE // JUDGEMENT',
        stat: '132.5 tok/s Pure Blood 35B · 211 ms --local turn · or Hybrid / BYOB',
        title: 'Local Metal brain & planners',
        desc: 'Run the 35B MoE offline or pick SkyCUA-27B on Apple M5 Max. Pure Blood Metal 4.1 NAX Mixed INT8 (128x64, 4 simdgroups) uses 26.5 GB (-46% vs FP16). The 524k → 1.06M px cascade hit a 2.23 s Web E2E median. The single-prefill KV+GDN writer typed “hello” in 2.86 s. A sandboxed zero-pass repoint took 5.86 ms.',
        files: ['pkg/macos/src/hybrid_moe_backbone.blood', 'pkg/macos/src/local_omni_model.blood', 'pkg/macos/src/skycua_model.blood', 'pkg/macos/src/skycua_backbone_metal.blood', 'pkg/core/src/agent_turn.blood', 'pkg/core/src/trigger.blood'],
      },
      {
        zone: 'abilities',
        pillar: 'III · ABILITIES // SAFETY GATE',
        stat: 'single-use linear Blood token · caps: [] in pkg/core',
        title: 'Linear Approval gate',
        desc: 'Every click, drag, and keystroke spends a single-use linear token checked live against (bundle, PID, window_id, modal_id). If a popup steals focus mid-click, input is killed. Capture and input stop on Lock, Sleep, Secure Input password fields, and blocked apps.',
        files: ['pkg/core/src/approval.blood', 'pkg/core/src/gate.blood', 'pkg/core/src/policy.blood'],
      },
      {
        zone: 'abilities',
        pillar: 'III · ABILITIES // OUTPUTS',
        stat: '88 µs Metal HUD · 0-net CodeMode · MCP over stdio',
        title: 'Actions & tools',
        desc: 'Sends private CGEventSource input (including background --window pinning and WindowArranger), runs sandboxed zero-network JXA/shell CodeMode scripts, draws persistent Desktop Ink diagrams, builds air-gapped Mini-Apps, dispatches visual walkthroughs to fx/Claude/Codex, and exposes MCP over stdio.',
        files: ['pkg/macos/src/input_sys.blood', 'pkg/macos/src/bg_input_sys.blood', 'pkg/core/src/windows.blood', 'pkg/core/src/script_policy.blood', 'pkg/core/src/diagram_layout.blood', 'pkg/core/src/hud.blood', 'pkg/core/src/walkthrough.blood', 'pkg/core/src/mcp.blood'],
      },
      {
        zone: 'intelligence',
        pillar: 'II · INTELLIGENCE // VERIFICATION',
        stat: 'action_receipt < observation_start',
        title: 'Verify after every action',
        desc: 'Never marks a GoalList step done on faith. Enforces causal clock order after the action receipt, requires an observed desktop transition, invalidates on AX errors or modal changes, and feeds live NewsLog deltas back into Vision and AX.',
        files: ['pkg/core/src/agent_verify.blood', 'pkg/core/src/news.blood'],
      },
    ];

    const stageEl = get('.anatomy-stage');
    const fxCanvas = byId('anatomy-fx');
    const buttons = [...document.querySelectorAll('#architecture [data-part]')];
    const zoneBtns = [...document.querySelectorAll('#architecture [data-zone-jump]')];
    const groups = [...document.querySelectorAll('#architecture .anatomy-group')];
    const pEl = byId('ap-pillar');
    const sEl = byId('ap-stat');
    const tEl = byId('ap-title');
    const dEl = byId('ap-desc');
    const lEl = byId('ap-links');
    let activeZone = 'intelligence';

    if (buttons.length && tEl && stageEl) {
      const show = (idx) => {
        const p = parts[idx] || parts[0];
        activeZone = p.zone;
        stageEl.dataset.zone = p.zone;
        pEl.textContent = t(p.pillar);
        sEl.textContent = t(p.stat);
        tEl.textContent = t(p.title);
        dEl.textContent = t(p.desc);
        lEl.innerHTML = '';
        for (const f of p.files) {
          const a = document.createElement('a');
          a.href = `${GH}${f}`;
          a.target = '_blank';
          a.rel = 'noopener noreferrer';
          a.textContent = `${f.split('/').pop()} ↗`;
          lEl.append(a);
        }
        for (const b of buttons) b.setAttribute('aria-pressed', String(Number(b.dataset.part) === idx));
        for (const g of groups) g.classList.toggle('active', g.dataset.group === p.zone);
      };
      for (const b of buttons) b.onclick = () => show(Number(b.dataset.part));
      const zoneDefaults = { senses: 0, intelligence: 5, abilities: 7 };
      for (const zb of zoneBtns) zb.onclick = () => show(zoneDefaults[zb.dataset.zoneJump] ?? 5);
      show(5);

      // Live animated signal pulses coursing along the 3D pathways!
      if (fxCanvas && !motion.matches) {
        const ctx = fxCanvas.getContext('2d');
        const routes = [
          { zone: 'senses', pts: [[.154,.198],[.31,.21],[.464,.238]] },
          { zone: 'senses', pts: [[.125,.444],[.28,.47],[.423,.500]] },
          { zone: 'senses', pts: [[.139,.675],[.29,.60],[.423,.520]] },
          { zone: 'intelligence', pts: [[.464,.238],[.645,.217],[.811,.310]] },
          { zone: 'intelligence', pts: [[.540,.460],[.68,.38],[.811,.310]] },
          { zone: 'abilities', pts: [[.811,.310],[.835,.48],[.846,.640]] },
          { zone: 'intelligence', pts: [[.846,.640],[.68,.79],[.500,.811],[.30,.79],[.139,.675]] },
        ];
        let fxVisible = false, fxFrame;
        const drawFx = (now) => {
          if (!fxVisible) return;
          const W = fxCanvas.width, H = fxCanvas.height;
          ctx.clearRect(0, 0, W, H);
          const t = now / 1000;
          for (let r = 0; r < routes.length; r++) {
            const rt = routes[r];
            const hot = rt.zone === activeZone;
            const segs = rt.pts.length - 1;
            const u = ((t * 0.42 + r * 0.19) % 1) * segs;
            const s = Math.min(segs - 1, Math.floor(u));
            const f = u - s;
            const [x0, y0] = rt.pts[s];
            const [x1, y1] = rt.pts[s + 1];
            const px = (x0 + (x1 - x0) * f) * W;
            const py = (y0 + (y1 - y0) * f) * H;
            ctx.fillStyle = hot ? 'rgba(255, 240, 242, 0.95)' : 'rgba(255, 64, 87, 0.55)';
            ctx.beginPath();
            ctx.arc(px, py, hot ? 6 : 4, 0, Math.PI * 2);
            ctx.fill();
            ctx.fillStyle = hot ? 'rgba(255, 42, 61, 0.35)' : 'rgba(255, 42, 61, 0.16)';
            ctx.beginPath();
            ctx.arc(px, py, hot ? 16 : 10, 0, Math.PI * 2);
            ctx.fill();
          }
          fxFrame = requestAnimationFrame(drawFx);
        };
        new IntersectionObserver(([entry]) => {
          fxVisible = entry.isIntersecting;
          cancelAnimationFrame(fxFrame);
          if (fxVisible) fxFrame = requestAnimationFrame(drawFx);
        }).observe(fxCanvas);
      }
    }
  }

  if (new URLSearchParams(location.search).has('qa')) window.__bfVoiceQa = { run: runVoiceCommand };
}

const locale = document.documentElement.dataset.locale;
if (locale === 'en') {
  initPage();
} else {
  fetch('/i18n/' + locale + '.json')
    .then(response => response.json())
    .catch(() => ({}))
    .then(initPage);
}
