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
    function panel(x,y,w,h,edge) {
      block(x,y,w,h,17,grey,.045,edge);
      face(rect(x,y,w,27),red,.16,edge);
      for (let i = 0; i < 3; i++) circle(x+11+i*9,y+14,2.5,i ? grey : bone,1,null);
      for (let i = 0; i < 5; i++) line([x+w-25+i*4,y+10],[x+w-25+i*4,y+17],edge);
    }
    function background(time,ms,mode,progress) {
      const yielded = mode === 'yield', recording = mode === 'record';
      const scroll = mode === 'pin' ? ease((ms-2000)/800) : 0;
      panel(319,25,277,159,red);
      face(rect(340,68,229,35),grid,0,red);
      if (recording || mode === 'compile') {
        for (let i = 0; i < 4; i++) {
          const x = 350+i*54;
          const ready = recording ? ms >= i*440 : progress*4 >= i;
          block(x,120,40,47,8,ready ? red : grey,.22);
          for (let j = 0; j < 7; j++) {
            const h = ready ? 3+10*Math.abs(Math.sin(time*6+j*2+i)) : 2;
            line([x+5+j*5,143-h],[x+5+j*5,143+h],bone,2);
          }
        }
      } else if (mode === 'agent') {
        for (let i = 0; i < 3; i++) {
          const y = 120+i*15;
          const added = i > 0;
          line([353,y],[361,y],added ? bone : red,2);
          if (added) line([357,y-4],[357,y+4],bone,2);
          line([373,y],[536-i*37,y],added ? bone : red,3);
        }
        line([351,170],[564,170],grey,4);
        line([351,170],[351+213*progress,170],red,4);
        if (progress === 1) path([[541,141],[550,150],[569,124]],red,4);
      } else {
        for (let i = 0; i < 6; i++) {
          const y = 117+i*17-scroll*34;
          if (y < 111 || y > 172) continue;
          face(rect(343,y-4,8,8),red,i%2 ? .2 : .9,bone);
          line([361,y],[381+(i*47+61)%143,y],grey,3);
          line([514,y],[552,y],i%2 ? red : bone,2);
        }
        block(576,110+scroll*40,5,22,3,red,.9);
        if (mode === 'pin' && ms < 3000) {
          const x = 354+185*ease((ms-200)/600), y = 85+45*scroll;
          circle(x,y,9,red,0,red);
          cross(x,y,13,bone);
          burst(354,85,ms-100);
          line([358,98],[358+185*unit((ms-1000)/880),98],red,3);
        }
      }
      panel(30,49,295,160,bone);
      line([61,76],[61,209],grey);
      for (let i = 0; i < 7; i++) {
        const y = 92+i*17;
        line([41,y],[50,y],grey,2);
        const indent = 72+16*(i%3);
        line([indent,y],[indent+24,y],red,4);
        const end = indent+55+(i*89)%110;
        if (i === 4) {
          const caret = indent+34+Math.floor(time*7%16)*7;
          line([indent+31,y],[caret,y],bone,3);
          line([caret+3,y-7],[caret+3,y+7],red,2);
        } else {
          line([indent+31,y],[end,y],bone,3);
          line([end+6,y],[end+26,y],grey,3);
        }
      }
      const x = recording ? 124+80*ease(ms/1500) : 199+64*Math.sin(time*1.5)+Number(yielded)*35;
      const y = recording ? 127 : 128+31*Math.cos(time*2);
      if (recording) {
        line([101,132],[213,132],red,2);
        circle(x,y,12,red,.3,bone);
      }
      const pointer = [[0,0],[5,31],[12,23],[20,36],[26,32],[18,19],[30,17],[0,0]].map(([u,v]) => [x+u,y+v]);
      face([pointer[0],pointer[1],pointer[2],pointer[5],pointer[6]],bone,1,null);
      face(pointer.slice(2,6),bone,1,null);
      path(pointer,grid,2);
      if (yielded) {
        burst(x,y,ms);
        circle(289,97,12,red,.65,bone);
        for (const dx of [-3,3]) line([289+dx,92],[289+dx,102],bone,2);
      }
    }

    function layoutLabels(count) {
      return range(count,i => {
        const side = i%2 ? 1 : -1, angle = (Math.floor(i/2)-(count/4-.5))*.65;
        const anchor = [474+side*68*Math.cos(angle),132+68*Math.sin(angle)];
        return { anchor, x: 474+side*106, y: 82+angle*10 };
      }).reduce((placed,label) => {
        const y = range(5,i => label.y+i*32).find(y => placed.every(other =>
          Math.abs(other.x-label.x) >= 28 || Math.abs(other.y-y) >= 28));
        return [...placed, { ...label, y }];
      }, []);
    }
    let lastLayout;
    const labels = id === 'draws' ? layoutLabels(8).map((position,i) => {
      const badge = document.createElement('span');
      badge.className = 'hud number';
      badge.textContent = i+1;
      badge.hidden = true;
      canvas.after(badge);
      return { ...position, badge };
    }) : [];
    function draws(time,ms,mode,packed) {
      const reveal = mode === 'draw' ? ease((ms-240)/950) : 1;
      const leak = mode === 'leak', blocked = leak && ms >= 520;
      panel(27,46,266,165,bone);
      block(288,74,9,136,11,red,blocked ? -.85 : -.21,red);
      for (let i = 0; i < 8; i++) line([293,85+i*16],[298,80+i*16],bone);
      const phase = mode === 'draw' && ms < 1500 ? ms/1500 : time*.5%1;
      const y = 98+62*phase*phase;
      const orbit = a => polar(154,133,33,a,2.85);
      path(range(100,i => orbit(i*tau/99)),grey,1.4);
      path(range(32,i => orbit(time*2-i*.032)),red,2);
      circle(...orbit(time*2),4,bone,1);
      circle(154,177,4,red,.5,grey,9-phase*5);
      for (const dx of [-8,8]) circle(154+dx,y,15,red,.87,red,1.12);
      path([[153,y-10],[154,y-19],[150,y-24]],bone,2);
      face([[155,y-17],[164,y-24],[174,y-24],[166,y-17]],bone,1,null);
      path([[137,y],[139,y-6],[143,y-8]],bone,2);
      if (leak) {
        const end = 179+109*unit(ms/520);
        line([179,136],[end,136],red,3);
        path([[end-9,128],[end,136],[end-9,144]],bone,2);
        burst(288,136,ms-520);
      }
      const ring = a => polar(474,132,68+1.5*Math.sin(3*a),a);
      for (let i = 0; i < 128*reveal; i++) {
        const a = i*tau/128;
        line(ring(a),ring(a+tau/128+.005),bone,1.6+1.2*Math.cos(a*2));
      }
      const arrow = t => [438+72*t,153+86*t*(1-t)];
      const stroke = unit((reveal-.5)*2);
      for (let i = 0; i < 48*stroke; i++) line(arrow(i/48),arrow((i+1)/48),red,1+i/12);
      if (stroke === 1) face([[493,152],[516,146],[508,170]],red,1,null);
      const spread = mode === 'pack' ? ease(ms/720) : 1;
      const layout = `${packed}:${spread}:${reveal >= .7}`;
      for (const [i,{ anchor,x,y,badge }] of labels.entries()) {
        const visible = (packed || i === 0 || i === 7) && reveal >= .7;
        if (lastLayout !== layout) badge.hidden = !visible;
        if (!visible) continue;
        const u = 474+(x-474)*spread, v = 132+(y-132)*spread;
        line(anchor,[u,v],bone);
        circle(...anchor,3,red,1,bone);
        if (lastLayout !== layout) {
          badge.textContent = packed || !i ? i+1 : 2;
          badge.style.setProperty('--x', u/6.4);
          badge.style.setProperty('--y', v/2.6);
        }
      }
      lastLayout = layout;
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

    function multistep(time, ms, mode, opt) {
      const state = opt || { step: -1, swapAt: -1e9, brainIdx: 0 };
      const step = state.step;
      const hijacked = mode === 'hijack';
      const waiting = mode === 'wait2fa';
      const doneAll = mode === 'done';

      // Left column: Swappable Brain Core (top) + Permanent Local Mac Memory Vault (bottom)
      const brainSwapDt = (time * 1000) - state.swapAt;
      const swapping = brainSwapDt >= 0 && brainSwapDt < 550;
      block(34, 42, 148, 56, 12, swapping ? red : grey, swapping ? .42 : .14, swapping ? red : bone);
      for (let i = 0; i < 11; i++) {
        const freq = 3.2 + (state.brainIdx % 4) * 1.1;
        const h = 4 + 13 * Math.abs(Math.sin(time * freq + i * (0.7 + state.brainIdx * 0.25)));
        line([48 + i * 11, 70 - h], [48 + i * 11, 70 + h], i % 3 === 0 ? red : bone, 2.5);
      }
      if (swapping) burst(108, 70, brainSwapDt);

      // Permanent On-Mac Memory Vault (preferences.json + session.json)
      block(34, 152, 148, 62, 12, red, .22, bone);
      for (let i = 0; i < 4; i++) {
        const y = 166 + i * 11;
        line([48, y], [56, y], red, 3);
        line([64, y], [142 + (i % 2) * 24, y], bone, 2.5);
      }

      // Vertical crimson data link between On-Mac Memory Vault and active Brain Core
      for (const x of [92, 124]) {
        line([x, 98], [x, 152], grey, 1.5);
        const py = 150 - ((time * 58 + x) % 50);
        circle(x, py, 3.2, red, 1, bone);
      }

      // Signal bus from Brain + Memory -> Kickstarter 50-Step Window
      const busY = [70, 126, 182];
      for (let b = 0; b < 3; b++) {
        const y = busY[b];
        line([182, y], [252, y], b === 1 ? red : grey, b === 1 ? 2 : 1.2);
        const px = 186 + ((time * 95 + b * 24) % 64);
        circle(px, y, hijacked && b === 1 ? 4.5 : 3, hijacked ? bone : red, 1, null);
      }

      // Right: Isometric Kickstarter 50-Step Workflow Window
      panel(252, 26, 354, 198, hijacked ? grey : red);

      // 5 GoalList 3D phase bars (g1..g5)
      for (let i = 0; i < 5; i++) {
        const y = 62 + i * 31;
        const isDone = doneAll || (step > i);
        const isCur = !doneAll && step === i;
        const isWait = waiting && i === 2;
        const isKilled = hijacked && (i === Math.max(0, Math.min(4, step)));
        const ink = isKilled ? red : (isCur || isWait ? red : (isDone ? grey : grid));
        const tone = isKilled ? .68 : (isCur || isWait ? .32 : (isDone ? .22 : .04));
        const edge = isCur || isWait || isKilled ? red : (isDone ? bone : grey);
        block(268, y, 318, 23, 5, ink, tone, edge);

        if (isDone) {
          path([[276, y + 12], [280, y + 16], [288, y + 7]], bone, 2.2);
        } else if (isCur && !isWait && !isKilled) {
          const r = 4.5 + 1.5 * Math.sin(time * 9);
          circle(282, y + 11.5, r, red, 1, bone);
        } else if (isWait) {
          circle(282, y + 11.5, 5, red, .9, bone);
        } else {
          circle(282, y + 11.5, 3, grey, .5, null);
        }

        const fillW = isDone ? 236 : (isCur ? 30 + 206 * ((time * 0.75) % 1) : 48 + (i * 29) % 70);
        line([296, y + 19], [296 + fillW, y + 19], isDone ? bone : (isCur ? red : grey), isCur ? 3 : 2);
        if (isCur && !isWait && !isKilled) {
          const sx = 296 + fillW;
          line([sx, y + 14], [sx, y + 21], bone, 2);
        }
        for (let t = 0; t < 3; t++) {
          line([542 + t * 12, y + 9], [542 + t * 12, y + 14], isDone ? bone : (isCur ? red : grey), 2);
        }
      }

      if (waiting) {
        const lx = 430, ly = 132 + 2 * Math.sin(time * 6);
        path(range(17, i => polar(lx, ly - 10, 11, Math.PI + i * Math.PI / 16)), bone, 3);
        block(lx - 18, ly - 10, 36, 26, 6, red, .88, bone);
        circle(lx, ly + 1, 3.2, bone, 1, null);
        line([lx, ly + 1], [lx, ly + 10], bone, 2.2);
      }

      if (hijacked) {
        const slam = ease(ms / 180);
        const py = 58 + (1 - slam) * 26;
        panel(312, py, 240, 120, red);
        line([392, py + 44], [472, py + 100], red, 5);
        line([472, py + 44], [392, py + 100], red, 5);
        circle(432, py + 72, 26, red, .25, bone);
        burst(432, py + 72, ms - 120);
      }

      if (doneAll) burst(555, 198, ms);
    }

    const scene = { multistep, background, draws, voice, codemode }[id];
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
      multistep: () => '<rect x="34" y="42" width="148" height="56"/><rect x="34" y="152" width="148" height="62"/><rect x="252" y="26" width="354" height="198"/>',
      background: () => '<rect x="319" y="25" width="277" height="159"/><rect x="30" y="49" width="295" height="160"/>' + path('M190 125l4 30 8-10 14-2Z'),
      draws: () => '<rect x="27" y="46" width="266" height="165"/><circle cx="154" cy="132" r="20" fill="#ff2a3d"/><circle cx="474" cy="132" r="68"/>',
      voice: () => repeat(8, i => path(`M0 125 Q70 ${40+i*24} 120 125 T240 125 T352 125`)) +
        '<ellipse cx="352" cy="125" rx="28" ry="75"/><rect x="504" y="74" width="56" height="94"/>',
      codemode: () => repeat(48, i => `<rect x="${84+i%24*20}" y="${i<24?78:166}" width="11" height="29"/>`),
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
      if (animate && (elapsed < duration || ['multistep', 'voice', 'background', 'draws'].includes(id))) {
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
