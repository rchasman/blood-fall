'use strict';

const hero = document.querySelector('#hero');
const splash = document.querySelector('#splash');
const blood = document.querySelector('#blood-canvas');
const poke = document.querySelector('#poke');
const mic = document.querySelector('#mic');
const logo = document.querySelector('.brand img');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const clamp = (x, low, high) => Math.max(low, Math.min(high, x));
const mix = (a, b, t) => a + (b - a) * t;
const random = (a, b) => mix(a, b, Math.random());
function smooth(x) {
  const t = clamp(x, 0, 1);
  return t * t * (3 - 2 * t);
}

const vertex = `#version 300 es
uniform vec4 uView, uBox;
out vec2 vP;
void main() {
  vec2 corner = vec2(gl_VertexID & 1, gl_VertexID >> 1);
  vP = mix(uBox.xy, uBox.zw, corner);
  gl_Position = vec4(vP * uView.xy + uView.zw, 0., 1.);
}`;

const fragment = `#version 300 es
precision highp float;
precision highp int;
layout(std140) uniform Particles { vec4 uA[96]; vec4 uB[96]; };
uniform ivec2 uRange;
uniform vec4 uCursor;
uniform float uDpr, uRadius, uTime;
uniform sampler2D uLogo;
in vec2 vP;
out vec4 color;

float sdCursor(vec2 p) {
  const vec2 path[7] = vec2[7](vec2(-35,54), vec2(35,-5), vec2(6,-9),
    vec2(25,-45), vec2(6,-54), vec2(-13,-17), vec2(-35,-33));
  float d = 1e6, signD = 1.;
  for (int i=0, j=6; i<7; j=i++) {
    vec2 a = path[i], e = path[j]-a, v = p-a;
    vec2 b = v - e*clamp(dot(v,e)/dot(e,e),0.,1.);
    d = min(d,dot(b,b));
    bvec3 side = bvec3(p.y >= a.y, p.y < path[j].y, e.x*v.y > e.y*v.x);
    if (all(side) || all(not(side))) signD = -signD;
  }
  return signD*sqrt(d);
}
vec3 encode(vec3 x) {
  x = clamp((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14),0.,1.);
  return mix(12.92*x,1.055*pow(x,vec3(1./2.4))-.055,step(vec3(.0031308),x));
}
void main() {
  const float T = .421875;
  float phi = 0., radius = 0.;
  vec2 g = vec2(0.), disp = vec2(0.), vel = vec2(0.);
  for (int i=uRange.x; i<uRange.x+uRange.y; ++i) {
    vec4 a = uA[i];
    vec2 d = vP-a.xy;
    float iR2 = .25/(a.z*a.z);
    float m = 1.-dot(d,d)*iR2;
    if (m <= 0.) continue;
    float w = m*m*m*a.w;
    phi += w;
    g -= 6.*m*m*iR2*d*a.w;
    disp += w*uB[i].xy;
    vel += w*uB[i].zw;
    radius += w*a.z;
  }
  float psi = (phi-T)/max(length(g),1e-3);
  float alpha = smoothstep(-.5,.5,psi*uDpr);
  if (alpha <= 0.) discard;
  vec2 q = vP + disp/phi;
  vec2 flow = q/uRadius;
  q += .034*uRadius*vec2(sin(flow.y*4.+uTime*.71),cos(flow.x*4.-uTime*.57));
  q -= clamp(vel/phi*.018,vec2(-12.),vec2(12.));
  vec2 uv = .5 + q*(215./1024.)/uRadius;
  vec3 material = textureLod(uLogo,uv,0.).rgb;
  float K = 2.25;
  float H = 1.55*radius/phi;
  float t = clamp((phi-T)/K,0.,1.);
  float s = sqrt(max(0.,1.-pow(1.-t,3.)));
  vec3 n = normalize(vec3(-g*H*(1.-t)*(1.-t)/K,s+1e-3));
  vec2 dome = (vP+disp/phi-vec2(-.04,.24)*uRadius)/uRadius;
  float body = smoothstep(1.2,2.05,phi);
  n = normalize(mix(n,vec3(dome*.85,1.),body));
  vec3 light = normalize(vec3(-.63,.72,.48));
  float diffuse = max(dot(n,light),0.);
  float thick = .43+1.23*s+.25*(1.-diffuse);
  vec3 transmission = exp(-vec3(.45,2.8,3.2)*thick);
  vec3 col = material*(.54+diffuse*.54)+transmission*vec3(.048,.003,.004);
  float fresnel = pow(1.-n.z,4.);
  col += vec3(.65,.012,.018)*fresnel + vec3(.22,.002,.001)*pow(1.-n.z,1.5);
  vec2 h = n.xy-mix(vec2(-.39,.46),vec2(-.325,.425),body);
  vec2 box = vec2(dot(h,vec2(.72,.694)),dot(h,vec2(-.694,.72)));
  box.y += 1.3*box.x*box.x;
  float panel = length(box/mix(vec2(.26,.061),vec2(.156,.032),body));
  float glint = length((h-vec2(.205,.1))/vec2(.034,.029));
  col += vec3(1.)*(6.*(1.-smoothstep(.68,1.,panel))+9.*(1.-smoothstep(.4,1.,glint)));
  col += vec3(.53,.31,.34)*exp(-panel*panel*.28);
  col += vec3(.95,.51,.48)*pow(max(dot(n,normalize(vec3(.74,-.59,.32))),0.),55.);
  if (uCursor.w > 0.) {
    float cursor = sdCursor((vP-uCursor.xy)/uCursor.z)*uCursor.z;
    float line = abs(cursor);
    col *= 1.-.76*uCursor.w*(1.-smoothstep(-1.,0.,cursor));
    col += uCursor.w*(vec3(1.5,.008,.001)*exp(-line*.41)
      +vec3(4.,.48,.23)*(1.-smoothstep(.32,.32+1./uDpr,line)));
  }
  col = encode(col);
  color = vec4(col*alpha,alpha);
}`;

