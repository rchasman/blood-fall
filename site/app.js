const $ = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const tau = Math.PI * 2;
const red = '#ff2a3d';
const bone = '#f2efe9';
const ash = '#8d8d99';
const toggle = (button, active) => button.setAttribute('aria-pressed', String(active));
const circle = (ctx, x, y, r, color) => {
  ctx.fillStyle = color;
  ctx.beginPath();
  ctx.arc(x, y, r, 0, tau);
  ctx.fill();
};

const dots = document.createElement('canvas');
dots.width = dots.height = 24;
const bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
for (const [i, level] of bayer.entries()) {
  circle(dots.getContext('2d'), i % 4 * 6 + 3, Math.floor(i / 4) * 6 + 3, 2 - level / 9, red);
}
document.documentElement.style.setProperty('--bayer', `url(${dots.toDataURL()})`);

const blood = $('#blood-canvas');
const ctx = blood.getContext('2d');
const texture = $('#texture');
const mic = $('#mic');
const count = $('#count');
const samples = 256;
const angles = Array.from({ length: samples }, (_, i) => tau * i / samples);
let speaking = false;
let pokes = 0;
let splashes = [];
let beat = -Infinity;
let visible = false;
let frame;

function star(time, pulse) {
  const bands = [7, 11, 17, 23].map(freq => speaking ? Math.sin(time * freq) * 7 : 0);
  const radii = angles.map(a => {
    const voice = bands.reduce((total, band, i) => total + Math.cos(a * (i + 2) + time) * band, 0);
    const tip = (.5 + .5 * Math.cos(8 * a + .15 * Math.sin(time * 2))) ** 3;
    return 87 + tip * (42 + 9 * Math.cos(4 * a)) + 5 * Math.sin(3 * a + time) + voice;
  });
  // Normalize polar area before projecting the breathing and heartbeat scale.
  const area = radii.reduce((sum, r) => sum + r * r, 0) / samples;
  const scale = (101 + 2.5 * Math.sin(time * 2) + 15 * pulse) / Math.sqrt(area);
  const outline = new Path2D();
  for (const [i, a] of angles.entries()) {
    outline.lineTo(180 + Math.cos(a) * radii[i] * scale, 180 + Math.sin(a) * radii[i] * scale);
  }
  outline.closePath();
  return outline;
}

function ruby(outline, t) {
  const fill = ctx.createRadialGradient(155, 148, 28, 180, 180, 155);
  fill.addColorStop(0, '#490007');
  fill.addColorStop(.65, '#7a0a14');
  fill.addColorStop(1, '#fe253690');
  ctx.fillStyle = fill;
  ctx.fill(outline);
  ctx.save();
  ctx.clip(outline);
  ctx.globalCompositeOperation = 'screen';
  if (texture.naturalWidth) ctx.drawImage(texture, 258, 242, 508, 508, 24, 24, 312, 312);
  ctx.translate(180, 180);
  for (let i = 0; i < 16; i++) {
    ctx.rotate(tau / 16);
    ctx.strokeStyle = `rgba(255,60,45,${.25 + .2 * Math.sin(t * 4 + i)})`;
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(32, 10);
    ctx.bezierCurveTo(70, 42 * Math.cos(t + i), 76, -24, 144, 0);
    ctx.stroke();
  }
  ctx.restore();
  ctx.strokeStyle = '#ff494e99';
  ctx.lineWidth = 1.2;
  ctx.stroke(outline);
}

function splash(x, y, now) {
  const drops = Array.from({ length: 24 }, (_, i) => {
    const a = tau * (i + Math.random() * .65) / 24;
    const speed = 80 + Math.random() * 90;
    return { dx: Math.cos(a) * speed, dy: Math.sin(a) * speed, weight: .2 + Math.random() ** 2 };
  });
  const weight = drops.reduce((sum, drop) => sum + drop.weight, 0);
  return { x, y, now, drops: drops.map(d => ({ ...d, share: d.weight / weight })) };
}

