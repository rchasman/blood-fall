'use strict';

const hero = document.querySelector('#hero');
const splash = document.querySelector('#splash');
const blood = document.querySelector('#blood-canvas');
const poke = document.querySelector('#poke');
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
layout(std140) uniform Particles { vec4 uA[96]; vec4 uB[96]; vec4 uC[96]; };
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
    vec4 M = uC[i];
    mat2 shape = mat2(M.x,M.y,M.y,M.z);
    vec2 e = shape*d;
    float m = 1.-.25*dot(e,e);
    if (m <= 0.) continue;
    float w = m*m*m*a.w;
    phi += w;
    g -= 1.5*m*m*(shape*e)*a.w;
    disp += w*uB[i].xy;
    vel += w*uB[i].zw*(1.-uC[i].w);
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

const packed = new Float32Array(96 * 12);
function compile(gl, vertex, fragment) {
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
  return program;
}
function createRenderer(gl) {
  const program = compile(gl, vertex, fragment);
  const stains = createStains(gl);
  gl.useProgram(program);
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  gl.clearColor(0, 0, 0, 0);
  gl.uniformBlockBinding(program, gl.getUniformBlockIndex(program, 'Particles'), 0);
  const buffer = gl.createBuffer();
  gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, buffer);
  gl.bufferData(gl.UNIFORM_BUFFER, packed.byteLength, gl.DYNAMIC_DRAW);
  const artwork = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, artwork);
  gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.SRGB8_ALPHA8, gl.RGBA, gl.UNSIGNED_BYTE, prepareLogo());
  for (const param of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D, param, gl.LINEAR);
  for (const param of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, param, gl.CLAMP_TO_EDGE);
  const uniform = name => gl.getUniformLocation(program, name);
  const view = uniform('uView'), box = uniform('uBox'), range = uniform('uRange');
  const cursor = uniform('uCursor'), scale = uniform('uRadius'), clock = uniform('uTime'), pixel = uniform('uDpr');
  return () => {
    stains();
    gl.useProgram(program);
    gl.bindTexture(gl.TEXTURE_2D, artwork);
    gl.viewport(0, 0, splash.width, splash.height);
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

const stats = { frames: 0, visible: true, videoPlaying: false, breaks: 0 };
const hand = { id: null, held: false, strand: [] };
let width, height, cx, cy, radius, U, dpr, mask, title;
let time = 0, leanX = 0, leanY = 0, aimX = 0, aimY = 0, recoil = 0, beat = Infinity;
const dt = 1 / 120;
const gravity = 940;
const h = dt / 2;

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
const particles = Array.from({ length: 96 }, (_, i) => ({ i, state: 'OFF' }));
const body = particles.slice(0, 64);
const rest = [], Q = [], B = [];
const linked = new Uint8Array(64 * 64);
const spare = () => particles.find(p => p.state === 'OFF');
let age = Infinity, keep = 1, sequence = 0, strength = 1;
let mission = 'idle', voice = [0, 0, 0, 0], churn = 0;

function shape(p) {
  if (p.state === 'LINK') return p;
  const home = rest[p.i], q = Q[p.i];
  const x = p.x + (home ? p.s * (home.x - q.x * U) : 0);
  const y = p.y + (home ? p.s * (home.y - q.y * U) : 0);
  const materialRadius = p.state === 'PULL' ? home.r0 : p.rp;
  const r = mix(materialRadius * Math.sqrt(p.vol), home?.r0 ?? p.rp, p.s);
  const speed = Math.hypot(p.vx, p.vy);
  const e = 1 + .7 * (1 - p.s) * clamp(speed / (400 * U), 0, 1);
  return { x, y, r, a: r * e, b: r / e, angle: Math.atan2(p.vy, p.vx),
    wet: mix(1, home?.density ?? 1, p.s), s: p.s, vx: p.vx, vy: p.vy,
    mx: p.mx - p.x + churn * 12 * Math.sin(time * 5 + y / 40),
    my: p.my - p.y + churn * 11 * Math.cos(time * 4 + x / 35), core: p.i === 32 };
}
const distance = (p, q) => Math.hypot(p.x - q.x, p.y - q.y);
function clusters() {
  const live = particles.filter(p => p.state !== 'OFF').map(shape);
  const parent = live.map((_, i) => i);
  function root(i) {
    while (parent[i] !== i) i = parent[i];
    return i;
  }
  for (const [i, p] of live.entries()) {
    for (let j = 0; j < i; j++) {
      const q = live[j];
      if ((p.x - q.x) ** 2 + (p.y - q.y) ** 2 < 4 * (p.a + q.a) ** 2) parent[root(i)] = root(j);
    }
  }
  const groups = new Map();
  for (const [i, p] of live.entries()) {
    const key = root(i);
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(p);
  }
  let start = 0;
  return Array.from(groups.values(), group => {
    const box = { start, count: group.length, core: group.some(p => p.core), r: 0,
      left: Infinity, bottom: Infinity, right: -Infinity, top: -Infinity };
    for (const p of group) {
      box.left = Math.min(box.left, p.x); box.right = Math.max(box.right, p.x);
      box.bottom = Math.min(box.bottom, p.y); box.top = Math.max(box.top, p.y);
      box.r = Math.max(box.r, p.a);
      packed.set([p.x, p.y, p.r, p.wet], start * 4);
      packed.set([p.mx, p.my, p.vx, p.vy], (96 + start) * 4);
      const c = Math.cos(p.angle), s = Math.sin(p.angle);
      packed.set([c*c/p.a + s*s/p.b, c*s*(1/p.a - 1/p.b), s*s/p.a + c*c/p.b, p.s], (192 + start) * 4);
      start++;
    }
    return box;
  });
}

const splats = [], hanging = [];
let lastSplat = -Infinity;
function deposit(x, y, a, b, angle, rays, load) {
  splats.push(x, y, a, b, angle, rays, random(0, 6.28), -load);
  lastSplat = time;
}
const filmLoad = p => Math.min(1, (p.rp / (2.6 * U)) ** 2);
function impact(p, x, y, speed) {
  const angle = Math.atan2(p.vy, p.vx), load = filmLoad(p);
  const r = clamp(.98 * p.rp + speed / (100 * U) + 5 * strength * load, 8, 44);
  deposit(x, y, r, .88 * r, angle, 1, load);
  for (let i = 0; i < 6; i++) {
    const dir = angle + random(-1, 1), d = r * random(.8, 2.5), size = random(1, .16 * r);
    deposit(x + Math.cos(dir)*d, y + Math.sin(dir)*d, size * 1.6, size, dir, 0, load);
  }
  if (load < .5) return;
  for (const offset of [0, -.52, .52]) {
    const col = x + offset*r;
    if (!ink(col, y) || hanging.length >= 24) continue;
    let edge = y;
    while (ink(col, edge)) edge--;
    if (edge < y - 1.2*r || hanging.some(d => Math.hypot(d.x - col, d.y - edge) < 12)) continue;
    hanging.push({ x: col, y: edge + 2, start: time, length: 0, max: random(14, 70),
      bulb: random(2.5, 4), detach: Math.random() < .3, duration: random(.65, 1.35) });
  }
}
function advance(p) {
  const x = p.x, y = p.y;
  p.x += h * p.vx; p.y += h * p.vy;
  const speed = Math.hypot(p.vx, p.vy), steps = Math.ceil(speed * h / 3);
  for (let i = 1; i <= steps; i++) {
    const sx = mix(x, p.x, i / steps), sy = mix(y, p.y, i / steps);
    const contact = ink(sx, sy);
    if (contact && speed > 60 * U) {
      p.release = .85;
      if (!p.contact) {
        impact(p, sx, sy, speed);
        p.smear = 0;
      } else {
        p.smear = (p.smear ?? 0) + speed * h / steps;
        if (p.smear >= 6) {
          deposit(sx, sy, 10, .45 * p.rp, Math.atan2(p.vy, p.vx), 0, filmLoad(p));
          p.smear -= 6;
        }
      }
    }
    p.contact = contact;
  }
}
function growDrops() {
  for (let i = hanging.length - 1; i >= 0; i--) {
    const d = hanging[i], t = (time - d.start) / d.duration;
    d.length = d.max * smooth(t);
    if (d.detach && t > 1) {
      const slot = spare();
      if (!slot) continue;
      bead(slot, d.x, d.y - d.length, 0, -45, d.bulb);
      hanging.splice(i, 1);
    } else if (time - d.start > 2.5) hanging.splice(i, 1);
  }
}

const filmVertex = `#version 300 es
uniform vec4 uRect;
out vec2 uv;
void main() {
  uv = vec2(gl_VertexID & 1, gl_VertexID >> 1);
  gl_Position = vec4(uRect.xy + uv*uRect.zw,0.,1.);
}`;
const filmHeader = `#version 300 es
precision highp float;
uniform highp sampler2D uFilm, uGlyphMask;
uniform vec2 uPixel;
in vec2 uv;
out vec4 color;
`;
const flowFragment = filmHeader + `
uniform float uElapsed;
void main() {
  vec2 dy = vec2(0.,1.)/vec2(textureSize(uFilm,0));
  vec3 prev = texture(uFilm,uv).rgb;
  float ink = step(.5,texture(uGlyphMask,uv).a);
  float below = step(.5,texture(uGlyphMask,uv-dy).a);
  float incoming = texture(uFilm,uv+dy).r;
  float wet = prev.r + min(.85,uElapsed*13.)*(incoming-below*prev.r);
  float residue = max(0.,min(1.,prev.b)-uElapsed/5.75);
  color = vec4(ink*max(0.,min(1.45,wet)-.55*uElapsed),
    max(0.,min(1.,prev.g)-.64*uElapsed),ink*residue,0.);
}`;
const markVertex = `#version 300 es
layout(location=0) in vec4 mark;
layout(location=1) in vec4 params;
uniform vec4 uBounds;
out vec2 uv, local;
flat out vec4 spec;
void main() {
  vec2 corner = 2.*vec2(gl_VertexID & 1, gl_VertexID >> 1)-1.;
  float c = cos(params.x), s = sin(params.x);
  local = corner*1.7;
  vec2 pos = mark.xy + mat2(c,s,-s,c)*(local*mark.zw);
  if (params.w > 0.) {
    local = vec2(corner.x*mark.z*2.,(corner.y-1.)*.5*(mark.w+12.)+6.);
    pos = mark.xy + local;
  }
  spec = vec4(params.yz,mark.zw);
  if (params.w < 0.) spec.z = -params.w;
  uv = (pos-uBounds.xy)/uBounds.zw;
  gl_Position = vec4(uv*2.-1.,0.,1.);
}`;
const markFragment = filmHeader + `
in vec2 local;
flat in vec4 spec;
void main() {
  if (spec.x < 0.) {
    float t = clamp(-local.y/max(spec.w,1.),0.,1.);
    float neck = .95 + spec.z*exp(-t*7.);
    float stem = length(vec2(local.x,local.y+t*spec.w))-neck;
    float bulb = length(local+vec2(0.,spec.w))-spec.z;
    color = vec4(0.,spec.y*(1.-smoothstep(-.85,.85,min(stem,bulb))),0.,0.);
    return;
  }
  float a = atan(local.y,local.x)+spec.y;
  float rays = pow(max(0.,cos(11.*a+.7*sin(4.*a))),6.);
  float edge = 1.+spec.x*(.36*rays+.14*sin(5.*a)+.1*cos(8.*a)+.065*sin(24.*a));
  float m = 1.-smoothstep(.7*edge,edge,length(local));
  float ink = step(.5,texture(uGlyphMask,uv).a);
  float spatter = mix(.55,.11+.5*rays*smoothstep(.45,.88,length(local)),spec.x);
  color = m*spec.z*vec4(ink,spatter*(1.-ink),ink,0.);
}`;
const compositeFragment = filmHeader + `
float heightAt(vec2 p) {
  vec2 wet = texture(uFilm,p).rg;
  return min(1.,wet.x+wet.y);
}
void main() {
  vec2 dx = vec2(uPixel.x,0.), dy = vec2(0.,uPixel.y);
  vec4 glyph = texture(uGlyphMask,uv);
  float dilatedInk = max(glyph.a,max(max(texture(uGlyphMask,uv+.9*dx).a,texture(uGlyphMask,uv-.9*dx).a),
    max(texture(uGlyphMask,uv+.9*dy).a,texture(uGlyphMask,uv-.9*dy).a)));
  vec3 film = texture(uFilm,uv).rgb;
  float H = heightAt(uv);
  float alpha = max(smoothstep(.02,.38,film.g),dilatedInk*smoothstep(.005,.35,max(film.r,film.b)));
  if (alpha < .001) discard;
  vec3 backing = pow(clamp(glyph.rgb/max(.01,glyph.a),0.,1.),vec3(2.2));
  vec3 col = backing*exp(-vec3(.45,2.8,3.2)*(2.2+2.6*H)) + vec3(.065,.0005,.002);
  col += vec3(.14,.001,.003)*H*dilatedInk;
  vec3 n = normalize(vec3(heightAt(uv-dx)-heightAt(uv+dx),heightAt(uv-dy)-heightAt(uv+dy),.7));
  float shine = pow(max(0.,dot(n,normalize(vec3(-.45,.55,.8)))),32.);
  col += H*(vec3(1.4,1.,.95)*shine + vec3(.8,.015,.02)*pow(1.-n.z,2.));
  color = vec4(pow(col/(1.+col),vec3(1./2.2))*alpha,alpha);
}`;

function createStains(gl) {
  if (!gl.getExtension('EXT_color_buffer_float') && !gl.getExtension('EXT_color_buffer_half_float')) {
    throw Error('Half-float color attachments required');
  }
  const flow = compile(gl, filmVertex, flowFragment), composite = compile(gl, filmVertex, compositeFragment);
  const marks = compile(gl, markVertex, markFragment);
  const uniform = (program, name) => gl.getUniformLocation(program, name);
  for (const program of [flow, composite, marks]) {
    gl.useProgram(program);
    gl.uniform1i(uniform(program, 'uGlyphMask'), 1);
  }
  const vao = gl.createVertexArray(), instances = gl.createBuffer();
  gl.bindVertexArray(vao);
  gl.bindBuffer(gl.ARRAY_BUFFER, instances);
  for (const i of [0, 1]) {
    gl.enableVertexAttribArray(i);
    gl.vertexAttribPointer(i, 4, gl.FLOAT, false, 32, 16*i);
    gl.vertexAttribDivisor(i, 1);
  }
  gl.bindVertexArray(null);
  function texture() {
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    for (const p of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D, p, gl.LINEAR);
    for (const p of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, p, gl.CLAMP_TO_EDGE);
    return tex;
  }
  const glyph = texture();
  const buffers = [0, 1].map(() => ({ tex: texture(), fbo: gl.createFramebuffer() }));
  let current, w, h, index = 0, awake = false, updated = 0;
  function draw(data, blend) {
    if (!data.length) return;
    gl.blendEquation(blend);
    gl.bindBuffer(gl.ARRAY_BUFFER, instances);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(data), gl.STREAM_DRAW);
    gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, data.length / 8);
  }
  return () => {
    const { canvas, left, top } = mask, bottom = top - canvas.height;
    if (current !== mask) {
      current = mask;
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, glyph);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, canvas);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
      gl.activeTexture(gl.TEXTURE0);
      const scale = Math.min(.75, 640 / canvas.width);
      w = Math.ceil(canvas.width * scale); h = Math.ceil(canvas.height * scale);
      for (const { tex, fbo } of buffers) {
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, w, h, 0, gl.RGBA, gl.HALF_FLOAT, null);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
        if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) throw Error('Incomplete film target');
      }
    }
    const active = time - lastSplat < 7;
    if (active) {
      gl.viewport(0, 0, w, h);
      gl.disable(gl.BLEND);
      gl.useProgram(flow);
      gl.bindTexture(gl.TEXTURE_2D, buffers[index].tex);
      index = 1 - index;
      gl.bindFramebuffer(gl.FRAMEBUFFER, buffers[index].fbo);
      gl.uniform4f(uniform(flow, 'uRect'), -1, -1, 2, 2);
      gl.uniform1f(uniform(flow, 'uElapsed'), time - updated);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.ONE, gl.ONE);
      gl.useProgram(marks);
      gl.uniform4f(uniform(marks, 'uBounds'), left, bottom, canvas.width, canvas.height);
      gl.bindVertexArray(vao);
      draw(splats, gl.FUNC_ADD);
      splats.length = 0;
      draw(hanging.flatMap(d => [d.x, d.y, d.bulb, d.length, 0, -1, 1 - smooth(time - d.start - 1.5), 1]), gl.MAX);
      gl.bindVertexArray(null);
      gl.blendEquation(gl.FUNC_ADD);
      gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    } else if (awake) {
      for (const { fbo } of buffers) {
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.clear(gl.COLOR_BUFFER_BIT);
      }
    }
    awake = active; updated = time;
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, splash.width, splash.height);
    gl.clear(gl.COLOR_BUFFER_BIT);
    if (!active) return;
    gl.useProgram(composite);
    gl.bindTexture(gl.TEXTURE_2D, buffers[index].tex);
    gl.uniform2f(uniform(composite, 'uPixel'), 1 / canvas.width, 1 / canvas.height);
    gl.uniform4f(uniform(composite, 'uRect'), 2*(left + cx)/width - 1, 1 + 2*(bottom - cy)/height,
      2*canvas.width/width, 2*canvas.height/height);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  };
}

