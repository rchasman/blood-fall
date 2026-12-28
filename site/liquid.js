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
const mic = $('#mic');
const clamp = (x, low, high) => Math.max(low, Math.min(high, x));
const unit = x => clamp(x, 0, 1);
function smooth(x) {
  const t = unit(x);
  return t * t * (3 - 2 * t);
}

// BloodLiquid works in world units, with positive Y pointing up.
const radii = new Float64Array(512);
const particles = Array.from({ length: 64 }, () => ({
  x: 0, y: 0, vx: 0, vy: 0, r: 0, area: 0, mass: 0, qx: 0, qy: 0,
  mx: 0, my: 0, ax: 0, ay: 0, bx: 0, by: 0, s: 1, delay: 0, u: 0, link: null,
}));
let active = false, age = 0, keep = 1, seedIndex = 0;
const cellRadius = 31;
function liquidContour(angle) {
  const index = (1 + angle / tau) * 512;
  const i = Math.floor(index);
  return radii[i % 512] + (index - i) * (radii[(i + 1) % 512] - radii[i % 512]);
}

function seed() {
  let rawArea = 0;
  for (let i = 0; i < 64; i++) {
    const jitter = .5 + .5 * Math.sin(i * 2.399963 + .7);
    const r = cellRadius / 31 * (i < 32 ? 2.15 + 1.75 * jitter : 3.35 + 2.45 * jitter);
    particles[i].r = r;
    rawArea += Math.PI * r * r;
  }
  const norm = Math.sqrt(Math.PI * cellRadius * cellRadius / rawArea);
  for (let i = 0; i < 64; i++) {
    const p = particles[i], k = i % 32;
    const angle = i < 32 ? tau * (k + .5) / 32 : 2.399963 * k;
    const rho = liquidContour(angle) * (i < 32 ? .92 : .835 * Math.sqrt((k + .5) / 32));
    p.x = rho * Math.cos(angle);
    p.y = rho * Math.sin(angle);
    p.vx = p.vy = 0;
    p.s = 1; p.delay = 0; p.link = null;
    p.r *= norm;
    p.area = Math.PI * p.r * p.r;
    p.mass = p.area / 47.17;
  }
  keep = 1;
  for (let pass = 0; pass < 48; pass++) {
    for (let i = 0; i < 63; i++) {
      const a = particles[i];
      for (let j = i + 1; j < 64; j++) {
        const b = particles[j], dx = b.x - a.x, dy = b.y - a.y;
        const length = .98 * (a.r + b.r), d2 = dx * dx + dy * dy;
        if (d2 >= length * length) continue;
        const move = .75 * (length / Math.sqrt(d2) - 1);
        a.x -= move * dx; a.y -= move * dy;
        b.x += move * dx; b.y += move * dy;
      }
    }
    for (let i = 0; i < 64; i++) {
      const p = particles[i], angle = Math.atan2(p.y, p.x);
      const limit = liquidContour(angle), d2 = p.x * p.x + p.y * p.y;
      if (d2 <= limit * limit) continue;
      const distance = Math.sqrt(d2);
      const slope = (liquidContour(angle + .001) - limit) / (.001 * distance);
      const shift = (distance - limit) * slope / (distance * (1 + slope * slope));
      const radius = Math.min(distance, liquidContour(angle + shift));
      p.x = radius * Math.cos(angle + shift);
      p.y = radius * Math.sin(angle + shift);
    }
  }
  pairForces();
  for (let i = 0; i < 64; i++) {
    const p = particles[i];
    p.restX = p.qx = p.mx = p.x; p.restY = p.qy = p.my = p.y;
    p.bx = p.ax; p.by = p.ay;
  }
  active = true;
  age = 0;
  restFields();
}
function restFields() {
  stampLiquid(true);
  restPhi.set(phi);
  for (let i = 0; i < pixels; i++) restD[i] = liquidDistance(i);
}

function pairForces() {
  const thin = .30 + .70 * smooth((age - .08) / .22);
  for (let i = 0; i < 64; i++) particles[i].ax = particles[i].ay = 0;
  for (let i = 0; i < 63; i++) {
    const a = particles[i];
    for (let j = i + 1; j < 64; j++) {
      const b = particles[j], dx = b.x - a.x, dy = b.y - a.y;
      const length = .95 * (a.r + b.r), d2 = dx * dx + dy * dy;
      if (d2 >= 2.89 * length * length) continue;
      const dist = Math.sqrt(d2), u = dist / length, t = (u - 1) / .70;
      const nx = dist < .01 ? Math.cos(i + j) : dx / dist;
      const ny = dist < .01 ? Math.sin(i + j) : dy / dist;
      const f = u < 1 ? -24000 * (1 - u) : 1400 * t * (1 - t);
      const dvx = b.vx - a.vx, dvy = b.vy - a.vy;
      const rate = Math.sqrt(dvx * dvx + dvy * dvy) / length;
      const nu = thin * (3 + 21 / (1 + rate / 8));
      const c = nu * (1 - u / 1.70) * (a.mass * b.mass / (a.mass + b.mass));
      const fx = keep * (f * nx + c * dvx), fy = keep * (f * ny + c * dvy);
      a.ax += fx / a.mass; a.ay += fy / a.mass;
      b.ax -= fx / b.mass; b.ay -= fy / b.mass;
    }
  }
}

function capSpeed(p) {
  const speed2 = p.vx * p.vx + p.vy * p.vy;
  if (speed2 <= 920 * 920) return;
  const ratio = 920 / Math.sqrt(speed2);
  p.vx *= ratio; p.vy *= ratio;
}

const inCore = p => 1 - smooth((Math.hypot(p.x, p.y) - 46) / 10);
const hand = { id: null, held: false, strand: [], pinch: 0, x: 0, y: 0, vx: 0, vy: 0 };
function launchParticle(p) {
  capSpeed(p);
  p.delay = .45 * unit((Math.hypot(p.vx, p.vy) - 300) / 560);
}
function poke(x, y, level, reduceMotion) {
  if (!active) seed();
  const scale = 54 / Math.max(54, Math.hypot(x, y));
  const cx = x * scale, cy = y * scale;
  const speed = (510 + 80 * clamp(level, 1, 3)) * (reduceMotion ? .16 : 1);
  const m = 4 + seedIndex % 3, phase = 4.63 + .73 * seedIndex;
  let sumX = 0, sumY = 0;
  for (let i = 0; i < 64; i++) {
    const p = particles[i], dx = p.x - cx, dy = p.y - cy;
    const d2 = dx * dx + dy * dy;
    const lobes = (1 + .62 * Math.cos(m * Math.atan2(dy, dx) + phase)) * (1 - .35 * dx / Math.max(1, Math.sqrt(d2)));
    const gain = speed * 484 / (d2 + 484) * lobes / Math.max(1, Math.sqrt(d2));
    p.vx += gain * dx; p.vy += gain * dy;
    sumX += p.mass * gain * dx; sumY += p.mass * gain * dy;
  }
  for (let i = 0; i < 64; i++) {
    const p = particles[i];
    p.vx -= .60 * sumX / 64; p.vy -= .60 * sumY / 64;
    launchParticle(p);
    p.link = null;
  }
  if (!reduceMotion && overlay) {
    for (const p of particles) {
      if (!p.delay) continue;
      let nearest = Infinity;
      for (const q of particles) {
        if (q.delay >= p.delay) continue;
        const d = (q.x - p.x) ** 2 + (q.y - p.y) ** 2;
        if (d < nearest) { nearest = d; p.link = q; }
      }
    }
    emit(cx, cy, level);
  }
  age = 0;
  seedIndex++;
}

function assignTargets() {
  for (let i = 0; i < 63; i++) {
    const a = particles[i], end = i < 32 ? 32 : 64;
    for (let j = i + 1; j < end; j++) {
      const b = particles[j];
      if (Math.abs(a.r - b.r) > .5) continue;
      if ((a.x - b.x) * (a.qx - b.qx) + (a.y - b.y) * (a.qy - b.qy) >= 0) continue;
      const qx = a.qx, qy = a.qy, bx = a.bx, by = a.by;
      a.qx = b.qx; a.qy = b.qy; a.bx = b.bx; a.by = b.by;
      b.qx = qx; b.qy = qy; b.bx = bx; b.by = by;
    }
  }
}

