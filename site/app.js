'use strict';

function initPage() {
  const get = selector => document.querySelector(selector);
  const byId = id => document.getElementById(id);
  const pressed = button => button.getAttribute('aria-pressed') === 'true';
  const press = (button, state) => button.setAttribute('aria-pressed', String(state));

  function formatLine(text, number) {
    const line = document.createElement('span');
    line.className = 'line';
    line.dataset.number = number;
    const tokens = /("[^"]*"|\b\d+(?:\.\d+)?\b|\btrue\b|\bfalse\b)|(\b[A-Z]\w*)|([{}()<>.,:;[\]])/g;
    let offset = 0;
    for (const match of text.matchAll(tokens)) {
      const token = document.createElement('span');
      token.className = 'punc';
      if (match[1]) token.className = 'literal';
      if (match[2]) token.className = 'type';
      token.textContent = match[0];
      line.append(text.slice(offset, match.index), token);
      offset = match.index + match[0].length;
    }
    line.append(text.slice(offset));
    return line;
  }

  for (const code of document.querySelectorAll('[data-source]')) {
    const start = Number(code.dataset.source.split('#L')[1].split('-')[0]);
    const lines = code.textContent.split('\n');
    code.replaceChildren(...lines.flatMap((text, i) => [i ? '\n' : '', formatLine(text, start + i)]));
  }
  function light(selector, ...numbers) {
    for (const line of get(selector).querySelectorAll('.line')) {
      line.classList.toggle('lit', numbers.includes(Number(line.dataset.number)));
    }
  }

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
      const command = copy.parentElement.querySelector('code:not([hidden])');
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
    play.textContent = 'play film';
    play.hidden = false;
    video.load();
  };

  const media = byId('media');
  const voices = [...document.querySelectorAll('[data-score]')];
  function admit(selected) {
    const playing = pressed(media);
    const floor = playing ? 0.48 : 0.42;
    media.querySelector('b').textContent = playing ? 'on' : 'off';
    media.querySelector('strong').textContent = floor;
    for (const button of voices) press(button, button === selected);
    const score = Number(selected.dataset.score);
    const allowed = score >= floor;
    byId('admission').textContent = allowed ? `${score} ≥ ${floor} · ADMITTED` : `${score} < ${floor} · REJECTED`;
    light('#voice', 50);
    for (const value of document.querySelectorAll('#voice .lit .literal')) {
      value.classList.toggle('taken', Number(value.textContent) === floor);
    }
  }
  for (const [index, button] of voices.entries()) {
    const canvas = button.querySelector('canvas');
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = getComputedStyle(canvas).getPropertyValue('--hot');
    for (let i = 0; i < 50; i++) {
      const height = 10 + Math.abs(Math.sin(i * .31 + index) * Math.cos(i * 1.35 + index)) * 130;
      ctx.fillRect(i * 6, 75 - height / 2, 4, height);
    }
    button.onclick = () => admit(button);
  }
  media.onclick = () => {
    press(media, !pressed(media));
    admit(voices.find(pressed));
  };
  admit(voices.find(pressed));

  const spoken = byId('spoken');
  const injection = byId('injection');
  for (const button of [spoken, injection]) {
    button.onclick = () => {
      const stated = button === spoken;
      press(spoken, stated);
      press(injection, !stated);
      if (stated) {
        byId('preview').textContent = JSON.stringify({ version: 1, preferences: [{ key: 'calendar', value: 'Microsoft Outlook' }] }, null, 2);
      }
      byId('saved').textContent = stated ? 'SAVED (0600)' : 'REJECTED: user did not state it';
      light('#memory', stated ? 115 : 108);
    };
  }

  const taint = byId('taint');
  taint.onclick = () => {
    const active = !pressed(taint);
    press(taint, active);
    taint.querySelector('b').textContent = active ? 'on' : 'off';
    byId('url').textContent = active ? 'GrantStore.tainted = true · https:// requires Tab' : 'GrantStore.tainted = false';
    byId('url-source').hidden = !active;
    light('#url-source', 406, 407);
  };

  const trace = [...document.querySelectorAll('#trace li')];
  const sources = ['mint-source', 'consume-source', 'proof-source'];
  let stage = 0;
  function showTrace(index) {
    stage = index;
    const bug = !byId('bug').hidden;
    trace[2].textContent = bug ? 'perform allowed · mismatch caught' : 'perform rejected · .Stale';
    for (const [i, item] of trace.entries()) {
      item.setAttribute('aria-current', i === stage ? 'step' : 'false');
      byId(sources[i]).hidden = i !== stage;
    }
    light('#' + sources[stage], [226, 238, bug ? 272 : 270][stage]);
  }
  byId('step').onclick = () => showTrace((stage + 1) % trace.length);
  get('#verify details').ontoggle = () => light('#verify details', 115, 119);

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
        if (active && panel.dataset.line) light('#codemode figure', Number(panel.dataset.line));
      }
      if (list.closest('#verify')) showTrace(0);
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

  byId('splash-hero').onclick = () => {
    light('#pure', 237, 238);
    byId('poke').scrollIntoView({ block: 'center', behavior: 'instant' });
    requestAnimationFrame(() => window.bloodfallFluid?.splash(2));
  };
}

initPage();