function buildMask(rect) {
  const elements = [...hero.querySelectorAll('h1, .subline, a.clone-btn')];
  const bounds = elements.map(el => el.getBoundingClientRect());
  const left = Math.floor(Math.min(...bounds.map(b => b.left)) - 48);
  const top = Math.floor(Math.min(...bounds.map(b => b.top)) - 48);
  const canvas = document.createElement('canvas');
  canvas.width = Math.ceil(Math.max(...bounds.map(b => b.right)) + 48 - left);
  canvas.height = Math.ceil(Math.max(...bounds.map(b => b.bottom)) + 110 - top);
  const ctx = canvas.getContext('2d');
  ctx.translate(-left, -top);
  const range = document.createRange();
  for (const el of elements) {
    if (el.parentElement.closest('h1, .subline')) continue;
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const parent = node.parentElement, style = getComputedStyle(parent);
      ctx.save();
      ctx.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
      ctx.fillStyle = style.color;
      const metrics = ctx.measureText('H');
      const baseline = (metrics.fontBoundingBoxAscent - metrics.fontBoundingBoxDescent) / 2;
      const tape = parent.closest('.tape');
      if (tape) {
        const b = tape.getBoundingClientRect();
        ctx.translate(b.left + b.width / 2, b.top + b.height / 2);
        const transform = getComputedStyle(tape).transform;
        if (transform !== 'none') {
          const m = new DOMMatrix(transform);
          ctx.transform(m.a, m.b, m.c, m.d, 0, 0);
        }
        ctx.letterSpacing = style.letterSpacing === 'normal' ? '0px' : style.letterSpacing;
        ctx.textAlign = 'center';
        ctx.fillText(node.data.trim(), 0, baseline + (parseFloat(style.paddingTop) - parseFloat(style.paddingBottom)) / 2);
      } else {
        for (let i = 0; i < node.length; i++) {
          const char = node.data[i];
          if (!char.trim()) continue;
          range.setStart(node, i); range.setEnd(node, i + 1);
          const r = range.getBoundingClientRect();
          ctx.fillText(style.textTransform === 'uppercase' ? char.toUpperCase() : char, r.x, r.y + r.height / 2 + baseline);
        }
      }
      ctx.restore();
    }
  }
  const b = bounds[0];
  title = { x: b.left + b.width / 2 - rect.left - cx, y: cy + rect.top - b.top - b.height / 2 };
  mask = { canvas, left: left - rect.left - cx, top: cy + rect.top - top,
    data: ctx.getImageData(0, 0, canvas.width, canvas.height).data };
  splats.length = hanging.length = 0;
  lastSplat = -Infinity;
}
function ink(x, y) {
  const col = Math.floor(x - mask.left), row = Math.floor(mask.top - y);
  const { width, height } = mask.canvas;
  return col >= 0 && row >= 0 && col < width && row < height && mask.data[4 * (col + row * width) + 3] > 127;
}
function measure() {
  const rect = splash.getBoundingClientRect(), mark = blood.getBoundingClientRect();
  width = rect.width; height = rect.height;
  cx = mark.left + mark.width / 2 - rect.left; cy = mark.top + mark.height / 2 - rect.top;
  radius = mark.width * .31;
  dpr = Math.min(devicePixelRatio, 1.5);
  splash.width = Math.round(width * dpr); splash.height = Math.round(height * dpr);
  U = radius / 31;
  release(true);
  seed();
  buildMask(rect);
}