function substep(dt) {
  age += dt;
  const finish = smooth((age - 1.35) / .25), omega = 10.5 + 12.5 * finish;
  const coast = smooth((age - .06) / .12);
  const length = Math.hypot(hand.x, hand.y);
  const reach = 420 * (1 - Math.exp(-length / 420));
  const fall = 1 - Math.exp(-dt / .012), rise = 1 - Math.exp(-dt / .070);
  const relax = age > .35 ? 1 - Math.exp(-dt / .12) : 0;
  const polish = smooth((age - 2.05) / .20), blend = Math.max(relax, polish);
  keep += (1 - finish - keep) * (1 - Math.exp(-dt / .05));
  pairForces();
  let done = !hand.held && finish === 1;
  for (let i = 0; i < 64; i++) {
    const p = particles[i], bias = keep * p.s;
    const k = inCore(p), g = smooth((age - .35 - p.delay) / .26);
    const coreDrag = 1.5 + 5 * coast * (1 - .7 * g);
    const drag = Math.exp(-(2.4 + k * (coreDrag - 2.4)) * dt);
    const spring = g * omega * omega, damping = 2 * g * (.90 + .10 * finish) * omega;
    let ax = p.ax - bias * p.bx - spring * (p.x - p.qx) - damping * p.vx;
    let ay = p.ay - bias * p.by - spring * (p.y - p.qy) - damping * p.vy;
    if (p.u) {
      const along = 26 + (reach - 26) * p.u ** 1.15;
      ax = 196 * (hand.dx * along - p.x) - 25.2 * p.vx;
      ay = 196 * (hand.dy * along - p.y) - 25.2 * p.vy;
    }
    p.vx = (p.vx + dt * ax) * drag;
    p.vy = (p.vy + dt * ay) * drag;
    capSpeed(p);
    p.x += dt * p.vx; p.y += dt * p.vy;
    const dx = p.x - p.qx, dy = p.y - p.qy, distance = Math.sqrt(dx * dx + dy * dy);
    const target = 1 - smooth((distance - .25) / 3);
    p.s += (target - p.s) * (target < p.s ? fall : Math.max(rise, polish));
    p.mx += (p.x - p.mx) * blend; p.my += (p.y - p.my) * blend;
    const mx = p.x - p.mx, my = p.y - p.my;
    done = done && distance < .05 && p.vx * p.vx + p.vy * p.vy < 1 && p.s > .999 && mx * mx + my * my < .0025;
  }
  return done;
}

function stepLiquid(elapsed) {
  if (!active || elapsed <= 0) return;
  const steps = Math.max(1, Math.ceil(elapsed * 240 - .000001));
  if (!hand.held && age + elapsed > .35) assignTargets();
  for (let i = 0; i < steps; i++) {
    if (substep(elapsed / steps)) { active = false; return; }
  }
}

// The site supplies a synthetic voiced signal in place of microphone input.
const spectrum = new Float32Array(256);
const imaginary = new Float32Array(256);
const sine = new Float32Array(256);
const reverse = new Uint8Array(256);
for (let i = 0; i < 256; i++) {
  sine[i] = Math.sin(tau * i / 256);
  reverse[i] = (reverse[i >> 1] >> 1) | ((i & 1) << 7);
}
function band(start, end) {
  let power = 0;
  for (let i = start; i < end; i++) power += spectrum[i] ** 2 + imaginary[i] ** 2;
  return unit(Math.sqrt(power / 6144));
}

function voiceLift(value) {
  const u = unit(value);
  return u * (1.9 - .9 * u);
}
class Spring {
  constructor(x = 0) { this.x = x; this.v = 0; }
  follow(target, omega, dt, damping = 1.6) {
    const h = omega * dt;
    this.v = (this.v + omega * h * (target - this.x)) / (1 + damping * h + h * h);
    this.x += dt * this.v;
  }
}
const a2 = new Spring(), a3 = new Spring(.028);
const a5 = new Spring(.008), a7 = new Spring(), gather = new Spring(.35);
const clot = new Spring(.40), heat = new Spring(.20), drip = new Spring(1);
const rips = [.62, 2.95].map(aim => ({ aim, angle: new Spring(aim), pull: new Spring(), bend: 0, tip: 24 }));
const waves = Array.from({ length: 4 }, () => ({ age: .55, strength: 0, aim: 0, radial: false }));
let speaking = false, voiceTime = 0, syllable = -1;
let lead = 1, onsets = 0, onsetAge = 1, nextWave = 0, tearAge = 2, tearAngle = 0, tearDistance = 0, twin = false;
let voice = 0, pressure = 0, presence = 0, air = 0, structure = 1, oxygen = .12;
let membranePhase = 0, membraneAmp = 0, tempo = 0, baseFlow = 1.35, baseSwirl = .33;
let flowPhase = 0, swirlPhase = 0, dripPhase = 0, coreScale = 1, flare = 0;
const leanX = new Spring(), leanY = new Spring();
let aimX = 0, aimY = 0, idleTime = 0, beatAge = 2;
function pushWave(strength, radial) {
  const wave = waves[nextWave];
  wave.age = 0; wave.strength = strength; wave.aim = rips[lead].aim; wave.radial = radial;
  nextWave = (nextWave + 1) % 4;
}
function launch(strength) {
  if (onsetAge >= .24) {
    lead = 1 - lead;
    const r = rips[lead], d = .62 + tau * .618034 * onsets - r.angle.x;
    const turn = Math.atan2(Math.sin(d), Math.cos(d));
    r.aim = r.angle.x + (r.pull.x > .25 ? clamp(turn, -.9, .9) : turn);
    onsets++;
    onsetAge = 0;
  }
  pushWave(strength, false);
}
function stepRips(dt) {
  onsetAge += dt; tearAge += dt;
  let transient = false;
  for (let i = 0; i < 4; i++) {
    const w = waves[i];
    if (w.age >= .55) continue;
    w.age += dt * (w.radial ? .55 / .45 : 1);
    if (!w.radial && w.age < .30 && w.strength > .8) transient = true;
  }
  const drive = voiceLift(pressure), counter = .42 * drive * smooth((drive - .35) / .40);
  for (let i = 0; i < 2; i++) {
    const r = rips[i], target = lead === i ? drive : counter;
    r.angle.follow(r.aim, 9, dt);
    if (target < r.pull.x) r.pull.follow(target, 10.5, dt, .8 + structure);
    else r.pull.follow(target, 12 + 10 * (1 - structure), dt, .95 + .20 * structure);
    r.bend = (i === 0 ? .19 : -.19) * smooth(r.pull.x);
    r.tip = 24 + 28 * smooth(r.pull.x);
  }
  const r = rips[lead];
  if (transient && r.pull.x > .92 && r.pull.v > 0 && pressure > .85 && tearAge >= 1.1) {
    tearAngle = r.angle.x + r.bend;
    tearDistance = r.tip;
    twin = drive > .90;
    tearAge = 0;
    r.pull.v = -4;
  }
}