function prepareLogo() {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 256;
  const ctx = canvas.getContext('2d');
  ctx.drawImage(logo, 0, 0, 256, 256);
  const image = ctx.getImageData(0, 0, 256, 256);
  const data = image.data;
  for (let i = 0; i < data.length; i += 4) {
    const x = i / 4 % 256, y = Math.floor(i / 1024);
    const fill = smooth((1.25 - Math.max(Math.abs(x - 127) / 11, Math.abs(y - 121) / 16)) * 4);
    const red = mix(data[i], 77 + 13 * Math.sin(x * .24 + y * .31), fill);
    const white = smooth((data[i + 1] - 45) / 95);
    const coverage = smooth((red - data[i + 1] * (1 - fill) - 7) / 20) + white;
    data[i] = mix(68, mix(red, 121, white), Math.min(coverage, 1));
    data[i + 1] = mix(data[i + 1], 3, Math.max(white, fill));
    data[i + 2] = mix(data[i + 2], 7, Math.max(white, fill));
    data[i + 3] = 255;
  }
  ctx.putImageData(image, 0, 0);
  return canvas;
}

const packed = new Float32Array(96 * 8);
function createRenderer(gl) {
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(shader));
    gl.attachShader(program, shader);
    gl.deleteShader(shader);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(program));
  gl.useProgram(program);
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  gl.clearColor(0, 0, 0, 0);
  gl.uniformBlockBinding(program, gl.getUniformBlockIndex(program, 'Particles'), 0);
  const buffer = gl.createBuffer();
  gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, buffer);
  gl.bufferData(gl.UNIFORM_BUFFER, packed.byteLength, gl.DYNAMIC_DRAW);
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.SRGB8_ALPHA8, gl.RGBA, gl.UNSIGNED_BYTE, prepareLogo());
  for (const param of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D, param, gl.LINEAR);
  for (const param of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, param, gl.CLAMP_TO_EDGE);
  const uniform = name => gl.getUniformLocation(program, name);
  const view = uniform('uView'), box = uniform('uBox'), range = uniform('uRange');
  const cursor = uniform('uCursor'), scale = uniform('uRadius'), clock = uniform('uTime'), pixel = uniform('uDpr');
  return () => {
    gl.viewport(0, 0, splash.width, splash.height);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.uniform4f(view, 2 / width, 2 / height, 2 * cx / width - 1, 1 - 2 * cy / height);
    gl.uniform1f(pixel, dpr);
    gl.uniform1f(scale, radius);
    gl.uniform1f(clock, time);
    const boxes = clusters();
    gl.bufferSubData(gl.UNIFORM_BUFFER, 0, packed);
    for (const b of boxes) {
      const pad = 2 * b.r + 2 + (b.core ? 26 : 0);
      gl.uniform4f(box, b.left - pad, b.bottom - pad, b.right + pad, b.top + pad);
      gl.uniform2i(range, b.start, b.count);
      gl.uniform4f(cursor, leanX - radius * .02, leanY + radius * .12 - recoil * 12,
        radius / 215 * (1 - .17 * recoil), b.core ? 1 - recoil : 0);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
    stats.frames++;
  };
}