// Physics uses CSS pixels, with masses and projected targets in native cell units.
function seed() {
  const radii = body.map(({ i }) => {
    const jitter = .5 + .5 * Math.sin(i * 2.399963 + .7);
    return i < 32 ? 2.15 + 1.75 * jitter : 3.35 + 2.45 * jitter;
  });
  const norm = 31 / Math.sqrt(radii.reduce((area, r) => area + r*r, 0));
  const outline = contour.map(([x, y]) => ({ x: (x - 510) / 5.4, y: (458 - y) / 5.4 }));
  function limit(angle) {
    const c = Math.cos(angle), s = Math.sin(angle);
    for (const [i, a] of outline.entries()) {
      const b = outline[(i + 1) % outline.length];
      const u = a.x*s - a.y*c, v = b.x*s - b.y*c;
      if (u * v > 0) continue;
      const r = mix(a.x*c + a.y*s, b.x*c + b.y*s, u / (u - v));
      if (r > 0) return r;
    }
    return 31;
  }
  for (const p of particles) p.state = 'OFF';
  for (const p of body) {
    const i = p.i, k = i % 32, r = radii[i] * norm;
    const angle = i < 32 ? 2 * Math.PI * (k + .5) / 32 : 2.399963 * k;
    const rho = limit(angle) * (i < 32 ? .92 : .835 * Math.sqrt((k + .5) / 32));
    Object.assign(p, { state: 'BODY', x: rho * Math.cos(angle), y: rho * Math.sin(angle),
      rp: r * U, mass: Math.PI * r*r / 47.17, vx: 0, vy: 0, vol: 1, s: 1, contact: false, release: .35 });
  }
  for (let pass = 0; pass < 48; pass++) {
    for (const a of body) {
      for (let j = a.i + 1; j < 64; j++) {
        const b = body[j], dx = b.x - a.x, dy = b.y - a.y;
        const length = .98 * (a.rp + b.rp) / U, d2 = dx*dx + dy*dy;
        if (d2 >= length*length) continue;
        const move = .75 * (length / Math.sqrt(d2) - 1);
        a.x -= move*dx; a.y -= move*dy; b.x += move*dx; b.y += move*dy;
      }
    }
    for (const p of body) {
      const angle = Math.atan2(p.y, p.x), bound = limit(angle), d = Math.hypot(p.x, p.y);
      if (d <= bound) continue;
      const slope = (limit(angle + .001) - bound) / (.001 * d);
      const theta = angle + (d - bound) * slope / (d * (1 + slope*slope));
      const r = Math.min(d, limit(theta));
      p.x = r * Math.cos(theta); p.y = r * Math.sin(theta);
    }
  }
  const available = new Set(body);
  for (const [i, [x, y, size]] of homes.entries()) {
    const baseX = (x - 512) / 215, baseY = (512 - y) / 215;
    const target = { x: baseX * 31, y: baseY * 31 };
    const p = [...available].reduce((a, b) => distance(a, target) < distance(b, target) ? a : b);
    available.delete(p);
    rest[p.i] = { i, baseX, baseY, x: baseX * radius, y: baseY * radius,
      r0: (size ?? 44 + 2 * Math.sin(i * 2.4)) / 215 * radius, density: i >= 23 && i < 58 ? .65 : 1 };
  }
  for (const p of body) {
    Q[p.i] = { x: p.x, y: p.y };
    p.x *= U; p.y *= U;
    p.mx = p.x; p.my = p.y;
  }
  age = Infinity; keep = 1;
  linked.fill(0);
  pairForces();
  for (const p of body) B[p.i] = { x: p.ax, y: p.ay };
}
function pairForces() {
  const thin = .3 + .7 * smooth((age - .08) / .22);
  for (const p of body) p.ax = p.ay = p.links = 0;
  for (const a of body) {
    for (let j = a.i + 1; j < 64; j++) {
      const b = body[j], dx = b.x - a.x, dy = b.y - a.y;
      const length = .95 * (a.rp + b.rp), d2 = dx*dx + dy*dy, key = a.i * 64 + j;
      if (d2 >= 2.89 * length*length && !linked[key]) continue;
      const d = Math.sqrt(d2), u = d / length;
      if (linked[key] && u > 1.25 && (age < .3 || voice.some(Boolean))) {
        const slot = spare();
        if (slot) Object.assign(slot, { state: 'LINK', first: a, second: b, life: 0, s: 0, wet: 1 });
      }
      linked[key] = Number(u <= 1.25);
      if (u >= 1.7) continue;
      a.links++; b.links++;
      const nx = d < .01 * U ? Math.cos(a.i + j) : dx / d;
      const ny = d < .01 * U ? Math.sin(a.i + j) : dy / d;
      const t = (u - 1) / .7;
      const f = U * (u < 1 ? -24000 * (1 - u) : 1400 * t * (1 - t));
      const dvx = b.vx - a.vx, dvy = b.vy - a.vy;
      const rate = Math.sqrt(dvx*dvx + dvy*dvy) / length;
      const nu = thin * (3 + 21 / (1 + rate / 8));
      const c = nu * (1 - u / 1.7) * a.mass * b.mass / (a.mass + b.mass);
      const fx = keep * (f * nx + c * dvx), fy = keep * (f * ny + c * dvy);
      a.ax += fx / a.mass; a.ay += fy / a.mass;
      b.ax -= fx / b.mass; b.ay -= fy / b.mass;
    }
  }
}
function cap(p) {
  const speed = Math.hypot(p.vx, p.vy);
  if (speed <= 860 * U) return;
  p.vx *= 860 * U / speed; p.vy *= 860 * U / speed;
}
function pokeLiquid(x, y, level) {
  if (!render || reduced.matches || hand.held || stats.videoPlaying) return;
  const scale = Math.min(1, .6 * radius / Math.hypot(x, y));
  x *= scale; y *= scale;
  const aim = Math.atan2(title.y - y, title.x - x), m = 4 + sequence % 3;
  const phase = -m * aim + .35 * Math.sin(sequence++ * 2.4);
  const speed = (510 + 80 * level) * U;
  let sumX = 0, sumY = 0;
  for (const p of body) {
    const dx = (p.x - x) / U, dy = (p.y - y) / U, d2 = dx*dx + dy*dy;
    const lobes = 1 + .62 * Math.cos(m * Math.atan2(dy, dx) + phase);
    const gain = speed * 484 / (d2 + 484) * lobes / Math.max(1, Math.sqrt(d2));
    p.vx += gain * dx; p.vy += gain * dy;
    sumX += p.mass * gain * dx; sumY += p.mass * gain * dy;
    p.release = .35;
  }
  for (const p of body) {
    p.vx -= .6 * sumX / 64; p.vy -= .6 * sumY / 64;
    cap(p);
  }
  age = 0; strength = level; recoil = keep = 1;
}
function bead(p, x, y, vx, vy, rp) {
  Object.assign(p, { state: 'SAT', life: 0, x, y, vx, vy, rp, s: 0, vol: 1, mx: x, my: y, contact: false });
}
function filament(p) {
  const a = p.first, b = p.second, d = distance(a, b), u = d / (.95 * (a.rp + b.rp));
  if (u < 1.2) { p.state = 'OFF'; return; }
  const r = Math.min(a.rp, b.rp);
  p.x = (a.x + b.x) / 2; p.y = (a.y + b.y) / 2;
  p.vx = (a.vx + b.vx) / 2; p.vy = (a.vy + b.vy) / 2;
  p.angle = Math.atan2(b.y - a.y, b.x - a.x);
  p.a = d / 2; p.b = p.r = .6 * r * Math.exp(-6 * p.life) / u;
  p.mx = (a.mx + b.mx) / 2 - p.x; p.my = (a.my + b.my) / 2 - p.y;
  if (u > 2.6 || p.b < 2.2) bead(p, p.x, p.y, p.vx, p.vy, random(.3, .45) * r);
}
function nearest(point) {
  return body.filter(p => p.state === 'BODY' && rest[p.i].i < 58)
    .sort((a, b) => distance(a, point) - distance(b, point))[0];
}
function recruit(p) {
  p.state = 'PULL';
  p.stretch = 0;
  p.pullRadius = rest[p.i].r0;
  hand.strand.push(p);
}
function grab() {
  if (hand.id === null || hand.held) return;
  hand.held = true;
  hand.broken = false;
  const start = { x: hand.startX, y: hand.startY };
  for (let i = 0; i < 5; i++) {
    const neighbor = nearest(hand.strand.at(-1) ?? start);
    if (!neighbor || (i && distance(start, neighbor) > rest[neighbor.i].r0 * 2.5)) break;
    recruit(neighbor);
  }
}
function pull() {
  const chain = hand.strand;
  const tip = chain[0], root = chain.at(-1), next = nearest(root);
  if (!hand.broken && next && chain.length < 16 && distance(root, next) > 2 * root.pullRadius) recruit(next);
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
    const impulse = (350 * (length - 1.6 * a.pullRadius) + 18 * rate) * dt;
    a.vx += nx * impulse; a.vy += ny * impulse;
    b.vx -= nx * impulse; b.vy -= ny * impulse;
    a.vol = mix(a.vol, clamp(1.6 * a.pullRadius / length, .3025, 1), .18);
    a.stretch = length > 2.55 * Math.min(a.pullRadius, b.pullRadius) ? a.stretch + dt : 0;
    if (a.stretch >= .05) {
      for (const drop of chain.splice(i + 1)) drop.state = 'BODY';
      hand.broken = true;
      stats.breaks++;
      break;
    }
  }
  age = .34;
  keep = 0;
}