// Hann-windowed 16 kHz, 256-sample FFT. The four slosh modes use six spectral ranges.
function sampleVoice(t, envelope) {
  const pitch = tau * (145 + 22 * Math.sin(4.1 * t)) / 16000;
  const vowel = .5 + .5 * Math.sin(7 * t), hiss = .5 + .5 * Math.sin(17 * t);
  imaginary.fill(0);
  for (let i = 0; i < 256; i++) {
    const a = pitch * i;
    const sample = .88 * Math.sin(a) + (.3 + .5 * vowel) * Math.sin(3 * a) +
      (.8 - .5 * vowel) * Math.sin(8 * a) + .64 * hiss * Math.sin(22 * a) + .36 * hiss * Math.sin(44 * a);
    spectrum[reverse[i]] = sample * envelope * (.5 - .5 * sine[(i + 64) & 255]);
  }
  for (let half = 1; half < 256; half *= 2) {
    for (let i = 0; i < 256; i += 2 * half) {
      for (let j = 0; j < half; j++) {
        const k = j * 128 / half, a = i + j, b = a + half;
        const cs = sine[k + 64], sn = -sine[k];
        const re = cs * spectrum[b] - sn * imaginary[b], im = sn * spectrum[b] + cs * imaginary[b];
        spectrum[b] = spectrum[a] - re; imaginary[b] = imaginary[a] - im;
        spectrum[a] += re; imaginary[a] += im;
      }
    }
  }
}
function stepVisual(elapsed) {
  if (elapsed <= 0) return;
  if (!reduced.matches) idleTime += elapsed;
  const idle2 = .035 * Math.sin(1.61 * idleTime);
  const idle3 = .028 * Math.cos(1.23 * idleTime);
  const idle5 = .018 * Math.sin(1.97 * idleTime + .8);
  let input = 0, sub = 0, bass = 0, lowMid = 0, mid = 0, attack = 0, hz = 0;
  presence = air = 0;
  if (speaking) {
    voiceTime += elapsed;
    const cycle = 3 * voiceTime + .14 * Math.sin(4 * voiceTime);
    hz = 3 + .56 * Math.cos(4 * voiceTime);
    const phase = cycle % 1, strength = .77 + .22 * Math.sin(1.9 * Math.floor(cycle) + 1);
    attack = strength * (1 - smooth(phase / .36));
    input = strength * (.12 + .88 * smooth(phase / .16) * (1 - smooth((phase - .34) / .62)));
    sampleVoice(voiceTime, input);
    sub = band(1, 2); bass = band(2, 5); lowMid = band(5, 10); mid = band(10, 32);
    presence = band(32, 80); air = band(80, 128);
    if (syllable !== Math.floor(cycle)) { syllable = Math.floor(cycle); launch(strength); }
  }
  pressure = unit(.55 * input + .35 * bass + .30 * attack);
  const motion = reduced.matches ? .35 : 1;
  const s2 = .085 * voiceLift(sub) + .075 * voiceLift(bass);
  const s3 = .095 * voiceLift(lowMid) + .030 * voiceLift(input);
  const s5 = .050 * voiceLift(mid) + .012 * voiceLift(input), s7 = .028 * voiceLift(presence);
  const k = motion * .27 / Math.max(.27, s2 + s3 + s5 + s7);
  const amplitude = motion * Math.min(2.4, 2 * voiceLift(presence) + voiceLift(air));
  const tempoTarget = motion * .6 * hz * smooth(input / .15);
  const oxygenTarget = unit(.12 + .5 * mid + .45 * input);
  const steps = Math.ceil(elapsed / .00417), dt = elapsed / steps;
  for (let i = 0; i < steps; i++) {
    voice += (input - voice) * (1 - Math.exp(-dt / (input > voice ? .060 : .220)));
    const shear = 10 * voice + 22 * attack + 2 * Math.abs(rips[lead].pull.v);
    const target = 1 / (1 + shear / 1.8);
    structure += (target - structure) * (1 - Math.exp(-dt / (target < structure ? .040 : .450)));
    oxygen += (oxygenTarget - oxygen) * (1 - Math.exp(-dt / (oxygenTarget > oxygen ? .180 : .900)));
    membranePhase += (2 + 5 * pressure) * dt;
    membraneAmp += (amplitude - membraneAmp) * (1 - Math.exp(-dt / .085));
    if (!amplitude && membraneAmp < .0001) membraneAmp = 0;
    stepRips(dt);
    leanX.follow(reduced.matches || hand.held ? 0 : aimX, 12, dt);
    leanY.follow(reduced.matches || hand.held ? 0 : aimY, 12, dt);
    const omega = 16 + 18 * (1 - structure), damping = 1 + .60 * structure;
    a2.follow((speaking ? .02 : idle2) + k * s2, omega, dt, damping);
    a3.follow((speaking ? .02 + .01 * voice : idle3) + k * s3, omega, dt, damping);
    a5.follow((speaking ? .01 + .01 * voice : idle5) + k * s5, omega, dt, damping);
    a7.follow(k * s7, omega, dt);
    gather.follow(speaking ? .15 - .05 * voice : .35, 4, dt);
    clot.follow(speaking ? .25 - .13 * voice : .40, 4, dt);
    heat.follow(speaking ? .45 + .35 * voice : .20, 6, dt);
    drip.follow(speaking ? 0 : 1, 9, dt);
    const blend = 1 - Math.exp(-9 * dt);
    baseFlow += ((speaking ? .9 + 3 * voice : 1.35) - baseFlow) * blend;
    baseSwirl += ((speaking ? .15 + .15 * voice : .33) - baseSwirl) * blend;
    tempo += (tempoTarget - tempo) * (1 - Math.exp(-dt / .25));
    const rate = Math.min(9, baseFlow / (.12 + .88 * structure) + tempo);
    flowPhase += rate * dt;
    swirlPhase += (baseSwirl + 2.1 * voiceLift(pressure)) * dt;
    dripPhase += (.09 + rate * .13) * dt;
  }
  stepLiquid(elapsed);
  if (beatAge < 1) {
    if (beatAge < 0 && beatAge + elapsed >= 0) pushWave(.72, true);
    if (beatAge < .22 && beatAge + elapsed >= .22) pushWave(.432, true);
    beatAge += elapsed;
  }
}

function bump(offset, width) {
  const x = offset / width;
  return Math.exp(-x * x);
}
// Outline sampled counterclockwise from the logo's right shoulder, excluding the drip.
const outline = [
  217, 215, 213, 212, 211, 210, 208, 206, 202, 199, 196, 193, 192, 194, 200, 209,
  224, 239, 251, 258, 261, 259, 252, 239, 221, 203, 193, 189, 191, 194, 199, 205,
  212, 218, 222, 223, 217, 205, 197, 195, 201, 210, 213, 212, 207, 203, 206, 216,
  221, 204, 185, 175, 171, 170, 172, 179, 188, 197, 203, 208, 211, 214, 216, 217,
];
function logoRadius(angle) {
  const index = angle * 64 / tau, i = Math.floor(index), t = index - i;
  const a = outline[(i - 1) & 63], b = outline[i & 63], c = outline[(i + 1) & 63], d = outline[(i + 2) & 63];
  return b + .5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));
}
function contour(a) {
  let warp = a, field = 0, membrane = 0;
  for (let i = 0; i < 2; i++) {
    const r = rips[i], x = r.pull.x;
    if (!x) continue;
    const d = a - r.angle.x, side = i === 0 ? 1 : -1, c = Math.cos(d);
    membrane += x * Math.exp(3 * (c - 1));
    warp += .26 * x * Math.sin(d);
    field += x * (4.5 * Math.exp(18 * (c - 1)) + 3.2 * c -
      8.5 * Math.exp(10 * (Math.cos(d + .72 * side) - 1)) - 4 * Math.exp(12 * (Math.cos(d - .80 * side) - 1)));
  }
  field += membraneAmp * (.35 + .65 * unit(membrane)) * Math.sin(5 * a - membranePhase);
  for (let i = 0; i < 4; i++) {
    const w = waves[i];
    if (w.age >= .55) continue;
    const gain = w.strength * (1 - w.age / .55);
    if (w.radial) field += 1.2 * gain * Math.sin(tau * w.age / .55);
    else field += 2.8 * gain * bump(Math.cos(a - w.aim) - (1 - 3.2 * w.age), .16);
  }
  const ripple = a2.x * Math.sin(2 * warp + flowPhase) + a3.x * Math.cos(3 * warp - .8 * flowPhase) +
    a5.x * Math.sin(5 * warp + .65 * flowPhase) + a7.x * Math.cos(7 * warp - flowPhase);
  field += leanX.x * Math.cos(a) + leanY.x * Math.sin(a);
  const edge = cellRadius * coreScale * (logoRadius(warp) / 211 + ripple) + field;
  if (edge > 46) return 46 + 8 * (1 - Math.exp(-(edge - 46) / 8));
  if (edge < 20) return 14 + 6 * Math.exp((edge - 20) / 6);
  return edge;
}
function conserveArea() {
  coreScale = 1;
  let area = 0, exposed = 0;
  for (let i = 0; i < 96; i++) {
    const radius = contour(tau * i / 96);
    area += radius * radius * tau / 192;
  }
  for (let i = 0; i < 2; i++) {
    const r = rips[i], length = r.tip - 22, bulb = 4.6 * smooth(r.pull.x / .65);
    if (!bulb) continue;
    const neck = 1.5 - .45 * (1 - structure) * smooth(r.pull.x);
    for (let j = 0; j < 20; j++) {
      const s = (j + .5) / 20, edge = contour(r.angle.x + r.bend * s * s);
      const width = 7.4 - (7.4 - neck) * smooth(s / .68) + (bulb - neck) * smooth((s - .74) / .26);
      exposed += 2 * width * clamp(22 + length * (s + .025) - edge, 0, length / 20);
    }
    exposed += .25 * tau * bulb * bulb * smooth((r.tip + bulb - contour(r.angle.x + r.bend)) / bulb);
  }
  coreScale = clamp(Math.sqrt(Math.max(0, Math.PI * cellRadius * cellRadius - exposed) / area), .90, 1.04);
  const phase = idleTime * .9 % 1;
  const pulse = bump(phase - .17, .072) + .55 * bump(phase - .36, .085);
  coreScale *= 1 + .024 * pulse;
  flare = .055 * pulse;
  if (beatAge >= 0 && beatAge < 1) {
    const pulse = bump(beatAge - .12, .10) + .6 * bump(beatAge - .34, .12);
    flare = .55 * pulse;
    coreScale *= 1 + .12 * pulse * smooth(beatAge / .09) * (reduced.matches ? .30 : 1);
  }
  for (let i = 0; i < 512; i++) radii[i] = contour(tau * i / 512);
}