const stats = { frames: 0, visible: true, videoPlaying: false, hits: {}, breaks: 0 };
const hand = { id: null, held: false, strand: [] };
let width, height, cx, cy, radius, dpr, mask, targets;
let time = 0, leanX = 0, leanY = 0, aimX = 0, aimY = 0, recoil = 0, beat = Infinity;
const dt = 1 / 120;
const gravity = 940;

// Evenly spaced samples of the inset contour in the original 1024 px artwork.
const contour = [
  [390,326],[403,292],[443,278],[485,294],[526,322],[571,343],
  [617,361],[649,396],[665,438],[670,484],[661,524],[632,556],
  [589,571],[547,590],[509,616],[462,615],[420,603],[398,563],
  [362,534],[336,503],[351,461],[373,419],[388,377],
];
function sample(i, count, scale, phase) {
  const index = (i + phase) * contour.length / count;
  const a = contour[Math.floor(index)], b = contour[Math.ceil(index) % contour.length];
  return [510, 458].map((center, axis) => mix(center, mix(a[axis], b[axis], index % 1), scale));
}
const homes = [
  ...contour,
  ...Array.from({ length: 17 }, (_, i) => sample(i, 17, .72, .4)),
  ...Array.from({ length: 12 }, (_, i) => sample(i, 12, .44, .1)),
  ...Array.from({ length: 5 }, (_, i) => sample(i, 5, .22, .63)),
  [510,458], [501,658,31], [501,686,19], [501,709,13], [503,731,15], [506,768,30], [579,695,12],
];
const particles = Array.from({ length: 96 }, (_, i) => {
  const [x, y, size] = homes[i] ?? homes[40 + i % 17];
  const density = i >= 23 && i < 58 ? .65 : 1;
  const drop = i - 64;
  const satellite = drop >= 0 && drop < 24 && drop % 3 !== 0;
  const spraySize = satellite ? random(6, 11) : random(12, 21);
  return {
    i, baseX: (x - 512) / 215, baseY: (512 - y) / 215,
    size: i < 64 ? (size ?? 44 + 2 * Math.sin(i * 2.4)) / 215 : spraySize / 215,
    satellite, density, state: 'BODY', age: 0, vx: 0, vy: 0, wet: density, stretch: 0,
  };
});
const body = particles.slice(0, 64);
const spray = particles.slice(64);
const active = p => p.i < 64 || p.state !== 'BODY';
const distance = (p, q) => Math.hypot(p.x - q.x, p.y - q.y);
function clusters() {
  const live = particles.filter(active);
  const parent = live.map((_, i) => i);
  function root(i) {
    while (parent[i] !== i) i = parent[i];
    return i;
  }
  for (const [i, p] of live.entries()) {
    for (let j = 0; j < i; j++) {
      const q = live[j];
      if ((p.x - q.x) ** 2 + (p.y - q.y) ** 2 < 4 * (p.r + q.r) ** 2) parent[root(i)] = root(j);
    }
  }
  const groups = new Map();
  for (const [i, p] of live.entries()) {
    const key = root(i);
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(p);
  }
  const center = body.filter(p => p.state === 'BODY').reduce((best, p) =>
    p.x ** 2 + p.y ** 2 < best.x ** 2 + best.y ** 2 ? p : best);
  let start = 0;
  return Array.from(groups.values(), group => {
    const box = { start, count: group.length, core: group.includes(center), r: 0,
      left: Infinity, bottom: Infinity, right: -Infinity, top: -Infinity };
    for (const p of group) {
      box.left = Math.min(box.left, p.x); box.right = Math.max(box.right, p.x);
      box.bottom = Math.min(box.bottom, p.y); box.top = Math.max(box.top, p.y);
      box.r = Math.max(box.r, p.r);
      packed.set([p.x, p.y, p.r, p.wet], start * 4);
      packed.set([p.hx - p.x, p.hy - p.y, p.vx, p.vy], (96 + start) * 4);
      start++;
    }
    return box;
  });
}