function pulse(age) {
  return Math.exp(-((age - .11) ** 2) * 330) + .58 * Math.exp(-((age - .32) ** 2) * 430);
}
function step() {
  time += dt; beat += dt;
  recoil *= Math.exp(-5 * dt);
  leanX = mix(leanX, aimX, .07); leanY = mix(leanY, aimY, .07);
  const heart = .025 * pulse(time % (60 / 54)) + .19 * (pulse(beat) + pulse(beat - .62));
  churn = mix(churn, Number(mission === 'think'), .06);
  for (const r of rest) {
    const scale = radius * (1 + heart - .055 * churn);
    r.x = r.baseX * scale + leanX + 2.4 * Math.sin(time * 1.3 + r.baseY * 4) + .6 * Math.cos(time * 2 + r.i);
    r.y = r.baseY * scale + leanY + 2.2 * Math.cos(time * 1.1 + r.baseX * 5) + .7 * Math.sin(time * 2 + r.i);
    if (r.i >= 58) r.y += (r.i - 57) * 1.6 * Math.sin(time * 2 + r.i * .23);
  }
  if (hand.held) pull();
  if (age < 2.5 || voice.some(Boolean) || particles.some(p => p.state === 'SAT' || p.state === 'LINK')) {
    substep(); substep();
  }
  growDrops();
}
function voiceForce(p, q) {
  const [low, lowMid, hiMid, high] = voice;
  const a = Math.atan2(q.y, q.x), edge = smooth((Math.hypot(q.x, q.y) - 6) / 18);
  const lobe = Math.exp(4.5 * (Math.cos(a - time * 3.6) - 1)) + .7 * Math.exp(5.5 * (Math.cos(a + time * 2.4 + 2.1) - 1));
  const surge = low * (2.6 * lobe - .45) + edge * high * .95 * Math.sin(9*a + time*21);
  const shear = edge * (1.85 * lowMid * Math.sin(2*a - time*5.4) - 1.65 * hiMid * Math.cos(5*a + time*8.2));
  p.ax += 780 * U * (surge*q.x - shear*q.y);
  p.ay += 780 * U * (surge*q.y + shear*q.x);
}
function substep() {
  age += h;
  const talking = voice.some(Boolean);
  const finish = smooth((age - .9) / .25), polish = smooth((age - 1.6) / .2);
  const omega = talking ? 7.4 : 10.5 + 12.5 * finish;
  if (!hand.held) keep = mix(keep, talking ? 1 : 1 - finish, 1 - Math.exp(-h / .05));
  pairForces();
  for (const p of body) {
    const q = Q[p.i], bias = B[p.i], pulled = p.state === 'PULL';
    const free = !p.links && Math.hypot(p.x, p.y) > 54 * U;
    if (free) p.release = Math.max(.75, p.release);
    const g = hand.held ? 1 : smooth((age - p.release) / .26);
    const spring = pulled ? 16 : g * omega * omega;
    const damping = pulled ? 2 : 2 * g * (.9 + .1 * finish) * omega;
    const drag = free ? .9 : 1.5 + 5 * smooth((age - .06) / .12) * (1 - .7 * g);
    const decay = pulled ? 1 : Math.exp(-(drag + (p.contact ? 9 : 0)) * h);
    if (talking) voiceForce(p, q);
    const ax = p.ax - keep*p.s*bias.x - spring*(p.x - q.x*U) - damping*p.vx;
    const ay = p.ay - keep*p.s*bias.y - spring*(p.y - q.y*U) - damping*p.vy;
    p.vx = (p.vx + h * ax) * decay;
    p.vy = (p.vy + h * (ay - (free ? gravity * (1 - g) : 0))) * decay;
    cap(p);
    advance(p);
    const d = Math.hypot(p.x - q.x*U, p.y - q.y*U) / U;
    const target = 1 - smooth((d - .25) / 3);
    const blend = target < p.s ? 1 - Math.exp(-h / .012) : Math.max(1 - Math.exp(-h / .07), polish);
    p.s = mix(p.s, target, blend);
    const relax = age > .35 ? Math.max(1 - Math.exp(-h / .12), polish) : 0;
    p.mx = mix(p.mx, p.x, relax); p.my = mix(p.my, p.y, relax);
    if (!pulled) p.vol = mix(p.vol, 1, .04);
  }
  for (let i = 64; i < 96; i++) {
    const p = particles[i];
    if (p.state === 'OFF') continue;
    p.life += h;
    if (p.state === 'LINK') { filament(p); continue; }
    const drag = Math.exp(-(.9 + (p.contact ? 9 : 0)) * h);
    p.vx *= drag; p.vy = (p.vy - gravity * h) * drag;
    advance(p);
    p.mx = p.x; p.my = p.y;
    p.vol = 1 - smooth((p.life - .85) / .45);
    if (p.vol <= 0 || p.y < cy - height - 24) p.state = 'OFF';
  }
}