// Zero curvature: both canvases use the same linear 124-unit span.
let n = 320, pixels = n * n, zoom = n / 124;
const pixel = x => n / 2 + x * zoom;
const axis = new Float32Array(n);
const raster = new OffscreenCanvas(n, n), rasterCtx = raster.getContext('2d');
let image = rasterCtx.createImageData(n, n), rgba = image.data;
const field = () => new Float32Array(pixels);
const phi = field(), phiR = field(), phiS = field(), psi = field(), vx = field(), vy = field();
const restPhi = field(), restD = field(), film = field(), distance = field(), height = field();
const absorption = field(), waveGlow = field(), bins = new Float64Array(60);
const px = field(), py = field(), rho = field(), theta = field(), fraction = field(), edgeWindow = field();
let texelArea;
const lut = new Int32Array(pixels), ray = new Float32Array(512), slope = new Float32Array(512), membrane = new Float32Array(512);
const gamma = new Float32Array(1024), gaussian = new Float32Array(1025);
for (let i = 0; i < 1024; i++) gamma[i] = (i / 1023) ** (1 / 2.2);
for (let i = 0; i <= 1024; i++) gaussian[i] = Math.exp(-i / 128);
function configureGrid(size) {
  n = size; pixels = n * n; zoom = n / 124;
  texelArea = 1 / (zoom * zoom);
  if (raster.width !== n) {
    raster.width = raster.height = n;
    image = rasterCtx.createImageData(n, n);
    rgba = image.data;
  }
  for (let i = 0; i < n; i++) axis[i] = (i + .5 - n / 2) / zoom;
  for (let i = 0; i < pixels; i++) {
    const x = axis[i % n], y = axis[Math.floor(i / n)];
    const angle = Math.atan2(y, x), u = (angle / tau + 1) * 512;
    px[i] = x; py[i] = y;
    rho[i] = Math.sqrt(x * x + y * y);
    theta[i] = angle;
    lut[i] = Math.floor(u) % 512;
    fraction[i] = u - Math.floor(u);
    edgeWindow[i] = smooth((61 - Math.max(Math.abs(x), Math.abs(y))) / 7);
  }
  if (active) restFields();
}
configureGrid(n);
function stampLiquid(rest) {
  phi.fill(0); phiR.fill(0); phiS.fill(0); psi.fill(0); vx.fill(0); vy.fill(0);
  for (let j = 0; j < 64; j++) {
    const p = particles[j], radius = Math.fround(p.r);
    const k = rest ? 1 : inCore(p);
    if (k <= .001) continue;
    const cx = Math.fround(rest ? p.restX : p.x), cy = Math.fround(rest ? -p.restY : -p.y);
    const ux = Math.fround(p.x - p.mx), uy = Math.fround(p.my - p.y);
    const speed = rest ? 0 : Math.sqrt(p.vx * p.vx + p.vy * p.vy);
    const stretch = speed > 30 ? 1 + Math.min(.22, speed / 900) : 1;
    const ex = speed > 30 ? p.vx / speed : 1, ey = speed > 30 ? -p.vy / speed : 0;
    const sharp = Math.min(13.5, 2.60 * radius), support = sharp * sharp, inv = 1 / support;
    const pad = Math.max(sharp * stretch, 12);
    const left = Math.max(0, Math.floor(pixel(cx - pad))), top = Math.max(0, Math.floor(pixel(cy - pad)));
    const right = Math.min(n, Math.ceil(pixel(cx + pad))), bottom = Math.min(n, Math.ceil(pixel(cy + pad)));
    const density = k * p.area * (3 / (3.14159265 * 144));
    const ax = ex / stretch, ay = ey / stretch, bx = ey * stretch, by = -ex * stretch;
    for (let row = top; row < bottom; row++) {
      const dy = axis[row] - cy;
      for (let col = left; col < right; col++) {
        const i = row * n + col, dx = axis[col] - cx, d2 = dx * dx + dy * dy;
        if (d2 < 144) {
          const wide = 1 - d2 / 144;
          psi[i] += density * wide * wide;
        }
        let ell = d2;
        if (stretch > 1.001) {
          const along = dx * ax + dy * ay, across = dx * bx + dy * by;
          ell = along * along + across * across;
        }
        if (ell >= support) continue;
        const t = 1 - ell * inv, w = k * t * t;
        phi[i] += w; phiR[i] += w * radius; phiS[i] += w * p.s;
        vx[i] += w * ux; vy[i] += w * uy;
      }
    }
  }
}
function liquidDistance(i) {
  if (phi[i] <= .0001) return 4;
  const g = 1.35 * phiR[i] / phi[i];
  const x = phi[i] - (.58 + .28 * smooth((psi[i] - .30) / .45));
  if (x < 0) return Math.min(4, -x * g);
  const e = x * g, deep = 11 * smooth((psi[i] - .44) / .42) * smooth(x / .28);
  return -Math.min(11, e / (1 + e / 3.5) + deep);
}
function union(a, b, k) {
  const h = Math.max(k - Math.abs(a - b), 0);
  return Math.min(a, b) - .25 * h * h / k;
}
function prepareRays() {
  const angle = -rips[lead].angle.x;
  for (let i = 0; i < 512; i++) {
    const j = (512 - i) & 511, a = i * tau / 512;
    ray[i] = radii[j];
    const derivative = (radii[(j + 511) & 511] - radii[(j + 1) & 511]) * (256 / tau) / radii[j];
    slope[i] = 1 / Math.sqrt(1 + derivative * derivative);
    const lobe = Math.exp(3 * (Math.cos(a - angle) - 1));
    membrane[i] = membraneAmp * Math.sin(8 * a - membranePhase) * (.25 + .75 * lobe);
  }
}
let inset = 0;
function liquidFields(wet, mean) {
  const r = rips[lead];
  let cx = 0, cy = 0, rx = 0, ry = 0;
  if (r.pull.x > .35) {
    cx = r.tip * Math.cos(r.angle.x + r.bend); cy = -r.tip * Math.sin(r.angle.x + r.bend);
    rx = ry = 4.6 * smooth(r.pull.x / .65) * smooth(r.pull.x);
  }
  const weight = unit(drip.x), bob = Math.sin(dripPhase * tau);
  const base = contour(-tau / 4), tip = base + (10 + 1.9 * bob) * weight;
  const dropX = leanX.x * .8 + .65 * Math.sin(idleTime * 1.9);
  const dropRadius = (4.45 + .42 * bob) * weight;
  const satellite = base - 1.5 + 1.4 * Math.sin(2.2 * idleTime);
  const settle = smooth((mean - .65) / .35);
  const reaching = rips[0].pull.x > .001 || rips[1].pull.x > .001;
  const reach = Math.max(...radii, rips[0].tip, rips[1].tip);
  inset = wet || tearAge < .45 ? 0 : Math.max(0, Math.floor(pixel(-Math.max(reach + 8, tip + dropRadius + 2))));
  distance.fill(4);
  if (wet) { stampLiquid(false); bins.fill(0); }
  let target = 0, below = 0;
  for (let row = inset; row < n - inset; row++) {
    const end = (row + 1) * n - inset;
    for (let i = row * n + inset; i < end; i++) {
      if (rho[i] > reach + 7 && (!wet || !phi[i]) && (py[i] < base || Math.abs(px[i] - dropX) > 8)) continue;
      const a = lut[i], b = (a + 1) & 511, t = fraction[i];
      const radius = ray[a] + t * (ray[b] - ray[a]);
      let core = (rho[i] - radius) * (slope[a] + t * (slope[b] - slope[a]));
      if (!wet && reaching && rho[i] < 65) core = rasterRip(i, rasterRip(i, core, rips[lead]), rips[1 - lead]);
      if (rx > 0) {
        const x = (px[i] - cx) / rx, y = (py[i] - cy) / ry;
        core = union(core, (Math.sqrt(x * x + y * y) - 1) * Math.min(rx, ry), 2.5);
      }
      if (weight > .01 && py[i] > base - 9 && Math.abs(px[i] - dropX) < 16) {
        const x = px[i] - dropX, y = py[i] - tip;
        const neck = Math.max(0, base - py[i], y);
        core = union(core, Math.sqrt(x * x + neck * neck) - 1.55 * weight, 5 * weight);
        core = union(core, Math.sqrt(x * x + y * y) - dropRadius, 2.2 * weight);
        const dx = x - 10.5, dy = py[i] - satellite;
        core = Math.min(core, Math.sqrt(dx * dx + dy * dy + .6 * dx * dy) - 1.8 * weight);
      }
      if (!wet) { distance[i] = core; continue; }
      const body = clamp(core, -11, 4);
      if (body < 0) target += texelArea;
      if (!phi[i] && !settle) continue;
      const w = Math.max(settle, phiS[i] / Math.max(.0001, phi[i], restPhi[i]));
      const d = liquidDistance(i) + w * (body - restD[i]);
      distance[i] = d;
      film[i] = (1 - w) * (1 - smooth((psi[i] - .5) / .45));
      if (d < -3) below += texelArea;
      else if (d < 3) bins[Math.min(59, Math.floor(30 + d * 10))] += texelArea;
    }
  }
  if (!wet) return;
  let coreArea = 0, totalArea = 0;
  for (const p of particles) {
    coreArea += p.area * inCore(p);
    totalArea += p.area;
  }
  target *= coreArea / totalArea;
  let delta = 2.2;
  if (below >= target) delta = -3;
  else {
    for (let i = 0; i < 60; i++) {
      if (below + bins[i] >= target) {
        delta = Math.min(2.2, (i + (target - below) / bins[i] - 30) * .1);
        break;
      }
      below += bins[i];
    }
  }
  for (let i = 0; i < pixels; i++) distance[i] -= delta;
}
function rasterRip(i, d, r) {
  if (r.pull.x <= 0) return d;
  const cap = Math.max(0, 22 - rho[i], rho[i] - r.tip);
  if (cap >= Math.min(d, 4) + 5.4 + 3.5) return d;
  const s = unit((rho[i] - 22) / (r.tip - 22));
  const delta = theta[i] + r.angle.x + r.bend * s * s;
  const offset = rho[i] * (delta - Math.round(delta / tau) * tau);
  const width = 5.4 * (1 - .85 * s);
  if (Math.abs(offset) >= d + Math.max(1.1, width) + 3.5) return d;
  const q = (s - .68) / .12, neck = gaussian[Math.min(1024, Math.round(q * q * 128))];
  const w = Math.max(1.1, width * (1 - .35 * unit(r.pull.x) * (1 - structure) * neck));
  return union(d, Math.sqrt(offset * offset + cap * cap) - w, 3.5);
}
function deposit(cx, cy, radius, strength, raised) {
  const left = Math.max(0, Math.floor(pixel(cx - radius))), top = Math.max(0, Math.floor(pixel(cy - radius)));
  const right = Math.min(n, Math.ceil(pixel(cx + radius))), bottom = Math.min(n, Math.ceil(pixel(cy + radius)));
  for (let row = top; row < bottom; row++) {
    for (let col = left; col < right; col++) {
      const i = row * n + col;
      if (distance[i] >= 0) continue;
      const x = px[i] - cx, y = py[i] - cy, q2 = (x * x + y * y) / (radius * radius);
      if (q2 >= 1) continue;
      if (raised) {
        const bump = 6.75 * q2 * (1 - q2) * (1 - q2) * strength;
        height[i] += bump;
        absorption[i] += .08 * bump;
      } else absorption[i] += strength * (1 - q2);
    }
  }
}
function deposits(wet) {
  const core = cellRadius * coreScale;
  for (let j = 0; j < 22; j++) {
    const raised = j < 14, i = raised ? j : j - 14;
    const rho = .34 + .083 * i;
    const radius = core * (raised ? .20 + .58 * Math.sqrt(i / 13) : rho + (.49 - rho) * gather.x);
    const angle = raised ? 2.399963 * i + swirlPhase + .046 * flowPhase * (1 - i / 20) : i * 2.399 + swirlPhase * (1.25 - rho);
    const x = radius * Math.cos(angle), y = radius * Math.sin(angle);
    let cx = x, cy = y;
    for (let k = 0; k < 2; k++) {
      const r = rips[k], dx = Math.cos(r.angle.x), dy = Math.sin(r.angle.x);
      const along = x * dx + y * dy, across = y * dx - x * dy;
      const force = r.pull.x * smooth((along + 30) / 46);
      const push = force * (9 + .29 * along), squeeze = force * .38 * across;
      cx += push * dx + squeeze * dy; cy += push * dy - squeeze * dx;
    }
    if (raised && wet) {
      let weight = 0, dx = 0, dy = 0;
      for (let k = 0; k < 64; k++) {
        const p = particles[k], u = p.mx - cx, v = p.my - cy;
        const w = Math.max(0, 1 - (u * u + v * v) / 144);
        weight += w * w; dx += w * w * (p.x - p.mx); dy += w * w * (p.y - p.my);
      }
      if (weight > 0) { cx += dx / weight; cy += dy / weight; }
    }
    if (raised) deposit(cx, -cy, 3.2, .085, true);
    else deposit(cx, -cy, core * (.25 + .12 * unit(clot.x)), 1.8 * unit(clot.x), false);
  }
}
function surface(wet) {
  const t = tearAge / .45, range = tearDistance + 12 * t - 9 * t * t;
  const x1 = range * Math.cos(tearAngle + .36 * t), y1 = -range * Math.sin(tearAngle + .36 * t);
  const x2 = range * Math.cos(tearAngle - .28 * t), y2 = -range * Math.sin(tearAngle - .28 * t);
  const reaching = wet && (rips[0].pull.x > .001 || rips[1].pull.x > .001);
  height.fill(0); absorption.fill(0); waveGlow.fill(0);
  for (let i = 0; i < pixels; i++) {
    let d = distance[i];
    if ((reaching || t < 1) && rho[i] < 65) {
      if (reaching) d = rasterRip(i, rasterRip(i, d, rips[lead]), rips[1 - lead]);
      if (t < 1) {
        d = union(d, Math.sqrt((px[i] - x1) ** 2 + (py[i] - y1) ** 2) - 2.1 * (1 - t * t), 2.2);
        if (twin) d = union(d, Math.sqrt((px[i] - x2) ** 2 + (py[i] - y2) ** 2) - 1.2 * (1 - t * t), 2.2);
      }
      distance[i] = d;
    }
    if (d >= 0) continue;
    const a = lut[i], b = (a + 1) & 511, v = 1 - unit(-d / 11);
    let crest = 0;
    for (let j = 0; j < 4; j++) {
      const w = waves[j];
      if (w.age >= .55) continue;
      const front = rho[i] / 31 - 3.2 * w.age, attenuation = front * front / .018 + 4 * w.age;
      if (attenuation < 8) crest += w.strength * gaussian[Math.round(attenuation * 128)];
    }
    waveGlow[i] = crest;
    const h = 9 * Math.sqrt(1 - v * v) + (membrane[a] + fraction[i] * (membrane[b] - membrane[a])) * unit(rho[i] / 31);
    height[i] = Math.max(0, h + 1.6 * crest);
  }
  deposits(wet);
}