function buildMask(rect) {
  const canvas = document.createElement('canvas');
  canvas.width = Math.ceil(width); canvas.height = Math.ceil(height);
  const ctx = canvas.getContext('2d');
  ctx.translate(-rect.left, -rect.top);
  targets = [];
  for (const element of hero.querySelectorAll('h1, .subline, .install, .install-box, a.clone-btn, .tape')) {
    const bounds = element.getBoundingClientRect();
    const name = element.matches('a.tape, a.clone-btn') ? 'clone' : element.classList[0] || element.localName;
    const id = targets.push({ name, x: bounds.left + bounds.width / 2 - rect.left - cx,
      y: cy + rect.top - bounds.top - bounds.height / 2, width: bounds.width, height: bounds.height });
    ctx.fillStyle = `rgb(${id * 32},0,0)`;
    if (!element.matches('h1, .subline')) {
      ctx.beginPath();
      ctx.roundRect(bounds.x, bounds.y, bounds.width, bounds.height, 5);
      ctx.fill();
      continue;
    }
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const style = getComputedStyle(node.parentElement);
      ctx.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
      const metrics = ctx.measureText('H');
      const baseline = (metrics.fontBoundingBoxAscent - metrics.fontBoundingBoxDescent) / 2;
      for (let i = 0; i < node.length; i++) {
        const char = node.data[i];
        if (!char.trim()) continue;
        range.setStart(node, i); range.setEnd(node, i + 1);
        for (const r of range.getClientRects()) {
          ctx.fillText(style.textTransform === 'uppercase' ? char.toUpperCase() : char, r.x, r.y + r.height / 2 + baseline);
        }
      }
    }
  }
  mask = ctx.getImageData(0, 0, canvas.width, canvas.height);
}
function ink(x, y) {
  const col = Math.floor(cx + x), row = Math.floor(cy - y);
  if (col < 0 || row < 0 || col >= mask.width || row >= mask.height) return 0;
  const offset = 4 * (col + row * mask.width);
  return mask.data[offset + 3] > 127 ? Math.round(mask.data[offset] / 32) : 0;
}
function measure() {
  const rect = splash.getBoundingClientRect(), mark = blood.getBoundingClientRect();
  width = rect.width; height = rect.height;
  cx = mark.left + mark.width / 2 - rect.left; cy = mark.top + mark.height / 2 - rect.top;
  radius = mark.width * .31;
  dpr = Math.min(devicePixelRatio, 1.5);
  splash.width = Math.round(width * dpr); splash.height = Math.round(height * dpr);
  for (const p of particles) {
    p.hx = p.baseX * radius; p.hy = p.baseY * radius;
    p.r = p.r0 = p.size * radius;
    if (p.state === 'BODY') { p.x = p.hx; p.y = p.hy; }
  }
  buildMask(rect);
}