function spray(now, outline) {
  splashes = splashes.filter(s => now - s.now < 1200);
  const holes = splashes.map(s => {
    const age = Math.max(0, now - s.now) / 1200;
    const distance = Math.sin(Math.PI * age ** .65);
    return { ...s, distance, radius: 35 * Math.sqrt(distance) };
  });
  // Count displaced area once, including overlapping pokes and edge hits.
  const removed = new Path2D();
  ctx.save();
  ctx.resetTransform();
  const clouds = holes.map(({ x, y, radius, distance, drops }) => {
    let area = 0;
    for (let u = x - radius; u < x + radius; u += 3) {
      for (let v = y - radius; v < y + radius; v += 3) {
        if ((u - x) ** 2 + (v - y) ** 2 < radius ** 2 && ctx.isPointInPath(outline, u, v) && !ctx.isPointInPath(removed, u, v)) area += 9;
      }
    }
    removed.moveTo(x + radius, y);
    removed.arc(x, y, radius, 0, tau);
    return drops.map(d => ({ x: x + d.dx * distance, y: y + d.dy * distance, r: Math.sqrt(area * d.share / Math.PI) }));
  });
  ctx.restore();
  ctx.fillStyle = '#070709';
  ctx.fill(removed);
  ctx.strokeStyle = '#ff2a3d99';
  ctx.stroke(removed);
  for (const { x, y, r } of clouds.flat()) {
    if (!r) continue;
    const gloss = ctx.createRadialGradient(x - r * .3, y - r * .4, 0, x, y, r);
    gloss.addColorStop(0, bone);
    gloss.addColorStop(.2, red);
    gloss.addColorStop(.7, '#590008');
    gloss.addColorStop(1, '#a80a18');
    circle(ctx, x, y, r, gloss);
  }
}

function drawBlood(now) {
  const t = reduced.matches && !speaking ? 0 : now / 1000;
  const age = now - beat;
  const bumps = [80, 340].map(delay => Math.exp(-(((age - delay) / 72) ** 2)));
  const outline = star(t, bumps[0] + bumps[1] * .8);
  ctx.setTransform(2, 0, 0, 2, 0, 0);
  ctx.clearRect(0, 0, 360, 360);
  ruby(outline, t);
  if (splashes.length) spray(now, outline);
  if (age < 920) {
    ctx.strokeStyle = `rgba(255,42,61,${1 - age / 920})`;
    ctx.beginPath();
    ctx.arc(180, 180, 68 + age * .12, 0, tau);
    ctx.stroke();
  } else if (count.textContent === 'LUB-DUB!') count.textContent = `POKES: ${pokes}`;
  if (visible && (!reduced.matches || speaking || splashes.length || age < 920)) frame = requestAnimationFrame(drawBlood);
}
function restart() {
  cancelAnimationFrame(frame);
  drawBlood(performance.now());
}
new IntersectionObserver(([entry]) => {
  visible = entry.isIntersecting;
  restart();
}).observe(blood);
texture.addEventListener('load', restart);
reduced.addEventListener('change', restart);
mic.onclick = () => {
  speaking = !speaking;
  toggle(mic, speaking);
  restart();
};
$('#poke').onclick = event => {
  const box = blood.getBoundingClientRect();
  const x = event.detail ? (event.clientX - box.left) * 360 / box.width : 180;
  const y = event.detail ? (event.clientY - box.top) * 360 / box.height : 180;
  const now = performance.now();
  splashes = [...splashes, splash(x, y, now)];
  pokes++;
  if (splashes.filter(s => now - s.now < 650 && s.now > beat).length >= 3) beat = now;
  count.textContent = now - beat < 920 ? 'LUB-DUB!' : `POKES: ${pokes}`;
  restart();
};

const tabs = all('[role=tab]');
for (const [index, tab] of tabs.entries()) {
  tab.onclick = () => {
    for (const item of tabs) {
      const active = item === tab;
      item.setAttribute('aria-selected', String(active));
      item.tabIndex = active ? 0 : -1;
      document.getElementById(item.getAttribute('aria-controls')).hidden = !active;
    }
    drawWaves();
  };
  tab.onkeydown = event => {
    const offset = { ArrowRight: 1, ArrowLeft: -1, Home: -index, End: tabs.length - index - 1 }[event.key];
    if (offset === undefined) return;
    event.preventDefault();
    const next = tabs[(index + offset + tabs.length) % tabs.length];
    next.focus();
    next.click();
  };
}