const hdrR = field(), hdrG = field(), hdrB = field();
const brightR = field();
const logoPixels = new Uint8ClampedArray(256 * 256 * 4);
const logo = $('.brand img');
logo.decode().then(() => {
  const source = new OffscreenCanvas(256, 256).getContext('2d');
  source.drawImage(logo, 0, 0, 256, 256);
  // Replace the printed cursor with dark glass before the live cursor moves independently.
  source.beginPath();
  source.moveTo(118, 108); source.lineTo(136, 123); source.lineTo(129, 124);
  source.lineTo(134, 133); source.lineTo(129, 136); source.lineTo(124, 126); source.lineTo(118, 130);
  source.closePath();
  source.lineWidth = 3;
  source.strokeStyle = source.fillStyle = '#270205';
  source.stroke(); source.fill();
  logoPixels.set(source.getImageData(0, 0, 256, 256).data);
  restart();
}).catch(() => { /* Local file previews can block canvas readback. Keep procedural shading. */ });
const linear = Float32Array.from({ length: 256 }, (_, i) => (i / 255) ** 2.2);
function sample(i, tx, ty) {
  const top = logoPixels[i] + tx * (logoPixels[i + 4] - logoPixels[i]);
  const bottom = logoPixels[i + 1024] + tx * (logoPixels[i + 1028] - logoPixels[i + 1024]);
  return linear[Math.round(top + ty * (bottom - top))];
}
const scratch = new Float32Array(pixels / 2), half = new Float32Array(pixels / 4), quarter = new Float32Array(pixels / 16);
function plasmaSin(angle) {
  const x = angle * .15915494, t = x - Math.round(x);
  const y = 8 * t * (1 - 2 * Math.abs(t));
  return y * (.775 + .225 * Math.abs(y));
}
function shade(wet) {
  const cs = Math.cos(swirlPhase * .35), sn = Math.sin(swirlPhase * .35);
  const flow = flowPhase * .55;
  const glintX = 3.8 * Math.sin(.83 * idleTime), glintY = 1.6 * Math.cos(1.16 * idleTime);
  let pullX = 0, pullY = 0;
  for (let i = 0; i < 2; i++) {
    const r = rips[i];
    pullX += unit(r.pull.x) * Math.cos(r.angle.x);
    pullY -= unit(r.pull.x) * Math.sin(r.angle.x);
  }
  const energy = .55 * voice + .45 * pressure + .45 * (heat.x - .20) + flare;
  const c = unit(clot.x), clarity = 1 - .94 * c * c * c;
  const po2 = 18 + 62 * unit(oxygen), cubic = po2 * po2 * po2, sat = cubic / (cubic + 17576);
  const albedoR = (.25 + .39 * sat) * (1 - .74 * c * c * c), albedoG = .021 + .054 * sat, albedoB = .041 + .011 * sat;
  const specGain = .72 + .65 * air;
  brightR.fill(0);
  for (let i = Math.max(n + 1, inset * n); i < pixels - Math.max(n + 1, inset * n); i++) {
    const d = distance[i];
    if (d >= .4 || i % n === 0 || i % n === n - 1) continue;
    const dx = (height[i - 1] - height[i + 1]) * (.5 * zoom), dy = (height[i - n] - height[i + n]) * (.5 * zoom);
    const nz = 1 / Math.sqrt(1 + dx * dx + dy * dy), nx = dx * nz, ny = dy * nz;
    const key = -.54986255 * nx - .61984506 * ny + .55986005 * nz;
    const diffuse = .05 + .18 * unit((key + .35) / 1.35);
    const grazing = (1 - nz) * (1 - nz), depth = smooth(-d / 9) * (1 - grazing);
    const x = px[i], y = py[i], stretch = smooth((x * pullX + y * pullY + 24) / 52);
    let u = x - 12 * stretch * pullX, v = y - 12 * stretch * pullY;
    if (wet && phi[i] > .05) { u -= vx[i] / phi[i]; v -= vy[i] / phi[i]; }
    const a = .14 * (cs * u - sn * v), b = .14 * (sn * u + cs * v);
    const swirl = plasmaSin(a + 1.4 * plasmaSin(b + flow));
    const curl = plasmaSin(b - 1.7 * swirl - flow);
    const pocket = plasmaSin(a + b + 2.2 * curl + flow);
    const eddy = smooth(.48 + .36 * pocket - .38 * swirl);
    const fold = plasmaSin(3.2 * a - 2.8 * b + 2.1 * pocket + curl);
    const strand = 1 - Math.abs(plasmaSin(2.4 * b + 1.8 * swirl + 1.3 * curl + .58 * pocket + .32 * fold + flow));
    const pair = strand * strand, vein = pair * pair * pair;
    const trans = clarity / (1 + absorption[i]);
    const inner = trans * (.002 + .034 * (1 - eddy) + .4 * energy + .5 * waveGlow[i]);
    const ribbon = trans * (vein + .32 * pair * fold * fold) * (.03 + .35 * energy);
    const tx = clamp(126.25 + 1.63 * u + 2.6 * swirl + 1.1 * pocket, 0, 254);
    const ty = clamp(118.75 + 1.63 * v + 2.2 * curl - 1.2 * swirl, 0, 254);
    const index = 4 * (Math.floor(tx) + 256 * Math.floor(ty));
    const fx = tx - Math.floor(tx), fy = ty - Math.floor(ty);
    const glass = .95 + .15 * depth + .2 * energy;
    const dot = unit(-.43 * nx - .51 * ny + .745 * nz);
    const x2 = dot * dot, x4 = x2 * x2, x8 = x4 * x4, x16 = x8 * x8, x32 = x16 * x16;
    const across = (.75 * x - .66 * y - glintX) * .115, arc = (.66 * x + .75 * y + 31 + glintY - 2.6 * across * across) * .65;
    const crescent = unit(1 - arc * arc - across * across) * smooth(-d * .45);
    const spec = 4 * x32 * x32 * x32 * specGain + 5 * crescent * crescent;
    const rim = grazing * unit(.68 * nx + .73 * ny + .55) * (1 + presence);
    const meniscus = smooth(1 + d * 1.25);
    let red = glass * sample(index, fx, fy) + .002 + albedoR * diffuse * .065 + inner + ribbon + spec + .62 * rim + .38 * meniscus;
    let green = glass * sample(index + 1, fx, fy) + albedoG * diffuse * .025 + .012 * inner + .09 * ribbon + spec + .035 * rim;
    let blue = glass * sample(index + 2, fx, fy) + albedoB * diffuse * .045 + .015 * inner + .07 * ribbon + spec + .044 * rim;
    if (wet && film[i] > 0) {
      const thinRim = film[i] * (.22 + .78 * (1 - nz)), thick = height[i] / 9;
      red += thinRim * .24 * gaussian[Math.round(205 * thick)];
      green += thinRim * .012 * gaussian[Math.round(640 * thick)];
      blue += thinRim * .016 * gaussian[Math.min(1024, Math.round(896 * thick))];
    }
    hdrR[i] = red; hdrG[i] = green; hdrB[i] = blue;
    const weight = smooth(.5 - d * 1.6) * smooth(red / .55);
    brightR[i] = red * weight;
  }
}
function down(src, dst, size) {
  const h = size / 2;
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < h; x++) {
      const i = y * size + 2 * x, left = x === 0 ? i : i - 1, right = Math.min(i + 2, (y + 1) * size - 1);
      scratch[y * h + x] = (src[left] + src[right] + 3 * (src[i] + src[i + 1])) * .125;
    }
  }
  for (let y = 0; y < h; y++) {
    const mid = 2 * y * h, top = Math.max(0, mid - h), bottom = Math.min(2 * y + 2, size - 1) * h;
    for (let x = 0; x < h; x++) {
      dst[y * h + x] = (scratch[top + x] + scratch[bottom + x] + 3 * (scratch[mid + x] + scratch[mid + h + x])) * .125;
    }
  }
}
function up(src, dst, size, combine) {
  const h = size / 2;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < h; x++) {
      const i = y * h + x, j = y * size + 2 * x;
      scratch[j] = src[i];
      scratch[j + 1] = (src[i] + src[y * h + Math.min(x + 1, h - 1)]) * .5;
    }
  }
  for (let y = 0; y < size; y++) {
    const top = (y >> 1) * size, bottom = Math.min((y + 1) >> 1, h - 1) * size;
    for (let x = 0; x < size; x++) {
      const value = (scratch[top + x] + scratch[bottom + x]) * .5, i = y * size + x;
      dst[i] = combine ? (dst[i] + value) * .5 : value;
    }
  }
}
function bloom(channel) {
  down(channel, half, n);
  down(half, quarter, n / 2);
  up(quarter, half, n / 2, true);
  up(half, channel, n, false);
}
// CoreGraphics takes premultiplied bytes. ImageData takes straight alpha.
function channel(value, alpha) {
  return Math.min(Math.round(value * 255), alpha) * 255 / alpha;
}
function composite(gain) {
  rgba.fill(0);
  for (let i = 0; i < pixels; i++) {
    const d = distance[i];
    if (d >= .32 && brightR[i] <= .01) continue;
    const k = smooth(.5 - d * 1.6), energy = Math.max(brightR[i] - .01, 0);
    const decay = gaussian[Math.min(1024, Math.round(230.4 * energy))];
    const under = (1 - k) * Math.min(.30, gain * (1 - decay)) * edgeWindow[i];
    const alpha = Math.round((k + under) * 255);
    if (!alpha) continue;
    const r = hdrR[i] + .06 * brightR[i], g = hdrG[i], b = hdrB[i];
    const peak = Math.max(r, g, b), scale = 1 / Math.max(1 + .32 * peak, peak);
    rgba[4 * i] = channel(k * gamma[Math.round(unit(r * scale) * 1023)] + under * .72, alpha);
    rgba[4 * i + 1] = channel(k * gamma[Math.round(unit(g * scale) * 1023)] + under * .025, alpha);
    rgba[4 * i + 2] = channel(k * gamma[Math.round(unit(b * scale) * 1023)] + under * .055, alpha);
    rgba[4 * i + 3] = alpha;
  }
}