function transition(p, state) {
  p.state = state;
  p.wet = state === 'BODY' ? p.density : 1;
  p.age = 0;
}
function launch(p, vx, vy, duration) {
  transition(p, 'FLY');
  p.vx = vx; p.vy = vy; p.duration = duration;
  p.seen = 0; p.target = null;
}
function burst(x, y, level) {
  if (!render || reduced.matches || hand.held || stats.videoPlaying) return;
  const strength = 1 + .13 * (level - 1);
  recoil = 1 - smooth(Math.hypot(x, y) / radius);
  const title = targets.find(t => t.name === 'h1');
  const clone = targets.find(t => t.name === 'clone');
  for (const [i, p] of spray.entries()) {
    const group = i < 24 ? Math.floor(i / 3) : i - 16;
    const lead = spray[i - i % 3];
    p.x = x; p.y = y;
    if (p.satellite) {
      const lag = 1 - .055 * (i % 3);
      launch(p, lead.vx * lag, lead.vy * lag, lead.duration);
    } else if (group < 11) {
      const target = group === 6 || group === 7 ? clone : title;
      const dx = target.x - x + random(-.41, .41) * target.width;
      const dy = target.y - y + random(-.36, .36) * target.height;
      const flight = clamp(Math.hypot(dx, dy) / random(1030, 1440), .26, .83) / strength;
      launch(p, dx / flight, dy / flight + gravity * flight / 2, flight + .22);
    } else {
      const angle = (group - 11) * 1.257 + random(-.25, .25);
      const speed = random(330, 740) * strength;
      launch(p, speed * Math.cos(angle), speed * Math.sin(angle), .62);
    }
  }
  for (const p of body) {
    if (p.state !== 'BODY') continue;
    const angle = Math.atan2(p.y - y, p.x - x);
    const vx = Math.cos(angle), vy = Math.sin(angle);
    if (p.i < contour.length && p.i % 4 === 0) {
      const speed = random(380, 725) * strength;
      launch(p, speed * (vx - .29), speed * vy + 138, random(.42, .72));
    } else {
      p.vx += vx * 185 * strength; p.vy += vy * 185 * strength;
    }
  }
}
function stick(p, id, x, y) {
  const target = targets[id - 1].name;
  stats.hits[target] = (stats.hits[target] ?? 0) + 1;
  const drops = p.i >= 64 && p.i < 88 ? particles.slice(p.i, p.i + 3) : [p];
  const slip = random(14, 28), duration = random(1, 1.8);
  for (const [i, drop] of drops.entries()) {
    transition(drop, 'STUCK');
    drop.target = target; drop.targetId = id; drop.duration = duration;
    drop.x = x + i * p.r * .09; drop.y = y + i * p.r * .55;
    drop.slip = i ? slip * .3 : slip;
    drop.vx = 0; drop.vy = -drop.slip;
    drop.outside = 0; drop.delay = random(.12, .2);
  }
}
function fly(p) {
  const x = p.x, y = p.y;
  p.vy -= gravity * dt;
  p.x += p.vx * dt; p.y += p.vy * dt;
  const steps = Math.ceil(Math.hypot(p.x - x, p.y - y) / 3);
  for (let i = 1; !p.satellite && i <= steps; i++) {
    const sx = mix(x, p.x, i / steps), sy = mix(y, p.y, i / steps);
    const id = ink(sx, sy);
    if (!id || (p.seen & (1 << id))) continue;
    p.seen |= 1 << id;
    if (Math.random() < .61) return stick(p, id, sx, sy);
  }
  if (p.age > p.duration) transition(p, 'RETURN');
}
function drip(p) {
  p.vy = -p.slip * (1 + .32 * Math.sin(7 * time + p.i));
  p.y += p.vy * dt;
  const contact = p.satellite ? particles[p.i - (p.i - 64) % 3] : p;
  p.outside = ink(contact.x, contact.y) === p.targetId ? 0 : p.outside + dt;
  if (p.age > p.duration || p.outside > p.delay) transition(p, 'RETURN');
}
function spring(p, k) {
  const damping = 2 * Math.sqrt(k);
  p.vx += (k * (p.hx - p.x) - damping * p.vx) * dt;
  p.vy += (k * (p.hy - p.y) - damping * p.vy) * dt;
  p.x += p.vx * dt; p.y += p.vy * dt;
}
function nearest(point) {
  return body.filter(p => p.state === 'BODY' && p.i < 58)
    .sort((a, b) => distance(a, point) - distance(b, point))[0];
}
function recruit(p) {
  transition(p, 'PULL');
  p.stretch = 0;
  hand.strand.push(p);
}
function grab() {
  if (hand.id === null || hand.held) return;
  hand.held = true;
  hand.broken = false;
  const start = { x: hand.startX, y: hand.startY };
  for (let i = 0; i < 5; i++) {
    const neighbor = nearest(start);
    if (!neighbor || (i && distance(start, neighbor) > neighbor.r * 2.5)) break;
    recruit(neighbor);
  }
}
function pull() {
  const chain = hand.strand;
  const tip = chain[0], root = chain.at(-1), next = nearest(root);
  if (!hand.broken && next && chain.length < 16 && distance(root, next) > 2 * root.r) recruit(next);
  const ax = 500 * (hand.x - tip.x) - 40 * tip.vx;
  const ay = 500 * (hand.y - tip.y) - 40 * tip.vy;
  const gain = Math.min(1, 9000 / Math.hypot(ax, ay));
  tip.vx += ax * gain * dt; tip.vy += ay * gain * dt;
  for (const [i, a] of chain.entries()) {
    const b = chain[i + 1];
    if (!b) break;
    const length = Math.max(.001, distance(a, b));
    const nx = (b.x - a.x) / length, ny = (b.y - a.y) / length;
    const rate = (b.vx - a.vx) * nx + (b.vy - a.vy) * ny;
    const impulse = (350 * (length - 1.6 * a.r0) + 18 * rate) * dt;
    a.vx += nx * impulse; a.vy += ny * impulse;
    b.vx -= nx * impulse; b.vy -= ny * impulse;
    a.r = mix(a.r, a.r0 * clamp(Math.sqrt(1.6 * a.r0 / length), .55, 1), .18);
    a.stretch = length > 2.55 * Math.min(a.r, b.r) ? a.stretch + dt : 0;
    if (a.stretch >= .05) {
      for (const drop of chain.splice(i + 1)) launch(drop, drop.vx, drop.vy, .24);
      hand.broken = true;
      stats.breaks++;
      break;
    }
  }
  for (const p of chain) {
    p.vx += ((p.hx - p.x) * 16 - p.vx * 2) * dt;
    p.vy += ((p.hy - p.y) * 16 - p.vy * 2) * dt;
    p.x += p.vx * dt; p.y += p.vy * dt;
  }
}

