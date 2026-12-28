'use strict';

// Each stage compiles only its own scene. Distances use a 640 x 260 film plane.
{
  const vertex = `#version 300 es
  void main() {
    vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
    gl_Position = vec4(p * 2. - 1., 0., 1.);
  }`;
  const optics = `#version 300 es
  precision highp float;
  uniform vec2 size;
  uniform float time, ms;
  uniform int action;
  uniform bool flag;
  out vec4 color;
  const vec3 red = vec3(1., .012, .026), steel = vec3(.61,.72,.89), fire = vec3(1.,.26,.055);
  const float tau = 6.283185;
  float sat(float x) { return clamp(x,0.,1.); }
  float sq(float x) { return x*x; }
  float glow(float d,float w) { return 1./(1.+sq(d/w)); }
  float wire(float d) { return glow(d,.65)+.17*glow(d,3.); }
  float hash(vec2 p) {
    vec3 q = fract(p.xyx*vec3(.1031,.103,.0973));
    q += dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
  }
  mat2 rot(float a) { return mat2(cos(a),sin(a),-sin(a),cos(a)); }
  float segment(vec2 p,vec2 a,vec2 b) {
    vec2 d=b-a;
    return length(p-a-d*sat(dot(p-a,d)/max(dot(d,d),.001)));
  }
  float panel(vec2 p,vec2 b,float bevel) {
    vec2 d=abs(p)-b+bevel;
    return min(max(d.x,d.y),0.)+length(max(d,0.))-bevel;
  }
  float hex(vec2 p) {
    vec2 h=vec2(1.73205,1.);
    vec2 a=mod(p,h)-.5*h, b=mod(p+.5*h,h)-.5*h;
    vec2 q=abs(dot(a,a)<dot(b,b)?a:b);
    return .5-max(q.y,dot(q,vec2(.866025,.5)));
  }
  vec3 flare(vec2 p) {
    return red*(1.5*glow(length(p),19.)+glow(length(p*vec2(.09,1)),1.2))
        +vec3(5.,2.,1.6)*glow(length(p),3.6);
  }
  vec3 burst(vec2 p,float dt,float direction) {
    if(dt<0. || dt>640.) return vec3(0);
    float t=dt/640., r=length(p);
    vec3 c=flare(p)*4.*exp(-10.*t)+red*(wire(r-145.*t)+.42*wire(r-103.*t))*(1.-t);
    for(int i=0;i<24;i++) {
      float f=float(i), u=hash(vec2(f,3.)), depth=.65+hash(vec2(f,7.));
      vec2 v=vec2(cos(f*2.4),sin(f*2.4))*(64.+145.*u);
      if(direction!=0.) v.x=direction*abs(v.x);
      vec2 b=(v*t+vec2(0.,85.*t*t))*depth;
      float d=segment(p,b,b-v*.07*depth);
      c+=mix(red,fire,u)*(2.*wire(d)+.33*glow(d,4.))*(1.-t);
    }
    return c;
  }
  vec3 sphere(vec2 p,float radius) {
    vec2 q=p/radius;
    float d=length(q);
    vec3 n=vec3(q,sqrt(max(0.,1.-d*d)));
    float shine=pow(sat(dot(n,normalize(vec3(-.5,-.6,1)))),28.)*step(d,1.);
    return red*(glow(d,.92)+1.4*glow(d-.88,.12))+vec3(3.,1.7,1.5)*shine
       +fire*.7*glow(d-.98,.035);
  }
  // Orthogonal crystal faces lit by a grazing strip light and a ruby core.
  vec3 crystal(vec2 p,vec3 b,float yaw,vec3 light,float power) {
    vec3 ro=vec3(0,-160,900), rd=normalize(vec3(p,-900)-vec3(0,-160,0));
    ro.xz=rot(yaw)*ro.xz; rd.xz=rot(yaw)*rd.xz;
    vec3 t=-ro/rd-abs(b/rd);
    float hit=max(t.x,max(t.y,t.z));
    vec3 q=ro+rd*hit;
    vec3 d=b-abs(q);
    float mask=smoothstep(-.65,.65,min(d.x+d.y,min(d.y+d.z,d.z+d.x)));
    if(min(d.x,min(d.y,d.z))< -.7) return vec3(0);
    float edge=min(max(d.x,d.y),min(max(d.y,d.z),max(d.z,d.x)));
    float face=step(max(t.y,t.z),t.x)*.55+step(max(t.x,t.z),t.y)*.92;
    float band=glow(q.y+.68*b.y+.63*q.x,b.y*.13);
    float rim=wire(edge)+.14*glow(edge,3.);
    vec3 c=steel*(.007+.052*face+.04*band+.35*rim*(face+.1));
    c+=light*(.055+power)*(.07+face+.23*band+rim*1.4+glow(q.y-b.y,b.y*.21));
    float stripe=glow(q.x+.48*q.y+.35*b.x,b.x*.085);
    float seam=wire(edge-2.)*.14;
    c+=steel*(stripe*.09+seam)*(.3+face);
    c+=light*(glow(edge-4.,1.)*.09+stripe*power*.32);
    return c*mask;
  }
  `;

  const voice = `
  vec3 scene(vec2 p) {
    vec2 g=p-vec2(352,125), m=p-vec2(531,120.+4.*sin(time));
    bool pass=action==admit;
    float dt=ms-720., unlock=pass?smoothstep(0.,310.,dt):0.;
    float impact=action==idle?0.:glow(dt,110.);
    float arrive=pass?smoothstep(1010.,1160.,ms):0.;
    float front=64.+ms*.4;
    vec3 hue=action==reject?steel:red;
    vec3 c=red*(.085+impact*.25)*glow(g.x,54.)*glow(g.y,100.);
    for(int i=0;i<5;i++) {
      float z=float(i), k=1.+z*.45;
      vec2 q=(p-vec2(336,122))*k;
      float d=panel(q,vec2(340,140),64.)/k;
      c+=(steel*.034+red*.045)*wire(d)+steel*.013*wire(d-5.);
    }
    if(g.x<0.) {
      float x=p.x, envelope=sin(sat(x/352.)*3.14159);
      float amp=(32.+21.*sin(x*.041+time*1.4)+14.*sin(x*.078-time*2.))*envelope;
      float pulse=action==idle?0.:glow(x-front,54.);
      float y=g.y;
      if(action==reject) y+=pulse*12.*(hash(vec2(floor(x*.65),floor(time*24.)))-.5);
      for(int i=0;i<13;i++) {
        float z=float(i)-6., phase=x*.06-time*3.+z*.22;
        float wave=sin(phase)*(.76+.24*cos(x*.077+z*.26))+sin(phase*2.14)*.25;
        float d=y-wave*(amp+25.*pulse)*(1.-abs(z)*.077)-z*1.35;
        c+=hue*(wire(d)*(.16+.66*glow(z,1.5))+.037*glow(d,9.))*(.4+envelope+pulse);
      }
      c+=hue*glow(y,amp*.33+3.)*(.17+pulse)+vec3(.5,.23,.21)*wire(y)*pulse;
    }
    vec2 shield=vec2(g.x*2.5,g.y)/max(.4,1.+g.x*.005);
    float radius=length(shield);
    shield*=1.+.07*impact*sin(radius*.22-time*12.);
    float edge=panel(shield,vec2(66.,flag?87.:72.),21.);
    float mesh=hex(shield/(flag?11.:16.));
    float field=(1.-unlock)*(1.-smoothstep(0.,1.,edge));
    c+=red*field*(.055+(.38+.19*sin(time*2.+shield.y*.05)+impact)*glow(mesh,.055)+.7*wire(edge+2.));
    c+=(red+.17)*field*wire(edge+1.5)*.55;
    if(action==reject) c+=burst(g,dt,-1.);
    if(pass && dt>0.) {
      float t=sat(dt/440.);
      c+=red*(wire(g.y)*2.+glow(g.y,7.)*.66)*smoothstep(-20.,0.,g.x)*(1.-smoothstep(0.,12.,p.x-min(front,531.)));
      c+=flare(g-vec2(179.*t,0))*(1.-.7*t);
      for(int i=0;i<32;i++) {
        float f=float(i);
        vec2 q=vec2(sin(f*31.)*(20.+55.*t),cos(f*1.37)*(56.+45.*t));
        c+=fire*glow(length(g-q),1.45)*3.*(1.-t);
      }
    }
    c+=red*glow(length(m),60.)*(.086+arrive*.45);
    c+=crystal(m,vec3(31,45,15),.49+.12*sin(time*.55),red,.22+arrive*1.2);
    vec2 mark=m-vec2(6,0);
    mark.y+=mark.x*.09;
    float branch=min(segment(mark,vec2(-7,-11),vec2(-7,10)),segment(mark,vec2(7,-9),vec2(7,6)));
    branch=min(branch,segment(mark,vec2(7,6),vec2(-7,6)));
    float ends=min(length(mark-vec2(-7,-11)),length(mark-vec2(7,-9)));
    c+=(red+.21)*(.67*wire(branch)+wire(ends-3.));
    c+=red*wire(length((m-vec2(0,66))*vec2(1,4.))-40.)*.66;
    c+=flare(m)*arrive*(.32+glow(ms-1160.,80.));
    return c;
  }`;
  const memory = `
  float armor(vec3 p,float gap) {
    p.y=abs(p.y)-gap-17.;
    vec3 q=abs(p)-vec3(17,15,25);
    return length(max(q,0.))+min(0.,max(q.x,max(q.y,q.z)))-2.;
  }
  vec3 door(vec2 p,float gap,vec3 background) {
    vec3 ro=vec3(-275,-145,700), rd=normalize(vec3(p,0)-ro);
    float t=-(ro.z-28.)/rd.z;
    vec3 q;
    for(int i=0;i<22;i++) {
      q=ro+t*rd;
      float d=armor(q,gap);
      if(d<.12) break;
      if(q.z< -28.) return background;
      t+=d;
    }
    vec2 h=vec2(.15,0.);
    vec3 n=normalize(vec3(armor(q+h.xyy,gap),armor(q+h.yxy,gap),armor(q+h.yyx,gap))-armor(q,gap));
    float rib=wire(mod(abs(q.y)-gap,7.)-3.5);
    float strip=wire(abs(q.y)-gap-3.);
    vec3 r=reflect(rd,n);
    vec3 metal=steel*(.025+.08*rib+.08*abs(n.x)+.55*glow(r.y+.19,.012)+.12*glow(r.x-.25,.08));
    float bolt=length(vec2(abs(q.x)-11.,abs(q.y)-gap-8.));
    float warning=step(.5,fract((q.x+q.y)*.105))*step(abs(q.y)-gap,5.);
    return metal+steel*.26*wire(bolt-1.5)+red*(strip*(.27+warning)+.3*glow(abs(q.x)-15.,1.4));
  }
  vec3 scene(vec2 p) {
    bool bad=action==reject, good=action==admit;
    float dt=ms-360.;
    float alarm=bad?smoothstep(0.,280.,ms)*(1.-smoothstep(760.,1350.,ms)):0.;
    if(bad && dt>0.) p+=vec2(sin(dt*.24),cos(dt*.15))*exp(-dt*.014)*5.;
    float open=good?smoothstep(170.,420.,ms)-smoothstep(660.,880.,ms):0.;
    float saved=good?glow(ms-900.,130.):0.;
    vec3 c=vec3(0);
    for(int i=0;i<2;i++) {
      bool lower=i==1;
      vec2 q=p-vec2(196,82.+float(i)*96.);
      float d=panel(q,vec2(176,37),14.);
      float a=abs(q.y), u=q.x/(1.-q.x*.00064);
      float rib=abs(mod(u,38.)-19.);
      float sweep=alarm*glow(q.x-190.*sin(ms*.012)+q.y*.65,48.);
      float seams=wire(d)+.5*wire(d+5.)+wire(d+10.);
      c+=steel*.048*seams+red*(.35*wire(d+7.)+.04*glow(d,11.));
      if(d< -9.) {
        float shine=glow(a-22.,2.5)+.34*glow(a-15.,1.7);
        c+=steel*(.009+.1*shine+.045*wire(rib)+.08*shine*glow(rib,6.));
        c+=red*(.12*wire(a-18.)+sweep*(.25+shine)+.23*wire(a-24.)*step(8.,rib));
        c+=red*(.22+open)*glow(q.y,4.)*(.3+.7*glow(q.x,97.));
        if(!lower && open>0.) {
          for(int slice=0;slice<8;slice++) {
            vec3 ray=vec3(q,(float(slice)-3.5)*5.);
            float width=5.+.18*abs(ray.x);
            float density=.6+.4*cos(atan(ray.y,ray.x)*31.+ray.z*.06+time);
            c+=(red+.08*fire)*open*density*glow(length(ray.yz),width)*.17;
          }
        }
      }
      float gap=lower?13.:open*26.;
      if(lower && bad) gap=26.*(1.-smoothstep(260.,360.,ms));
      if(abs(q.x)<36. && a<37.) c=door(q,gap,c);
      c+=flare(q-vec2(0,-33))*(.16+.7*sweep);
      if(lower) {
        vec2 box=q+vec2(132,0);
        if(bad) box.x-=132.*sat(ms/360.);
        box.x+=3.*hash(vec2(floor(box.y/3.),floor(time*19.)));
        float edge=panel(box,vec2(14,9),1.);
        if(!bad || dt<0.) c+=vec3(.35,.82,1.)*(wire(edge)+.47*glow(edge,5.)+.44*step(edge,0.)*sq(sin(box.y)));
        if(bad) c+=burst(q,dt,-1.);
      } else {
        vec2 ball=q+vec2(132,0);
        if(good) ball.x-=323.*sat(ms/900.);
        c+=sphere(ball,14.)*(1.-smoothstep(890.,980.,ms));
      }
    }
    vec2 v=p-vec2(497,130);
    float edge=panel(v,vec2(124,98),22.);
    if(edge<0.) c*=.1;
    float trim=wire(edge)+wire(edge+8.)+.6*wire(edge+15.);
    c+=steel*(.08*trim+.029*glow(edge+4.,3.));
    c+=red*((.85+saved)*wire(edge+11.)+(.13+saved*.3)*glow(edge+14.,16.));
    c+=red*glow(edge+23.+(ms-900.)*.29,4.)*saved;
    c+=red*(.26+alarm)*wire(abs(v.x)-119.)*step(abs(v.y),58.);
    return c;
  }`;

  const codemode = `
  vec3 scene(vec2 p) {
    bool racing=action==race, locked=action==blocked || action==holding;
    float dt=ms-450.;
    float charge=locked && (flag || dt>=0. || action==holding)?1.:0.;
    vec2 q=p-vec2(320,130);
    vec2 cage=vec2(q.x/(1.+q.y*.00095),q.y);
    float frame=panel(cage,vec2(274,92),21.);
    vec3 c=red*(.7*wire(frame)+.19*wire(frame+5.)+.052*glow(frame,13.));
    float mesh=glow(hex(cage/14.),.045);
    c+=red*mesh*(.018+.24*glow(frame,18.)+charge*glow(q.x-267.,45.))*step(frame,0.);
    for(int i=0;i<2;i++) {
      bool lower=i==1;
      vec2 u=p-vec2(320,90.+float(i)*88.);
      float depth=1.+u.y*.0014;
      float x=u.x/depth;
      float slot=floor(x/20.+12.);
      vec2 local=vec2(mod(x,20.)-10.,u.y);
      float advance=lower?24.*sat(ms/142.):ms/200.;
      float lit=racing?step(slot+1.,advance):0.;
      vec3 hue=lower?red:steel;
      float front=advance*20.-240.;
      float beam=racing?glow(x-front,lower?36.:12.):0.;
      if(lower && ms>142.) beam*=glow(ms-142.,100.);
      float deck=panel(vec2(x,u.y-16.),vec2(245,10),6.);
      c+=steel*.08*wire(deck)+hue*(.14+.36*lit)*wire(deck+4.);
      if(slot>=0. && slot<24. && abs(u.y)<36.) {
        float y=local.y;
        if(y>17.) local.y=34.-y+hash(floor(p))*2.;
        float h=14.+3.*sin(slot*5.6+time*.6);
        vec3 file=crystal(local+vec2(0.,h-14.),vec3(5.,h,3.),.53,hue,.09+.68*lit+beam);
        c+=file*(y>17.?.24:1.);
        c+=hue*glow(local.x,6.)*glow(y,23.)*(.05+.21*lit);
      }
      if(racing) c+=hue*(.46*beam*glow(u.y,18.)+wire(u.y)*step(x,front)*.36*glow(x,240.));
      if(racing && advance<24.) c+=flare(vec2(x-front,u.y))*(lower?1.:.27);
    }
    if(locked || action==approved) {
      float reach=charge>0.?268.:mix(-235.,268.,sat(ms/450.));
      if(action==approved) reach=340.;
      c+=steel*wire(segment(q,vec2(-235,0),vec2(reach,0)))*1.6;
      c+=flare(q-vec2(reach,0));
      vec2 wall=q-vec2(268,0);
      c+=charge*red*glow(length(wall),48.)*(.32+mesh*1.8);
      float arc=abs(wall.x)+.3*abs(wall.y)-22.*sin(wall.y*.18+time*9.)-11.*hash(vec2(floor(wall.y*.5),floor(time*24.)));
      c+=red*charge*wire(arc)*1.75*glow(wall.y,67.);
      if(action==blocked && ms>0.) c+=burst(wall,dt,-1.);
      if(action==holding) c+=fire*wire(segment(q,vec2(-235,9),vec2(-235.+503.*ms/800.,9)));
    }
    return c;
  }`;
  const verify = `
  vec3 node(float i) {
    float a=i*2.4+time*.08;
    vec3 q=vec3(cos(a)*292.,sin(a)*108.,92.*sin(i*7.1+time*.17));
    q.xy*=820./(820.-q.z);
    return q;
  }
  vec3 reactor(vec2 p,float tilt,float shut,float power) {
    p.x/=cos(tilt);
    float r=length(p), angle=atan(p.y,p.x);
    float cuts=abs(fract(angle*12./tau+time*.021)-.5);
    float rib=step(.044,cuts);
    float ring=r-45.;
    vec3 c=red*(.32+power)*(.4*glow(ring,10.)+wire(ring-8.)+wire(ring+9.));
    if(abs(ring)<7.) {
      vec3 n=vec3(normalize(p)*ring/7.,sqrt(max(0.,1.-sq(ring/7.))));
      vec3 ray=reflect(vec3(sin(tilt),0.,-cos(tilt)),n);
      float shine=glow(ray.y+.67,.13)+.5*glow(ray.x-.16,.07);
      c=steel*(.025+.42*shine)*(.22+.78*rib)+red*(.16+power)*wire(ring+2.)*rib;
      c+=steel*.22*wire(cuts*50.-2.5);
    }
    c+=red*wire(r-58.)*(.25+.48*step(.6,sin(5.*angle+time*.32)));
    c+=steel*.34*wire(r-32.)*step(.58,sin(52.*angle));
    if(r<34. && r>34.*(1.-shut)) {
      float blade=fract(angle*9./tau+r*.012+shut*.4);
      c=steel*(.03+.19*blade+.36*wire(blade*35.))+red*.68*wire(r-28.);
    }
    return c;
  }
  vec3 scene(vec2 p) {
    bool safe=action==proved;
    float dt=ms-(safe?1020.:1300.);
    float pulse=dt>=0.?exp(-dt*.006):0.;
    vec2 q=p-vec2(320,108);
    if(!safe) q.x+=pulse*hash(vec2(floor(q.y*.26),floor(ms*.04)))*14.;
    vec3 c=vec3(0), last=node(28.);
    for(int i=0;i<29;i++) {
      vec3 a=node(float(i));
      float strength=.45+a.z*.003+pulse;
      c+=red*.15*strength*wire(segment(q,last.xy,a.xy));
      c+=(red+steel*.15)*strength*(2.6*glow(length(q-a.xy),1.55)+.28*glow(length(q-a.xy),6.));
      last=a;
    }
    float x=safe?mix(-218.,0.,sat(ms/1020.)):mix(-218.,218.,sat(ms/1300.));
    float conduit=1.-smoothstep(195.,233.,abs(q.x));
    c+=red*conduit*(.45*wire(abs(q.y)-5.)+.25*glow(q.y,9.)+.56*wire(q.y+2.*sin(q.x*.038+time*3.)));
    for(int i=-1;i<=1;i++) {
      vec2 local=q-vec2(float(i)*218.,0);
      float tilt=float(i)*.53+.16*sin(time*.42);
      float shut=safe && i==0?smoothstep(800.,980.,ms):0.;
      c+=reactor(local,tilt,shut,.36+.78*glow(q.x-x,36.));
      c+=red*glow(length(local),13.)*.54;
      c+=red*.27*wire(length((local-vec2(0,80))*vec2(1,5.))-46.);
    }
    vec2 core=q-vec2(x,0.);
    if(dt<0.) c+=sphere(core,13.)+flare(core)*.6;
    else {
      c+=burst(core,dt,0.);
      if(!safe) {
        float fracture=abs(sin(atan(core.y,core.x)*7.+sin(length(core)*.22)*.28))*length(core);
        c+=red*(.7+2.*pulse)*wire(fracture)*glow(length(core),59.)+flare(core)*(.4+pulse*sq(sin(dt*.016)));
      }
    }
    return c;
  }`;

  const exposure = `
  const int bayer[16]=int[16](0,8,2,10,12,4,14,6,3,11,1,9,15,7,13,5);
  void main() {
    vec2 uv=gl_FragCoord.xy/size;
    vec2 p=vec2(uv.x,1.-uv.y)*vec2(640,260);
    float grain=hash(floor(p));
    float ripple=hash(floor(p*vec2(.09,1.)+vec2(time*.6,0.)))-.5;
    float wet=max(0.,p.y-floorY);
    vec2 film=p;
    if(wet>0.) {
      film.y=floorY-wet*1.32+(grain-.5)*wet*.18;
      film.x+=ripple*(2.+wet*.14);
    }
    vec3 c=scene(film);
    if(wet>0.) c*=exp(-wet*.018)*(.24+.16*grain+.15*ripple);
    if(p.y>147.) {
      float z=1800./(p.y-135.);
      vec2 deck=vec2((p.x-320.)*z*.00078,z*.14);
      vec2 line=abs(fract(deck)-.5)/max(fwidth(deck),vec2(.0001));
      c+=steel*(.003+.022*wire(min(line.x,line.y)))*smoothstep(147.,205.,p.y);
      c+=red*(.056+.027*ripple)*glow(p.y-floorY,17.)*sq(sin(p.x*.016+time*.21));
    }
    vec2 dust=p/30.+vec2(time*.043,time*.15);
    float seed=hash(floor(dust));
    float distanceToDust=length(fract(dust)-vec2(seed,fract(seed*31.)));
    c+=fire*glow(distanceToDust,.019)*sq(seed)*(.32+.24*sin(seed*90.+time));
    c*=1.-.63*dot(uv-.5,uv-.5);
    vec3 hdr=max(c*.71,vec3(0));
    vec3 mapped=(hdr*(2.51*hdr+.03))/(hdr*(2.43*hdr+.59)+.14);
    ivec2 cell=ivec2(gl_FragCoord.xy)&3;
    float dither=(float(bayer[cell.x+4*cell.y])-7.5)/960.;
    color=vec4(vec3(.027,.027,.035)+sqrt(mapped)*.96+dither,1.);
  }`;

  const scenes = {
    voice: [voice, 197], memory: [memory, 229], codemode: [codemode, 222], verify: [verify, 197]
  };
  const modes = ['idle', 'admit', 'reject', 'race', 'blocked', 'holding', 'approved', 'proved', 'bug'];
  const constants = modes.map((name, i) => `const int ${name}=${i};`).join('\n');

  function renderer(canvas, id) {
    const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false });
    if (!gl) return null;
    const [scene, floor] = scenes[id];
    const program = gl.createProgram();
    function attach(type, source) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
      gl.deleteShader(shader);
    }
    attach(gl.VERTEX_SHADER, vertex);
    attach(gl.FRAGMENT_SHADER, `${optics}\n${constants}\nconst float floorY=${floor}.;\n${scene}\n${exposure}`);
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      const logs = gl.getAttachedShaders(program).map(shader => gl.getShaderInfoLog(shader));
      console.warn(id, gl.getProgramInfoLog(program), ...logs);
      gl.deleteProgram(program);
      return null;
    }
    gl.useProgram(program);
    const uniform = name => gl.getUniformLocation(program, name);
    const size = uniform('size'), time = uniform('time'), ms = uniform('ms');
    const action = uniform('action'), flag = uniform('flag');
    return (clock, elapsed, [mode, option]) => {
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.uniform2f(size, canvas.width, canvas.height);
      gl.uniform1f(time, clock / 1000);
      gl.uniform1f(ms, elapsed);
      gl.uniform1i(action, modes.indexOf(mode));
      gl.uniform1i(flag, Number(Boolean(option)));
      gl.drawArrays(gl.TRIANGLES, 0, 3);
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
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 260" fill="#370810" stroke="#ff2a3d" stroke-width="2">${drawings[id]()}</svg>`;
    canvas.style.background = `url("data:image/svg+xml,${encodeURIComponent(svg)}") center / contain no-repeat, radial-gradient(ellipse, #540916, #070709 70%)`;
  }

  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  function stage(id, update) {
    const canvas = document.querySelector(`#${id} canvas`);
    let render, frame, last, state, visible = false;
    let elapsed = 0, duration = 0, clock = 0;
    function draw(now) {
      const delta = last === undefined ? 0 : Math.max(0, now - last);
      last = now;
      clock += delta;
      const animate = render && !motion.matches;
      if (!state || elapsed < duration) {
        elapsed = animate ? Math.min(duration, elapsed + delta) : duration;
        state = update(elapsed);
      }
      render?.(clock, elapsed, state);
      if (animate) frame = requestAnimationFrame(draw);
    }
    function resume() {
      cancelAnimationFrame(frame);
      last = undefined;
      if (!visible || document.hidden) return;
      const scale = Math.min(devicePixelRatio, 1.5);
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