const cursor = new Path2D('M-4.7 6.6 L-4.7 -6.1 -1.5 -3.8 1.5 -9.3 4.2 -8 1.4 -2.9 5.5 -2.3 Z');
function drawCursor(density) {
  const alpha = active ? smooth((density - .08) / .55) : 1;
  if (!alpha) return;
  const scale = blood.width * zoom / n, size = scale * (.8 + .2 * alpha + .02 * Math.sin(flowPhase));
  const angle = speaking ? 2 * Math.sin(flowPhase) * tau / 360 : 0;
  const dx = size * Math.cos(angle), dy = size * Math.sin(angle);
  ctx.save();
  ctx.setTransform(dx, -dy, -dy, -dx, blood.width / 2, blood.height / 2);
  ctx.globalAlpha = alpha;
  ctx.shadowBlur = 2.1 * scale;
  ctx.shadowColor = '#ff2424';
  ctx.lineJoin = 'round';
  ctx.lineWidth = .68;
  ctx.strokeStyle = '#ff2424';
  ctx.stroke(cursor);
  ctx.lineWidth = .38;
  ctx.strokeStyle = '#ff6b5e';
  ctx.stroke(cursor);
  ctx.restore();
}

const splashCanvas = $('#splash'), overlay = splashCanvas?.getContext('2d');
const pokeButton = $('#poke');
const stats = { frames: 0, coreMs: 0, overlayMs: 0, grid: n, videoPlaying: false, visible: false };
let ox = 0, oy = 0, S = 1, dpr = 1, centerX = 0, centerY = 0, dirty = null;
function measure() {
  const box = blood.getBoundingClientRect();
  S = box.width / 124 || 1;
  centerX = box.left + box.width / 2 + scrollX;
  centerY = box.top + box.height / 2 + scrollY;
  if (!overlay) return;
  const layer = splashCanvas.getBoundingClientRect();
  ox = centerX - scrollX - layer.left; oy = centerY - scrollY - layer.top;
  dpr = Math.min(1.5, devicePixelRatio);
  const w = Math.round(layer.width * dpr), h = Math.round(layer.height * dpr);
  if (splashCanvas.width !== w || splashCanvas.height !== h) {
    splashCanvas.width = w; splashCanvas.height = h;
    dirty = null;
  }
}
measure();
const layoutObserver = new ResizeObserver(measure);
layoutObserver.observe(blood);
if (overlay) layoutObserver.observe(splashCanvas);
window.addEventListener('resize', measure);
window.addEventListener('scrollend', measure);
document.fonts.ready.then(measure);