let previous = -Infinity, first = -Infinity;
function tap(x, y) {
  const now = performance.now();
  if (now - first <= 900) {
    beat = 0;
    first = previous = -Infinity;
    pokeLiquid(x, y, 3);
  } else {
    first = previous; previous = now;
    pokeLiquid(x, y, now - first <= 900 ? 2 : 1);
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
  if (hand.strand.length) age = .12;
  for (const p of hand.strand) p.state = 'BODY';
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
  splash(level = 1) { pokeLiquid(0, 0, clamp(level, 1, 3)); },
  setVoiceBands(low, lowMid, hiMid, high, level, speaking) {
    const voiceActive = voice.some(Boolean);
    voice = [low, lowMid, hiMid, high].map(v => speaking ? clamp(v, 0, 1) * Math.sqrt(clamp(level * 3, 0, 1)) : 0);
    if (speaking || voiceActive) age = Math.min(age, 1.2);
  },
  setMissionState(mode) {
    mission = mode;
    if (mode === 'act' && render) { recoil = 1; leanX = -radius * .17; leanY = radius * .09; }
  },
  setVideoPlaying(playing) { stats.videoPlaying = Boolean(playing); sync(); },
};
if (new URLSearchParams(location.search).has('qa')) {
  window.__bfFluidQa = { particles, hanging, rest, Q, get radius() { return radius; }, hand, stats, ink };
}
logo.addEventListener('load', initialize, { once: true });
initialize();