function pulse(age) {
  return Math.exp(-((age - .11) ** 2) * 330) + .58 * Math.exp(-((age - .32) ** 2) * 430);
}
function step() {
  time += dt; beat += dt;
  recoil *= Math.exp(-5 * dt);
  leanX = mix(leanX, aimX, .07); leanY = mix(leanY, aimY, .07);
  const heart = .025 * pulse(time % (60 / 54)) + .19 * (pulse(beat) + pulse(beat - .62));
  const voice = mic.getAttribute('aria-pressed') === 'true';
  const bands = [9, 14, 21, 33].map((freq, i) => voice ? .055 * (1 + Math.sin(freq * time + i)) : 0);
  if (hand.held) pull();
  for (const p of particles) {
    const angle = Math.atan2(p.baseY, p.baseX);
    const scale = radius * (1 + heart + bands.reduce((sum, band, i) => sum + band * Math.cos((i + 2) * angle), 0));
    p.hx = p.baseX * scale + leanX + 2.4 * Math.sin(time * 1.3 + p.baseY * 4) + .6 * Math.cos(time * 2 + p.i);
    p.hy = p.baseY * scale + leanY + 2.2 * Math.cos(time * 1.1 + p.baseX * 5) + .7 * Math.sin(time * 2 + p.i);
    if (p.i >= 58 && p.i < 64) p.hy += (p.i - 57) * 1.6 * Math.sin(time * 2 + p.i * .23);
    if (!active(p) || p.state === 'PULL') continue;
    p.age += dt;
    p.r = mix(p.r, p.r0, .07);
    if (p.state === 'FLY') fly(p);
    else if (p.state === 'STUCK') drip(p);
    else if (p.state === 'RETURN') {
      spring(p, 144 * smooth(p.age / .35));
      if (Math.hypot(p.hx - p.x, p.hy - p.y) < 2 && Math.hypot(p.vx, p.vy) < 32) {
        transition(p, 'BODY');
        p.target = null;
      }
    } else spring(p, 160);
  }
}