function bakeSprite(light) {
  const tile = new OffscreenCanvas(64, 64), paint = tile.getContext('2d');
  const bitmap = paint.createImageData(64, 64);
  for (let i = 0; i < 4096; i++) {
    const x = (i % 64 - 31.5) / 32, y = (Math.floor(i / 64) - 31.5) / 32;
    const r = Math.hypot(x, y);
    if (r >= 1) continue;
    const z = Math.sqrt(1 - r * r), rim = (1 - z) ** 2;
    const ruby = .021 + .21 * r ** 3 + .8 * rim + .36 * bump(r - .91, .045);
    let red = ruby, green = .001 + .012 * rim, blue = .003 + .026 * rim, alpha = .94;
    if (light) {
      const across = .75 * x - .66 * y, along = .66 * x + .75 * y;
      const spec = 4 * bump(along + .71 - .65 * across ** 2, .065) * bump(across, .28);
      const bounce = .92 * bump(along - .78, .15) * bump(across, .47);
      alpha = unit(spec + bounce);
      if (alpha < .003) continue;
      red = (spec + bounce) / alpha;
      green = (spec + .025 * bounce) / alpha;
      blue = (spec + .04 * bounce) / alpha;
    }
    const scale = 1 / Math.max(1 + .32 * red, red);
    bitmap.data[4 * i] = 255 * gamma[Math.round(red * scale * 1023)];
    bitmap.data[4 * i + 1] = 255 * gamma[Math.round(green * scale * 1023)];
    bitmap.data[4 * i + 2] = 255 * gamma[Math.round(blue * scale * 1023)];
    bitmap.data[4 * i + 3] = 255 * alpha * smooth((1 - r) * 32);
  }
  paint.putImageData(bitmap, 0, 0);
  return tile;
}
const bodySprite = bakeSprite(false), lightSprite = bakeSprite(true);
const stains = Array.from({ length: 96 }, () => ({ active: false }));
let randomState = 0xb100df, nextStain = 0, waveCooldown = 0;
function random() {
  randomState = (Math.imul(randomState, 1664525) + 1013904223) >>> 0;
  return randomState / 4294967296;
}
function emit(x, y, level) {
  for (let i = 0; i < 28 + 10 * level; i++) {
    const angle = random() < .78 ? Math.PI + (random() - .42) * 1.45 : tau * random();
    const speed = 300 + 480 * random(), vz = 180 + 240 * random();
    const vx = speed * Math.cos(angle), vy = speed * Math.sin(angle), flight = 2 * vz / 1100;
    Object.assign(stains[nextStain], {
      active: true, x, y, z: 0, vx, vy, vz, speed, age: 0, flight, hold: .35 + .45 * random(),
      startX: x, startY: y, landX: x + vx * flight, landY: y + vy * flight,
      r: .4 + 1.2 * random(), stretch: 1, trail: 0,
    });
    nextStain = (nextStain + 1) % stains.length;
  }
}
function stepStains(dt) {
  waveCooldown -= dt;
  for (const s of stains) {
    if (!s.active) continue;
    s.age += dt;
    const landed = s.age - s.flight;
    if (landed < 0) {
      s.z = s.age * (s.vz - 550 * s.age);
      s.x = s.startX + s.vx * s.age;
      s.y = s.startY + s.vy * s.age + s.z * .35;
      s.stretch = 1 + s.speed / 900;
      continue;
    }
    s.z = 0;
    const bead = smooth((landed - s.hold) / .18);
    s.stretch = 1 + (1 / Math.sqrt(clamp(s.vz / s.speed, .35, 1)) - 1) * (1 - bead);
    const home = unit((landed - s.hold - .18) / .42);
    s.x = s.landX * (1 - home * home); s.y = s.landY * (1 - home * home);
    s.trail = .085 * home;
    if (home < 1) continue;
    s.active = false;
    if (waveCooldown <= 0) { pushWave(.18, true); waveCooldown = .06; }
  }
}

function bead(p, radius, stretch, speed) {
  const x = (ox + p.x * S) * dpr, y = (oy - p.y * S) * dpr, r = radius * S * dpr;
  const a = r * stretch, b = r / stretch;
  if (x + a < 0 || y + a < 0 || x - a > splashCanvas.width || y - a > splashCanvas.height) return;
  const ux = speed ? p.vx / speed : 1, uy = speed ? -p.vy / speed : 0;
  overlay.setTransform(a * ux, a * uy, -b * uy, b * ux, x, y);
  overlay.drawImage(bodySprite, -1, -1, 2, 2);
  overlay.setTransform(b, 0, 0, b, x, y);
  overlay.drawImage(lightSprite, -1, -1, 2, 2);
}
function ligament(p) {
  const q = p.link;
  const dx = q.x - p.x, dy = q.y - p.y, length = Math.hypot(dx, dy);
  const limit = 9 * (p.r + q.r);
  if (length >= limit || length < 1 || Math.hypot(p.x, p.y) <= 44) return;
  const dot = (p.x * dx + p.y * dy) / length;
  const disc = dot * dot + 44 ** 2 - p.x ** 2 - p.y ** 2;
  const end = disc > 0 && dot < 0 ? Math.min(length, -dot - Math.sqrt(disc)) : length;
  const x = p.x + dx * end / length, y = p.y + dy * end / length;
  const w = .62 * p.r * (1 - smooth(length / limit)) * (1 - smooth(age / .32));
  const nx = -dy * w / length, ny = dx * w / length;
  const mx = (p.x + x) / 2, my = (p.y + y) / 2;
  overlay.beginPath();
  overlay.moveTo(p.x + nx, p.y + ny);
  overlay.quadraticCurveTo(mx, my, x + .4 * nx, y + .4 * ny);
  overlay.lineTo(x - .4 * nx, y - .4 * ny);
  overlay.quadraticCurveTo(mx, my, p.x - nx, p.y - ny);
  overlay.fillStyle = '#b60919'; overlay.fill();
}
function curve(points) {
  overlay.lineTo(points[0].x, points[0].y);
  for (let i = 1; i < points.length; i++) {
    const a = points[i - 2] || points[0], b = points[i - 1], c = points[i], d = points[i + 1] || c;
    overlay.bezierCurveTo(b.x + (c.x - a.x) / 6, b.y + (c.y - a.y) / 6,
      c.x - (d.x - b.x) / 6, c.y - (d.y - b.y) / 6, c.x, c.y);
  }
}
function ribbon() {
  const ordered = [...hand.strand].sort((a, b) => (a.x * hand.dx + a.y * hand.dy) - (b.x * hand.dx + b.y * hand.dy));
  const raw = [{ x: 21 * hand.dx, y: 21 * hand.dy, r: 5.5, area: 90 }, ...ordered];
  const points = raw.map((p, i) => {
    if (i === 0 || i === raw.length - 1) return p;
    const a = raw[i - 1], c = raw[i + 1];
    return { x: .25 * a.x + .5 * p.x + .25 * c.x, y: .25 * a.y + .5 * p.y + .25 * c.y, r: p.r, area: p.area };
  });
  const left = [], right = [], sheen = [];
  for (let i = 0; i < points.length; i++) {
    const p = points[i], prev = points[i - 1] || p, next = points[i + 1] || p;
    const dx = next.x - prev.x, dy = next.y - prev.y, length = Math.max(.25, Math.hypot(dx, dy));
    const spacing = length / (prev === p || next === p ? 1 : 2);
    const taper = 1 - .35 * (i / Math.max(1, points.length - 1));
    const w = clamp(p.area / (2.2 * spacing), 1.1, p.r * taper) * smooth(hand.pinch / .12);
    const nx = -dy * w / length, ny = dx * w / length;
    left.push({ x: p.x + nx, y: p.y + ny });
    right.push({ x: p.x - nx, y: p.y - ny });
    sheen.push({ x: p.x - .36 * w, y: p.y + .42 * w });
  }
  overlay.lineJoin = 'round'; overlay.lineCap = 'round';
  overlay.beginPath(); overlay.moveTo(left[0].x, left[0].y); curve(left); curve(right.reverse()); overlay.closePath();
  overlay.fillStyle = '#7c0310'; overlay.fill();
  overlay.strokeStyle = '#d91c2f'; overlay.lineWidth = .38; overlay.stroke();
  overlay.beginPath(); overlay.moveTo(sheen[0].x, sheen[0].y); curve(sheen);
  overlay.strokeStyle = '#ffbcc299'; overlay.lineWidth = .32; overlay.stroke();
}
function drawOverlay() {
  if (!overlay) return;
  const scale = S * dpr;
  let left = Infinity, right = -Infinity, top = Infinity, bottom = -Infinity;
  function include(x, y, radius) {
    const X = ox * dpr + x * scale, Y = oy * dpr - y * scale, pad = radius * scale + 3;
    left = Math.min(left, X - pad); right = Math.max(right, X + pad);
    top = Math.min(top, Y - pad); bottom = Math.max(bottom, Y + pad);
  }
  if (active) {
    for (const p of particles) {
      if (inCore(p) < 1) include(p.x, p.y, 2 * p.r);
      if (age < .32 && p.link && Math.hypot(p.x, p.y) > 44) {
        include(p.x, p.y, p.r); include(p.link.x, p.link.y, p.r);
      }
    }
  }
  if (hand.pinch) {
    include(0, 0, 30);
    for (const p of hand.strand) include(p.x, p.y, p.r + 1);
    // Include the Catmull-Rom control points even when the tip reverses direction.
    const pad = Math.max(right - left, bottom - top) / 6;
    left -= pad; right += pad; top -= pad; bottom += pad;
  }
  for (const s of stains) {
    if (!s.active) continue;
    include(s.x, s.y, 2 * s.r);
    if (s.trail) include(s.x + s.landX * s.trail, s.y + s.landY * s.trail, 1);
  }
  const current = left < right ? { left, right, top, bottom } : null;
  if (dirty) {
    left = Math.min(left, dirty.left); right = Math.max(right, dirty.right);
    top = Math.min(top, dirty.top); bottom = Math.max(bottom, dirty.bottom);
  }
  if (left >= right) return;
  overlay.resetTransform();
  overlay.clearRect(Math.floor(left), Math.floor(top), Math.ceil(right) - Math.floor(left), Math.ceil(bottom) - Math.floor(top));
  dirty = current;
  if (!current) return;
  overlay.setTransform(scale, 0, 0, -scale, ox * dpr, oy * dpr);
  if (age < .32 && active) for (const p of particles) if (p.link) ligament(p);
  if (hand.pinch) ribbon();
  overlay.beginPath();
  for (const s of stains) {
    if (!s.active || !s.trail) continue;
    overlay.moveTo(s.x, s.y); overlay.lineTo(s.x + s.landX * s.trail, s.y + s.landY * s.trail);
  }
  overlay.lineWidth = .56; overlay.strokeStyle = '#bc0b1caa'; overlay.stroke();
  overlay.lineWidth = .17; overlay.strokeStyle = '#ffabb1bb'; overlay.stroke();
  if (active) for (const p of particles) {
    const k = inCore(p);
    if (k >= 1) continue;
    const speed = Math.hypot(p.vx, p.vy);
    const pinch = hand.strand.includes(p) ? 1 - .7 * smooth(hand.pinch / .12) : 1;
    bead(p, p.r * Math.sqrt(1 - k) * pinch, 1 + Math.min(.85, speed / 900), speed);
  }
  for (const s of stains) if (s.active) bead(s, s.r, s.stretch, s.speed);
}

