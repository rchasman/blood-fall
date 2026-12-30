'use strict';

{
  const vertex = `#version 300 es
  layout(location=0) in vec2 position;
  layout(location=1) in vec4 style;
  out vec4 printStyle;
  void main() {
    printStyle = style;
    gl_Position = vec4(position / vec2(320., -130.) + vec2(-1., 1.), 0., 1.);
  }`;
  const fragment = `#version 300 es
  precision highp float;
  in vec4 printStyle;
  out vec4 color;
  uniform float dpr;
  uniform vec2 resolution;
  const vec3 ground = vec3(9,9,9);
  const vec3 slate = vec3(25,24,27);
  const vec3 oxblood = vec3(74,15,24);
  const vec3 crimson = vec3(158,21,40);
  const vec3 hot = vec3(255,42,61);
  const vec3 bone = vec3(241,239,233);
  const vec3 wires[4] = vec3[4](slate, crimson, bone, hot);
  const vec3 ramp[6] = vec3[6](ground, slate, oxblood, crimson, hot, bone);
  const int bayer[16] = int[16](0,8,2,10,12,4,14,6,3,11,1,9,15,7,13,5);
  void main() {
    int ink = int(printStyle.x + .5);
    float radius = printStyle.z;
    float offset = printStyle.w;
    float pixel = length(vec2(dFdx(offset), dFdy(offset)));
    if (radius > 0.) {
      if (abs(offset) >= max(radius, .5 * pixel)) discard;
      color = vec4(wires[ink] / 255., 1.);
      return;
    }
    float cell = max(1., floor(dpr * 2.));
    vec2 dotXY = floor(gl_FragCoord.xy / cell);
    ivec2 index = ivec2(dotXY) & 3;
    float threshold = (float(bayer[index.x + index.y*4]) + .5) / 16.;
    vec2 uv = (dotXY + .5) * cell / resolution;
    float tone = abs(printStyle.y);
    if (printStyle.y < 0.) {
      vec2 hatch = mod(vec2(dotXY.x + dotXY.y, dotXY.x - dotXY.y), 8.);
      if (min(hatch.x, hatch.y) < 1.) tone = .94;
    }
    float light = .65 + .55 * uv.y + .22 * cos(19. * uv.x + 4. * uv.y);
    float level = sqrt(tone) * light * 3.2;
    if (ink == 0 && tone > 0.) {
      vec2 p = (uv - vec2(.5,.23)) * vec2(2.,5.);
      level = 1.45 * max(0., 1. - dot(p,p));
    }
    if (ink == 2) level = 5. * tone;
    if (ink == 3) level = min(4.6, sqrt(tone) * (3. + 1.4 * light));
    int shade = int(clamp(floor(level + 1. - threshold), 0., 5.));
    color = vec4(ramp[shade] / 255., 1.);
  }`;

  const grid = 0, grey = 1, bone = 2, red = 3;
  const tau = Math.PI * 2;
  const range = (n, f) => Array.from({ length: n }, (_, i) => f(i));
  const unit = x => Math.max(0, Math.min(1, x));
  function ease(x) {
    const t = unit(x);
    return t*t*(3 - 2*t);
  }
  const project = (x, y, z) => [x + .72*z, y - .44*z];
  const polar = (x, y, r, a, scale = 1) => [x + scale*r*Math.cos(a), y + r*Math.sin(a)];
  const rect = (x, y, w, h) => [[x,y], [x+w,y], [x+w,y+h], [x,y+h]];

  function renderer(canvas, id) {
    const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false });
    if (!gl) return null;
    const program = gl.createProgram();
    function attach(type, source) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
      gl.deleteShader(shader);
    }
    attach(gl.VERTEX_SHADER, vertex);
    attach(gl.FRAGMENT_SHADER, fragment);
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      const logs = gl.getAttachedShaders(program).map(shader => gl.getShaderInfoLog(shader));
      console.warn(id, gl.getProgramInfoLog(program), ...logs);
      gl.deleteProgram(program);
      return null;
    }
    gl.useProgram(program);
    gl.disable(gl.DITHER);
    const dpr = gl.getUniformLocation(program, 'dpr');
    const resolution = gl.getUniformLocation(program, 'resolution');
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.enableVertexAttribArray(0);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 24, 0);
    gl.vertexAttribPointer(1, 4, gl.FLOAT, false, 24, 8);

    // Submit back to front: hidden construction edges disappear under the next plate.
    let data = new Float32Array(65536), cursor = 0;
    function point([x,y], ink, tone, radius = 0, offset = 0) {
      if (cursor + 6 > data.length) {
        const next = new Float32Array(data.length * 2);
        next.set(data);
        data = next;
      }
      data[cursor++] = x;
      data[cursor++] = y;
      data[cursor++] = ink;
      data[cursor++] = tone;
      data[cursor++] = radius;
      data[cursor++] = offset;
    }
    function line([x,y], [u,v], ink = bone, width = 1) {
      const r = width / 2, pad = r + 1.5;
      const k = pad / (Math.hypot(u-x, v-y) || 1);
      const dx = (v-y)*k, dy = (x-u)*k;
      const a = [x-dx,y-dy], b = [x+dx,y+dy], c = [u+dx,v+dy], d = [u-dx,v-dy];
      point(a,ink,1,r,-pad); point(b,ink,1,r,pad); point(c,ink,1,r,pad);
      point(c,ink,1,r,pad); point(d,ink,1,r,-pad); point(a,ink,1,r,-pad);
    }
    function path(points, ink, width) {
      for (let i = 1; i < points.length; i++) line(points[i-1], points[i], ink, width);
    }
    function face(points, ink, tone, edge = bone, width = 1) {
      for (let i = 2; i < points.length; i++) {
        point(points[0],ink,tone); point(points[i-1],ink,tone); point(points[i],ink,tone);
      }
      if (edge !== null) path([...points,points[0]],edge,width);
    }
    function block(x,y,w,h,z,ink = grey,tone = .125,edge = bone) {
      const [a,b,c] = rect(x,y,w,h);
      const top = project(x,y,z), far = project(x+w,y,z);
      face([a,top,far,b],ink,.5,edge,.8);
      face([b,far,project(x+w,y+h,z),c],ink,.25,edge,.8);
      face(rect(x,y,w,h),ink,tone,edge);
    }
    function circle(x,y,r,ink = bone,tone = 0,edge = ink,scale = 1) {
      const segments = Math.max(12,Math.ceil(r*1.7));
      face(range(segments,i => polar(x,y,r,i*tau/segments,scale)),ink,tone,edge);
    }
    function cross(x,y,r,ink = grey) {
      line([x-r,y],[x+r,y],ink); line([x,y-r],[x,y+r],ink);
    }
    function burst(x,y,dt) {
      if (dt < 0 || dt > 550) return;
      const t = dt / 550;
      for (let i = 0; i < 21; i++) {
        const a = i*2.4, r = 5 + (36 + i%5*9)*Math.sqrt(t);
        face([polar(x,y,r,a-.036),polar(x,y,r+16*(1-t),a),polar(x,y,r,a+.036)],i%3 ? red : bone,.8,null);
      }
    }
    function register() {
      face(rect(0,0,640,260),grid,1,null);
      for (let x = 0; x <= 640; x += 10) line([x,0],[x,260],grid,x%50 ? .48 : 1);
      for (let y = 0; y <= 260; y += 10) line([0,y],[640,y],grid,y%50 ? .48 : 1);
      for (const x of [12,628]) for (const y of [12,248]) cross(x,y,5);
    }
    function voice(time,ms,mode,media) {
      const pass = mode === 'admit', hit = mode === 'reject' && ms >= 720;
      const open = pass ? ease((ms-610)/340) : 0;
      const front = 25 + ms*.4;
      const tunnel = k => rect(351-308*k,127-94*k,616*k,188*k);
      for (const k of [.34,.48,.68,.96]) {
        const frame = tunnel(k);
        path([...frame,frame[0]],grey,.48);
      }
      for (const [i,a] of tunnel(.34).entries()) line(a,tunnel(.96)[i],grey,.6);
      for (let i = 0; i <= 56; i++) {
        const x = 25+i*5;
        line([x,214],[x,214+(i%5 ? 3 : 7)],grey);
        if (i%5 === 0) line([x,124],[x,132],grey);
      }
      line([25,214],[305,214],grey);
      line([25,128],[610,128],grey,.7);
      const trace = (i,phase) => {
        const x = 25+i, t = x*.128-time*3+phase;
        const pulse = mode === 'idle' ? 0 : 24*Math.exp(-(((front-x)/33)**2));
        const amp = (46+23*Math.sin(x*.048-time)+pulse)*Math.sin(i/291*Math.PI);
        return [x,128+amp*(.74*Math.sin(t)+.26*Math.cos(2.8*t))];
      };
      const signal = range(292,i => trace(i,0));
      for (const [i,[x,y]] of signal.entries()) {
        if (i) face([[x-1,128],signal[i-1],[x,y],[x,128]],red,.52,null);
        if (i%5 === 0) {
          const amp = (52+23*Math.sin(x*.048-time))*Math.sin(i/291*Math.PI);
          for (const side of [-1,1]) line([x,128+side*amp],[x+2,128+side*amp],bone);
        }
      }
      path(range(292,i => trace(i,.48)),grey,.7);
      path(signal,bone,1.25);
      // The blade tips orbit the spindle in the YZ plane.
      const count = media ? 16 : 10, spacing = 132/count;
      block(311,55,67,148,28,red,hit ? -.46 : .12);
      face(rect(317,62,55,132),red,hit ? -.55 : .06,grey);
      for (let i = 0; i < count; i++) {
        const y = 62+spacing*(i+.5), angle = .18+open*1.3;
        const tip = (x,side) => project(x,y+side*spacing*.45*Math.cos(angle),-side*spacing*.45*Math.sin(angle));
        face([tip(318,-1),tip(371,-1),tip(371,1),tip(318,1)],red,hit ? -.78 : .42+.38*Math.cos(angle),bone,.85);
        line(tip(320,0),tip(368,0),hit ? bone : grey,.72);
        circle(314,y,1.2,bone,1,null);
      }
      for (const x of [311,371]) block(x,54,6,149,6,grey,.35);
      for (const y of [59,198]) for (const x of [314,374]) circle(x,y,1.6,bone,1,null);
      if (hit) burst(310,128,ms-720);
      const lit = pass && ms >= 1160;
      const documentInk = lit ? red : grey;
      for (const depth of [14,7,0]) {
        const [x,y] = project(482,69,depth);
        block(x,y,80,120,4,documentInk,lit ? .44 : .06);
      }
      path([[541,69],[541,90],[562,90]],bone);
      line([541,69],[562,90],bone);
      for (let i = 0; i < 3; i++) line([492,80+i*5],[514+i*6,80+i*5],grey);
      path([[510,107],[510,157]],bone,1.6);
      path([[538,108],[538,127],[525,140],[510,140]],bone,1.6);
      for (const [x,y] of [[510,107],[510,157],[538,108],[510,140]]) circle(x,y,4,red,1,bone);
      for (let i = 0; i < 12; i++) line([492+i*5,171],[492+i*5,180],i%3 ? grey : bone,i%4+1);
      if (pass && ms >= 720) {
        const x = 311+171*unit((ms-720)/440);
        line([305,128],[x,128],red,2);
        face([[x-8,128],[x,123],[x+8,128],[x,133]],red,1,bone);
      }
    }

    function memory(time,ms,mode) {
      const bad = mode === 'reject', good = mode === 'admit';
      const locked = bad && ms >= 360, saved = good && ms >= 900;
      for (const lower of [false,true]) {
        const y = lower ? 187 : 85, danger = lower && locked;
        const steel = danger ? red : grey;
        block(29,y-32,297,68,30,steel,.12);
        face(rect(37,y-24,280,48),steel,danger ? -.32 : 0,grey);
        for (let x = 42; x < 315; x += 23) {
          path([[x,y+23],[x+14,y+14],[x+14,y-18]],steel,.65);
          line([x,y-30],[x+5,y-30],bone,2);
          circle(x,y+30,1.5,bone,1,null);
        }
        for (const dy of [-15,15]) {
          block(38,y+dy-2,272,4,4,steel,.2,grey);
          for (const x of [56,118,243,290]) block(x,y+dy-4,5,8,3,steel,.5);
        }
        path([[310,y],[351,y],[368,y+(lower ? -17 : 17)],[389,y+(lower ? -17 : 17)]],grey,7);
        path([[310,y],[351,y],[368,y+(lower ? -17 : 17)],[389,y+(lower ? -17 : 17)]],grid,4);
        for (const x of [109,132,232,255,278,301,340]) path([[x-4,y-4],[x,y],[x-4,y+4]],danger ? red : bone);
        const gap = lower ? 11*(1-ease((ms-250)/110)*Number(bad)) : 14*Number(good)*(ease((ms-160)/210)-ease((ms-600)/230));
        for (const x of [150,206]) block(x,y-36,8,74,14,grey,.35);
        for (const side of [-1,1]) {
          const top = y+side*gap+(side < 0 ? -23 : 0);
          block(158,top,46,23,14,steel,danger ? -.64 : .32);
          block(162,top+5,38,13,3,steel,.14);
          for (const x of [166,196]) circle(x,top+11,2.5,bone,.25);
          for (let i = 0; i < 4; i++) line([174+i*4,top+8],[174+i*4,top+15],grey);
          line([158,y+side*gap],[204,y+side*gap],red,2);
        }
        const gx = 310, gy = y-28;
        circle(gx,gy,16,grey,.14,bone);
        circle(gx,gy,13,grid,0,grey);
        for (let i = 0; i < 15; i++) {
          const a = 2.4+i*.33;
          line(polar(gx,gy,i%3 ? 10 : 8,a),polar(gx,gy,12,a),i>10 ? red : bone);
        }
        line([gx,gy],polar(gx,gy,9,danger ? 6 : 3.6+gap*.1),red,2);
        const x = lower ? 72+82*unit(ms/360)*Number(bad) : 72+310*unit(ms/900)*Number(good);
        if (lower) {
          for (let i = 0; i < 6; i++) {
            const dx = x-13+i*4;
            line([dx,y-7+i%3],[dx,y+6-i%2],danger ? red : bone,2);
            line([dx,y-11],[dx+2,y-11],bone);
          }
          if (locked) burst(154,y,ms-360);
        } else if (!saved) block(x-10,y-7,19,14,6,red,.86);
      }
      block(379,37,235,192,25,grey,.15);
      block(385,43,223,180,7,saved ? red : grey,.25);
      face(rect(395,50,208,166),grid,0,bone);
      for (const y of [65,115,165]) block(376,y,13,29,6,grey,.44);
      for (let i = 0; i < 25; i++) line([614,48+i*7],[i%5 ? 620 : 625,44+i*7],saved ? red : bone);
      for (let i = 0; i < 5; i++) line([590,70+31*i],[596,70+31*i],saved ? red : grey,3);
    }
    function codemode(time,ms,mode,latched) {
      const racing = mode === 'race', holding = mode === 'holding';
      const locked = holding || (mode === 'blocked' && (ms >= 450 || latched));
      const wall = locked ? red : grey;
      const frame = rect(32,50,535,172);
      const rear = frame.map(([x,y]) => project(x,y,53));
      path([[191,rear[0][1]],rear[0],rear[3],rear[2],rear[1],[449,rear[1][1]]],grey);
      for (const [i,p] of frame.entries()) line(p,rear[i],bone);
      face([frame[1],rear[1],rear[2],frame[2]],wall,locked ? -.42 : -.06,wall);
      for (let y = 55; y < 220; y += 10) line([32,y],[70,y-23],grey,.7);
      for (const lower of [false,true]) {
        const y = lower ? 201 : 113;
        const advance = lower ? 24*unit(ms/142) : ms/200;
        block(47,y,503,6,36,grey,.18,grey);
        for (let i = 23; i >= 0; i--) {
          const x = 61+20.5*i, lit = racing && i+1 <= advance;
          const ink = lit && lower ? red : grey;
          const edge = lit ? ink : bone;
          const page = (u,v) => project(x+u*.48,y-5+v,u*.66);
          const fold = [page(10,-30),page(10,-24),page(16,-24)];
          face([page(0,-30),page(10,-30),page(16,-24),page(16,0),page(0,0)],ink,lit ? -.54 : .13,edge);
          path(fold,edge);
          for (let j = 0; j < 3; j++) line(page(3,-19+j*4),page(12-j%2*4,-19+j*4),lit ? bone : grey,.8);
          line([x,y+3],[x+8,y+3],lit ? ink : bone,1.5);
          if (i%6 === 0) path([[x,y+7],[x-7,y+14],[x-20,y+14]],grey,.7);
        }
        if (racing && advance < 24) {
          const x = 61+20.5*advance;
          if (lower) face([[x-12,y+6],[x+14,y-10],[x+14,y-55],[x-12,y-39]],red,.69,red,1.6);
          else {
            const cx = 69+20.5*Math.floor(advance);
            path([...rect(cx-11,y-42,22,41),[cx-11,y-42]],red,1.4);
            cross(cx,y-22,17,red);
          }
        }
      }
      path([frame[1],frame[2],frame[3],frame[0]],grey);
      line([100,50],[482,50],grey,.7);
      for (const [x,y] of [...frame,...rear]) cross(x,y,6,bone);
      if (!racing && mode !== 'idle') {
        const end = mode === 'approved' ? 637 : 64+516*unit(ms/450);
        const stop = locked ? 580 : end;
        for (let x = 64; x < stop; x += 12) line([x,140],[x+7,140],bone,1.5);
        path([[stop-7,134],[stop,140],[stop-7,146]],red,2);
        if (locked) {
          const y = 140-9*(1-ease((ms-450)/95))*Number(!latched && !holding);
          path(range(17,i => polar(583,y-9,10,Math.PI+i*Math.PI/16)),bone,3);
          block(566,y-9,34,25,5,red,.88);
          circle(583,y,3,bone,1);
          line([583,y],[583,y+8],bone,2);
          if (holding) line([64,146],[64+502*unit(ms/800),146],red,2);
          if (mode === 'blocked') burst(565,140,ms-450);
        }
      }
    }

    function verify(time,ms,mode) {
      const safe = mode === 'proved', stopped = safe && ms >= 1020, failed = !safe && ms >= 1300;
      const shift = safe ? ease((ms-650)/335) : 0;
      const nodes = range(29,i => {
        const y = (i-14)/14.5, r = Math.sqrt(1-y*y), a = i*2.4+time*.14;
        const z = r*Math.sin(a), scale = 1/(1-z*.23);
        return { p: [320+284*r*Math.cos(a)*scale,125+110*y*scale], z };
      });
      for (const [i,node] of nodes.entries()) {
        for (const step of [3,5,8]) {
          const next = nodes[i+step];
          if (next) line(node.p,next.p,grey,.48+.2*node.z);
        }
        circle(...node.p,2.1+node.z*.65,node.z > 0 ? bone : grey,1,null);
      }
      const y = 107;
      for (const side of [-1,1]) line([30,y+side*7],[610,y+side*7],grey);
      for (const i of [-1,0,1]) {
        const x = 320+i*216, scale = i ? .86 : .97;
        const error = i === 1 && failed;
        const at = (radius,a) => polar(x,y,radius,a,scale);
        const turn = time*.12*(i || 1)+Number(i === 0)*shift*1.12;
        const rim = (r,angle,z) => {
          const [u,v] = at(r,angle);
          return [u+i*z*.64,v-z*.43];
        };
        circle(x+i*8,y-5,69,grey,.28,bone,scale);
        for (let j = 0; j < 48; j++) line(rim(69,j*tau/48,0),rim(69,j*tau/48,12),grey);
        circle(x,y,69,grey,.06,bone,scale);
        circle(x,y,56,grey,.25,bone,scale);
        circle(x,y,48,grey,0,bone,scale);
        for (let j = 0; j < 72; j++) {
          const a = j*tau/72;
          line(at(j%6 ? 62 : 57,a),at(67,a),j%6 ? grey : bone,j%6 ? .9 : 1.7);
        }
        for (let j = 0; j < 12; j++) {
          const a = j*tau/12+turn, b = a+.46;
          const tooth = [at(48,a),at(54,a+.05),at(54,b-.06),at(48,b),at(39,b),at(39,a)];
          face(tooth,j%4 ? grey : red,.48,grey,.7);
          const active = j < 3+i || error || (stopped && i === 0);
          face([at(38,a),at(38,b),at(19,b+.49),at(19,a+.49)],active ? red : grey,active ? .76 : .22,bone,.78);
        }
        circle(x,y,19,red,error ? -.75 : 0,bone,scale);
        for (const a of [.8,2.36,3.94,5.5]) circle(...at(59,a),2.3,grey,1,bone);
        if (error) {
          circle(x,y,39,red,-.54,bone,scale);
          for (const sign of [-1,1]) line([x-11,y-11*sign],[x+11,y+11*sign],bone,3);
        }
      }
      const end = safe ? 320 : 536;
      const token = 104+(end-104)*unit(ms/(safe ? 1020 : 1300));
      line([104,y],[token,y],red,2);
      const detent = a => polar(320,y-18,23,a);
      const angle = .22+shift*1.35;
      face([[315,y-18],detent(angle+.18),detent(angle-.18),[325,y-18]],red,.82,bone);
      circle(320,y-18,4,grey,.5,bone);
      if (stopped || failed) burst(end,y,ms-(safe ? 1020 : 1300));
      else face(range(6,j => polar(token,y,10,j*tau/6)),red,.84,bone,1.5);
    }
    const scene = { voice, memory, codemode, verify }[id];
    return (clock, elapsed, [mode, option], pixelRatio) => {
      cursor = 0;
      register();
      scene(clock/1000,elapsed,mode,option);
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.uniform1f(dpr, pixelRatio);
      gl.uniform2f(resolution, canvas.width, canvas.height);
      gl.bufferData(gl.ARRAY_BUFFER, data.subarray(0,cursor), gl.STREAM_DRAW);
      gl.drawArrays(gl.TRIANGLES, 0, cursor/6);
    };
  }

  function still(canvas, id) {
    const path = d => `<path d="${d}"/>`;
    const repeat = (n, draw) => Array.from({ length: n }, (_, i) => draw(i)).join('');
    const drawings = {
      voice: () => repeat(8, i => path(`M0 125 Q70 ${40+i*24} 120 125 T240 125 T352 125`)) +
        '<ellipse cx="352" cy="125" rx="28" ry="75"/><rect x="504" y="74" width="56" height="94"/>',
      memory: () => repeat(2, i => `<rect x="20" y="${56+i*96}" width="336" height="54" rx="14"/><circle cx="75" cy="${83+i*96}" r="14"/>`) +
        '<rect x="376" y="35" width="240" height="190" rx="18"/>',
      codemode: () => repeat(48, i => `<rect x="${84+i%24*20}" y="${i<24?78:166}" width="11" height="29"/>`),
      verify: () => path('M102 108H538') + repeat(3, i => `<circle cx="${102+i*218}" cy="108" r="48"/><circle cx="${102+i*218}" cy="108" r="37"/>`)
    };
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 260" fill="#090909" stroke="#f1efe9" stroke-width="1">${drawings[id]()}</svg>`;
    canvas.style.background = `url("data:image/svg+xml,${encodeURIComponent(svg)}") center / contain no-repeat #090909`;
  }

  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  function stage(id, update) {
    const canvas = document.querySelector(`#${id} canvas`);
    let render, frame, last, state, visible = false;
    let elapsed = 0, duration = 0, clock = 0, pixelRatio;
    function draw(now) {
      const delta = last === undefined ? 0 : Math.max(0, now - last);
      last = now;
      clock += delta;
      const animate = render && !motion.matches;
      if (!state || elapsed < duration) {
        elapsed = animate ? Math.min(duration, elapsed + delta) : duration;
        state = update(elapsed);
      }
      render?.(clock, elapsed, state, pixelRatio);
      if (animate && (elapsed < duration || id === 'voice' || id === 'verify')) {
        frame = requestAnimationFrame(draw);
      }
    }
    function resume() {
      cancelAnimationFrame(frame);
      last = undefined;
      if (!visible || document.hidden) return;
      pixelRatio = Math.min(devicePixelRatio, 1920 / canvas.clientWidth);
      const scale = canvas.clientWidth * pixelRatio / 640;
      const width = Math.round(640 * scale);
      if (canvas.width !== width) {
        canvas.width = width;
        canvas.height = Math.round(260 * scale);
      }
      if (render === undefined) {
        render = renderer(canvas, id);
        if (!render) still(canvas, id);
      }
      draw(performance.now());
    }
    canvas.addEventListener('webglcontextlost', event => {
      event.preventDefault();
      render = null;
      still(canvas, id);
      resume();
    });
    canvas.addEventListener('webglcontextrestored', () => {
      canvas.style.background = '';
      render = undefined;
      resume();
    });
    new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      resume();
    }).observe(canvas);
    document.addEventListener('visibilitychange', resume);
    window.addEventListener('resize', resume);
    motion.addEventListener('change', resume);
    return ms => {
      elapsed = 0;
      duration = ms;
      state = undefined;
      if (!visible || document.hidden) update(duration);
      else resume();
    };
  }
  window.bloodfallGpuSims = { stage };
}