let previous = -Infinity, first = -Infinity;
function tap(x, y) {
  const now = performance.now();
  if (now - first <= 900) {
    beat = 0;
    first = previous = -Infinity;
    burst(x, y, 3);
  } else {
    first = previous; previous = now;
    burst(x, y, now - first <= 900 ? 2 : 1);
  }
}
function pointer(event) {
  const rect = splash.getBoundingClientRect();
  return { x: event.clientX - rect.left - cx, y: cy + rect.top - event.clientY };
}
function track(event) {
  const { x, y } = pointer(event);
  if (hand.id === null) {
    if (event.pointerType === 'touch') return;
    const factor = Math.min(.09, 10 / Math.hypot(x, y));
    aimX = x * factor; aimY = y * factor;
  } else if (event.pointerId === hand.id) {
    hand.x = x; hand.y = y;
    if (Math.hypot(x - hand.startX, y - hand.startY) >= 8 || performance.now() - hand.down >= 160) grab();
  }
}
function release(cancelled) {
  if (hand.id === null) return;
  clearTimeout(hand.timer);
  const id = hand.id, tapped = !cancelled && !hand.held;
  hand.id = null; hand.held = false;
  if (poke.hasPointerCapture(id)) poke.releasePointerCapture(id);
  for (const p of hand.strand) {
    if (cancelled) transition(p, 'RETURN');
    else launch(p, p.vx, p.vy, .23);
  }
  hand.strand = [];
  if (tapped) tap(hand.x, hand.y);
}
poke.addEventListener('pointerdown', event => {
  if (!render || reduced.matches || stats.videoPlaying || hand.id !== null || event.button !== 0 || !event.isPrimary) return;
  poke.setPointerCapture(event.pointerId);
  hand.id = event.pointerId; hand.down = performance.now();
  const { x, y } = pointer(event);
  hand.x = hand.startX = x; hand.y = hand.startY = y;
  aimX = aimY = 0;
  hand.timer = setTimeout(grab, 160);
});
poke.addEventListener('pointermove', track);
poke.addEventListener('pointerleave', () => { aimX = aimY = 0; });
poke.addEventListener('pointerup', event => {
  if (event.pointerId !== hand.id) return;
  track(event);
  release(false);
});
for (const type of ['pointercancel', 'lostpointercapture']) {
  poke.addEventListener(type, event => {
    if (event.pointerId === hand.id) release(true);
  });
}
poke.addEventListener('click', event => {
  if (event.detail === 0) tap(0, 0);
});
mic.addEventListener('click', () => mic.setAttribute('aria-pressed', String(mic.getAttribute('aria-pressed') !== 'true')));

let render, frame, last, accumulator = 0;
function animate(now) {
  accumulator = Math.min(.05, accumulator + Math.max(0, now - last) / 1000);
  last = now;
  while (accumulator >= dt) { step(); accumulator -= dt; }
  render();
  frame = requestAnimationFrame(animate);
}
function sync() {
  const enabled = Boolean(render) && !reduced.matches;
  blood.style.background = enabled ? 'none' : 'center / 145% auto no-repeat url("./img/logo-mark.png")';
  blood.style.maskImage = enabled ? 'none' : 'radial-gradient(ellipse 36% 47%,black 89%,transparent)';
  splash.style.visibility = enabled ? 'visible' : 'hidden';
  poke.style.touchAction = enabled ? 'none' : 'auto';
  mic.disabled = !enabled;
  cancelAnimationFrame(frame);
  if (!enabled || document.hidden || !stats.visible || stats.videoPlaying) {
    release(true);
    return;
  }
  last = performance.now();
  frame = requestAnimationFrame(animate);
}
function initialize() {
  if (!render && !reduced.matches && logo.naturalWidth) {
    const gl = splash.getContext('webgl2', { alpha: true, premultipliedAlpha: true, antialias: false, depth: false, stencil: false });
    if (gl && !gl.isContextLost()) {
      try {
        render = createRenderer(gl);
        measure();
      } catch (error) {
        render = null;
        console.error(error);
      }
    }
  }
  sync();
}
splash.addEventListener('webglcontextlost', event => {
  event.preventDefault();
  render = null;
  sync();
});
splash.addEventListener('webglcontextrestored', initialize);
reduced.addEventListener('change', initialize);
document.addEventListener('visibilitychange', sync);
new IntersectionObserver(([entry]) => {
  stats.visible = entry.isIntersecting;
  sync();
}).observe(hero);
function resize() {
  if (render) measure();
}
window.addEventListener('resize', resize);
new ResizeObserver(resize).observe(hero);
document.fonts.ready.then(resize);
window.bloodfallFluid = {
  splash(level = 1) { burst(0, 0, clamp(level, 1, 3)); },
  setVideoPlaying(playing) { stats.videoPlaying = Boolean(playing); sync(); },
};
if (new URLSearchParams(location.search).has('qa')) {
  window.__bfFluidQa = { particles, get stains() { return particles.filter(p => p.state === 'STUCK'); }, hand, stats, ink };
}
logo.addEventListener('load', initialize, { once: true });
initialize();