let frame = null, last = 0, armed = false, quietSince = -Infinity;
function drawBlood() {
  conserveArea();
  prepareRays();
  let mean = 1, density = 0;
  if (active) {
    let sum = 0;
    for (const p of particles) {
      const w = Math.max(0, 1 - (p.x * p.x + p.y * p.y) / 144);
      density += p.area * (3 / (Math.PI * 144)) * w * w;
      sum += p.s;
    }
    mean = sum / 64;
  }
  const wet = mean < 1;
  liquidFields(wet, mean);
  surface(wet);
  shade(wet);
  bloom(brightR);
  composite((.35 + .65 * mean) * (.16 + .14 * pressure));
  rasterCtx.putImageData(image, 0, 0);
  ctx.clearRect(0, 0, blood.width, blood.height);
  ctx.drawImage(raster, 0, 0, blood.width, blood.height);
  drawCursor(density);
}
let slowFrames = 0, fastFrames = 0;
function animate(now) {
  frame = null;
  const elapsed = clamp((now - last) * .001, 0, armed ? .0167 : .05);
  last = Math.max(last, now);
  if (elapsed > 0) armed = false;
  if (!hand.held && hand.pinch) {
    hand.pinch = Math.max(0, hand.pinch - elapsed);
    if (!hand.pinch) hand.strand = [];
  }
  stepStains(elapsed);
  stepVisual(elapsed);
  const start = performance.now();
  drawBlood();
  const painted = performance.now();
  drawOverlay();
  stats.frames++;
  stats.coreMs = painted - start; stats.overlayMs = performance.now() - painted;
  stats.grid = n;
  slowFrames = stats.coreMs > 5 ? slowFrames + 1 : 0;
  fastFrames = stats.coreMs <= 4.5 * (256 / 320) ** 2 ? fastFrames + 1 : 0;
  if (n === 320 && slowFrames >= 3) configureGrid(256);
  if (n === 256 && fastFrames >= 90 && !active) configureGrid(320);
  if (active || dirty || (stats.visible && (!reduced.matches || speaking || beatAge < 1 || now - quietSince < 4000))) {
    frame = requestAnimationFrame(animate);
  }
}
function restart() {
  if (stats.videoPlaying || frame !== null || (!stats.visible && !active && !dirty)) return;
  last = performance.now();
  frame = requestAnimationFrame(animate);
}
new IntersectionObserver(([entry]) => {
  stats.visible = entry.isIntersecting;
  restart();
}).observe($('#hero') || pokeButton);
reduced.addEventListener('change', () => {
  if (reduced.matches) {
    release(true);
    for (const s of stains) s.active = false;
    active = false; hand.pinch = 0; hand.strand = [];
  }
  restart();
});
mic.onclick = () => {
  speaking = !speaking;
  if (!speaking) quietSince = performance.now();
  toggle(mic, speaking);
  restart();
};
function splashAt(x, y, level) {
  if (hand.held) return;
  if (!stats.frames) conserveArea();
  poke(x, y, level, reduced.matches);
  armed = true;
  restart();
}
let previousClick = -Infinity, firstClick = -Infinity;
function tap(x, y) {
  const now = performance.now();
  let level = 1;
  if (now - previousClick <= 900) level = 2;
  if (now - firstClick <= 900) {
    level = 3;
    beatAge = -1.15;
    firstClick = previousClick = -Infinity;
  } else {
    firstClick = previousClick;
    previousClick = now;
  }
  splashAt(x, y, level);
}
function grab() {
  if (hand.id === null || hand.held || reduced.matches) return;
  if (!stats.frames) conserveArea();
  if (!active) seed();
  hand.held = true; hand.pinch = .12;
  aimX = aimY = 0;
  const distance = p => (p.x - hand.startX) ** 2 + (p.y - hand.startY) ** 2;
  const projection = p => p.x * hand.dx + p.y * hand.dy;
  hand.strand = [...particles].sort((a, b) => distance(a) - distance(b)).slice(0, 22)
    .sort((a, b) => projection(a) - projection(b));
  for (const [i, p] of hand.strand.entries()) p.u = (i + 1) / 22;
  for (const p of particles) p.link = null;
  age = 0;
  restart();
}
function release(cancelled) {
  clearTimeout(hand.timer);
  hand.id = null;
  if (!hand.held) return;
  hand.held = false;
  const fling = !cancelled && !reduced.matches;
  const fresh = performance.now() - hand.time < 80;
  for (const p of hand.strand) {
    const gain = fresh ? .45 * p.u : 0;
    p.vx = fling ? gain * hand.vx + 7 * (p.qx - p.x) * (1 - p.u) : 0;
    p.vy = fling ? gain * hand.vy + 7 * (p.qy - p.y) * (1 - p.u) : 0;
    launchParticle(p);
    p.u = 0;
  }
  age = fling ? 0 : .6;
  restart();
}
function track(event) {
  const x = (event.pageX - centerX) / S, y = (centerY - event.pageY) / S;
  const length = Math.hypot(x, y);
  if (hand.id === null) {
    if (event.pointerType === 'touch' || reduced.matches) return;
    const pull = 4.5 * (1 - smooth((length - 35) / 46)) / Math.max(30, length);
    aimX = x * pull; aimY = y * pull;
    return;
  }
  if (event.pointerId !== hand.id) return;
  const now = performance.now();
  if (x !== hand.x || y !== hand.y) {
    const rate = 1000 / Math.max(8, now - hand.time);
    hand.vx = (x - hand.x) * rate; hand.vy = (y - hand.y) * rate;
    hand.time = now;
  }
  hand.x = x; hand.y = y;
  if (length) { hand.dx = x / length; hand.dy = y / length; }
  if (Math.hypot(x - hand.startX, y - hand.startY) * S >= 8 || now - hand.down >= 160) grab();
}
pokeButton.style.touchAction = 'none';
pokeButton.addEventListener('pointerdown', event => {
  if (hand.id !== null || event.button !== 0 || !event.isPrimary) return;
  measure();
  pokeButton.setPointerCapture(event.pointerId);
  hand.id = event.pointerId;
  hand.down = hand.time = performance.now();
  hand.x = hand.startX = (event.pageX - centerX) / S;
  hand.y = hand.startY = (centerY - event.pageY) / S;
  hand.vx = hand.vy = 0; hand.dx = -1; hand.dy = 0;
  track(event);
  hand.timer = setTimeout(grab, 160);
});
pokeButton.addEventListener('pointermove', track);
pokeButton.addEventListener('pointerleave', () => { aimX = aimY = 0; });
pokeButton.addEventListener('pointerup', event => {
  if (event.pointerId !== hand.id) return;
  track(event);
  const tapped = !hand.held;
  release(false);
  if (tapped) tap(hand.x, hand.y);
});
for (const type of ['pointercancel', 'lostpointercapture']) {
  pokeButton.addEventListener(type, event => {
    if (event.pointerId === hand.id) release(true);
  });
}
pokeButton.addEventListener('click', event => {
  if (event.detail === 0) tap(0, 0);
});
window.bloodfallFluid = {
  splash(level = 1) { splashAt(0, 0, clamp(Math.round(level), 1, 3)); },
  setVideoPlaying(playing) {
    stats.videoPlaying = Boolean(playing);
    if (!playing) { restart(); return; }
    cancelAnimationFrame(frame);
    frame = null;
    release(true);
  },
};
if (new URLSearchParams(location.search).has('qa')) window.__bfFluidQa = { particles, stains, hand, stats };