const ink = $('#ink');
let answerTimer;
function annotate(button, event) {
  const box = button.getBoundingClientRect();
  const host = ink.getBoundingClientRect();
  const x = box.left - host.left + box.width / 2;
  const y = box.top - host.top + box.height / 2;
  const u = event.detail ? event.clientX - host.left : x;
  const v = event.detail ? event.clientY - host.top : y;
  const w = box.width / 2 + 8;
  const h = box.height / 2 + 6;
  const dir = x > host.width / 2 ? -1 : 1;
  const loop = `M${x - w} ${y + 4} c-9 ${-h * 1.5} ${w * 2} ${-h * 1.7} ${2 * w} -8 s${-2 * w} ${h * 1.8} ${-2 * w} 4 q0 -12 18 -20`;
  const arrow = `M${u + dir * 92} ${v + 64} Q${u + dir * 76} ${v + 12} ${u} ${v} l${dir * 10} 12 M${u} ${v} l${dir * 16} -5`;
  for (const [i, path] of all('#ink path').entries()) {
    path.setAttribute('d', [loop, arrow][i]);
    const length = path.getTotalLength();
    path.style.strokeDasharray = length;
    if (!reduced.matches) path.animate([{ strokeDashoffset: length }, { strokeDashoffset: 0 }], { duration: 360, delay: i * 240, fill: 'backwards' });
  }
  clearInterval(answerTimer);
  const text = button.dataset.answer;
  const answer = $('#answer');
  answer.textContent = reduced.matches ? text : '';
  if (!reduced.matches) answerTimer = setInterval(() => {
    answer.textContent = text.slice(0, answer.textContent.length + 1);
    if (answer.textContent === text) clearInterval(answerTimer);
  }, 22);
}
for (const button of all('[data-answer]')) button.onclick = event => annotate(button, event);
window.addEventListener('resize', () => {
  for (const path of all('#ink path')) path.removeAttribute('d');
});

const voices = all('.voices button');
let waveFrame;
let selectedVoice;
function drawWaves() {
  cancelAnimationFrame(waveFrame);
  if ($('#voice').hidden) return;
  for (const [index, button] of voices.entries()) {
    const wave = button.querySelector('canvas').getContext('2d');
    const active = button === selectedVoice;
    const time = active && !reduced.matches ? performance.now() / 120 : 0;
    wave.clearRect(0, 0, 300, 150);
    wave.shadowBlur = active ? 12 : 0;
    wave.shadowColor = red;
    for (let i = 0; i < 50; i++) {
      const height = 10 + Math.abs(Math.sin(i * .31 + time + index) * Math.cos(i * 1.35 + time / 3)) * (active ? 120 : 64);
      wave.fillStyle = active && (index === 2 || height > 76) ? red : ash;
      wave.fillRect(i * 6, 75 - height / 2, 4, height);
    }
  }
  if (selectedVoice && !reduced.matches) waveFrame = requestAnimationFrame(drawWaves);
}
for (const button of voices) button.onclick = () => {
  selectedVoice = button;
  const accepted = button === voices[2];
  for (const item of voices) toggle(item, item === button);
  button.querySelector('strong').textContent = `${button.dataset.score} · ${accepted ? 'EXECUTED' : 'BLOCKED'}`;
  $('#share').hidden = !accepted;
  drawWaves();
};
tabs[0].click();

const preferences = all('[data-key]');
let settings = Object.fromEntries(preferences.map(row => [row.dataset.key, row.querySelector('button').textContent]));
function renderSettings() {
  $('.json pre').textContent = JSON.stringify(settings, null, 2);
  for (const row of preferences) {
    const key = row.dataset.key;
    for (const button of row.querySelectorAll('button')) toggle(button, settings[key] === button.textContent);
  }
}
for (const row of preferences) {
  const key = row.dataset.key;
  for (const button of row.querySelectorAll('button')) button.onclick = () => {
    settings = { ...settings, [key]: button.textContent };
    renderSettings();
    $('#saved').textContent = `Saved: ${key} = ${settings[key]}`;
  };
}
renderSettings();
$('#test').onclick = () => { $('#saved').textContent = `Opened ${settings.calendar} Calendar ✓`; };

const [gui, code] = all('progress');
let raceFrame;
$('#race').onclick = () => {
  cancelAnimationFrame(raceFrame);
  const start = performance.now();
  function update(now) {
    const elapsed = now - start;
    gui.value = Math.floor(elapsed / 200);
    code.value = elapsed / 142;
    $('#clicks').textContent = `${gui.value} / 30 clicks`;
    $('#done').hidden = code.value < 1;
    $('#result').textContent = code.value === 1 ? '142 ms · 0 clicks · 0 API keys exposed' : 'Running…';
    if (gui.value < 30) raceFrame = requestAnimationFrame(update);
  }
  update(start);
};

const map = $('#packets').getContext('2d');
const modes = all('.modes button');
const tasks = all('.tasks button');
const destinations = all('.map b');
const drop = ['...1...', '...2...', '..121..', '..221..', '.23221.', '1322221', '1322211', '1222111', '.11111.'];
function packet(x, y) {
  for (const [i, row] of drop.entries()) {
    for (const [j, pixel] of [...row].entries()) {
      if (pixel === '.') continue;
      map.fillStyle = { 1: '#7a0a14', 2: red, 3: bone }[pixel];
      map.fillRect(Math.round(x) + 5 * (j - 3), Math.round(y) + 5 * (i - 4), 5, 5);
    }
  }
}
let routeFrame;
let hybrid = false;
let task = 0;
function route() {
  const frontier = hybrid && task === 2;
  const destination = Number(frontier);
  const timing = ['33.8 ns · Reflex', '69.3 ms · 273 tok/s', frontier ? 'gemini-4-neon-fast' : '273 tok/s · Qwen4-35B'];
  $('#latency').textContent = `${destinations[destination].textContent} · ${timing[task]}`;
  for (const [i, button] of tasks.entries()) toggle(button, task === i);
  for (const [i, button] of modes.entries()) toggle(button, hybrid === Boolean(i));
  for (const [i, label] of destinations.entries()) label.classList.toggle('on', destination === i);
  cancelAnimationFrame(routeFrame);
  const start = performance.now();
  function draw(now) {
    map.clearRect(0, 0, 720, 320);
    for (const side of [0, 1]) {
      const active = side === destination;
      const point = t => [36 + t * 388, 160 + (side * 2 - 1) * 96 * t * t * (3 - 2 * t)];
      for (let i = 0; i <= 32; i++) circle(map, ...point(i / 32), 3, active ? red : '#3a1219');
      if (active) {
        for (const delay of [0, 180, 360]) {
          const t = (now - start - delay) / 860;
          if (t >= 0 && t <= 1) packet(...point(t));
        }
        if (now - start > 1220) packet(...point(1));
      }
    }
    if (now - start <= 1220) routeFrame = requestAnimationFrame(draw);
  }
  draw(start + (reduced.matches ? 1300 : 0));
}
for (const [i, button] of modes.entries()) button.onclick = () => { hybrid = Boolean(i); route(); };
for (const [i, button] of tasks.entries()) button.onclick = () => { task = i; route(); };
route();

const command = $('.terminal code');
let copyTimer;
for (const button of all('[data-copy]')) button.onclick = async () => {
  clearTimeout(copyTimer);
  try {
    await navigator.clipboard.writeText(command.textContent);
    $('#copy').textContent = 'COPIED';
    copyTimer = setTimeout(() => { $('#copy').textContent = 'COPY'; }, 3200);
  } catch {
    window.getSelection().selectAllChildren(command);
    $('#copy').textContent = 'Press ⌘C';
  }
};
