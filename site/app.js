(() => {
  // 1. Subtle falling blood-ink canvas behind hero
  const canvas = document.getElementById("ink-canvas");
  if (canvas && !window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
    const ctx = canvas.getContext("2d");
    const drops = [];
    const resize = () => {
      canvas.width = canvas.offsetWidth * devicePixelRatio;
      canvas.height = canvas.offsetHeight * devicePixelRatio;
    };
    resize();
    window.addEventListener("resize", resize);
    for (let i = 0; i < 18; i++) {
      drops.push({
        x: Math.random(),
        y: Math.random(),
        v: 0.0005 + Math.random() * 0.0011,
        r: 1.4 + Math.random() * 2.2,
        len: 26 + Math.random() * 54,
        alpha: 0.08 + Math.random() * 0.16,
      });
    }
    const tick = () => {
      const w = canvas.width;
      const h = canvas.height;
      ctx.clearRect(0, 0, w, h);
      for (const d of drops) {
        d.y += d.v;
        if (d.y > 1.15) {
          d.y = -0.1;
          d.x = Math.random();
        }
        const px = d.x * w;
        const py = d.y * h;
        const grad = ctx.createLinearGradient(px, py - d.len * devicePixelRatio, px, py);
        grad.addColorStop(0, "rgba(220,31,58,0)");
        grad.addColorStop(1, `rgba(220,31,58,${d.alpha})`);
        ctx.strokeStyle = grad;
        ctx.lineWidth = d.r * devicePixelRatio;
        ctx.beginPath();
        ctx.moveTo(px, py - d.len * devicePixelRatio);
        ctx.lineTo(px, py);
        ctx.stroke();
        ctx.fillStyle = `rgba(244,71,95,${d.alpha * 1.4})`;
        ctx.beginPath();
        ctx.arc(px, py, d.r * 0.85 * devicePixelRatio, 0, Math.PI * 2);
        ctx.fill();
      }
      requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  }

  // 2. Install command switcher + copy
  const installCommands = {
    terminal: "git clone https://github.com/rchasman/blood-fall && cd blood-fall && ./scripts/install.sh && open ~/Applications/BloodFall.app",
    agent: "Clone https://github.com/rchasman/blood-fall, run ./scripts/install.sh, and verify with blood-fall bench --live.",
    mcp: '{"mcpServers":{"blood-fall":{"command":"blood-fall","args":["mcp"]}}}',
  };
  const installCode = document.getElementById("install-code");
  const copyBtn = document.getElementById("install-copy");
  const copyLabel = document.getElementById("copy-label");
  document.querySelectorAll("[data-install]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-install]").forEach((b) => b.setAttribute("aria-selected", String(b === btn)));
      installCode.textContent = installCommands[btn.dataset.install];
      copyLabel.textContent = "copy";
    });
  });
  copyBtn.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(installCode.textContent);
      copyLabel.textContent = "copied";
      setTimeout(() => { copyLabel.textContent = "copy"; }, 1400);
    } catch {
      copyLabel.textContent = "select";
    }
  });

  // 3. Benchmarks switcher (real measured numbers vs published competitor benchmarks)
  const benchmarks = {
    desktop: {
      caption: 'measured on Apple M5 Max against published latencies from <code>walidboulanouar/freefall</code>, <code>PycKamil/skyfall</code>, <code>owainlewis/skyfall</code>, and OpenAI Skydive. <span>lower is faster.</span>',
      rows: [
        { name: "Instant local command (open app / scroll)", ratio: "23x faster", bfLabel: "blood-fall", bfVal: "< 1 ms", bfPct: 4, otherLabel: "Freefall", otherVal: "23 ms", otherPct: 100 },
        { name: "Warm visual click vs owainlewis/skyfall", ratio: "4.5x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 22, otherLabel: "owainlewis", otherVal: "1,820 ms", otherPct: 100 },
        { name: "Warm pixel click vs Freefall (with safety gate)", ratio: "4.1x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 24, otherLabel: "Freefall", otherVal: "1,678 ms", otherPct: 100 },
        { name: "Warm AX element turn vs Freefall", ratio: "3.2x faster", bfLabel: "blood-fall", bfVal: "389 ms", bfPct: 31, otherLabel: "Freefall", otherVal: "1,232 ms", otherPct: 100 },
        { name: "Uncached vision click vs PycKamil/skyfall (M5 Pro)", ratio: "2.1x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 47, otherLabel: "PycKamil", otherVal: "864 ms", otherPct: 100 },
        { name: "Visual reaction turn vs OpenAI Skydive", ratio: "1.24x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 80, otherLabel: "Skydive", otherVal: "504 ms", otherPct: 100 },
      ],
    },
    core: {
      caption: 'pure Blood 0.0.19 <code>blood bench -O3</code> micro-benchmarks on Apple M5 Max (peak RSS 1.9 MiB). <span>nanoseconds per iteration.</span>',
      rows: [
        { name: "SIMD 16x9 screen tile diff (0 heap allocs)", ratio: "34.2 GB/s", bfLabel: "blood-fall", bfVal: "29.9 ns", bfPct: 14, otherLabel: "p95", otherVal: "30.8 ns", otherPct: 15 },
        { name: "UTF-8 split SSE byte parser", ratio: "520.9 MB/s", bfLabel: "blood-fall", bfVal: "94.1 ns", bfPct: 43, otherLabel: "p95", otherVal: "99.7 ns", otherPct: 45 },
        { name: "Micro-DSL incremental line parser", ratio: "274.3 MB/s", bfLabel: "blood-fall", bfVal: "134.9 ns", bfPct: 61, otherLabel: "p95", otherVal: "174.8 ns", otherPct: 79 },
        { name: "ReflexEngine instant command match", ratio: "5.1M ops/s", bfLabel: "blood-fall", bfVal: "194.3 ns", bfPct: 88, otherLabel: "p95", otherVal: "204.3 ns", otherPct: 92 },
        { name: "SafetyGuardian policy classify", ratio: "4.5M ops/s", bfLabel: "blood-fall", bfVal: "219.9 ns", bfPct: 97, otherLabel: "p95", otherVal: "226.1 ns", otherPct: 100 },
      ],
    },
    size: {
      caption: 'compiled Apple Silicon release artifact sizes with <code>--opt 3 --lto thin</code>. <span>no python venv, no electron, no 3 GB local runtime required.</span>',
      rows: [
        { name: "macOS app bundle vs OpenAI Skydive", ratio: "36x smaller", bfLabel: "BloodFall.app", bfVal: "1.2 MB", bfPct: 3, otherLabel: "Skydive.app", otherVal: "43.0 MB", otherPct: 100 },
        { name: "CLI binary size (standalone)", ratio: "1.0 MB", bfLabel: "blood-fall", bfVal: "1.0 MB", bfPct: 6, otherLabel: "DeskDive", otherVal: "~17 MB", otherPct: 100 },
        { name: "Runtime RAM footprint vs PycKamil/skyfall", ratio: "640x lighter core", bfLabel: "blood-fall", bfVal: "1.9 MiB", bfPct: 2, otherLabel: "PycKamil", otherVal: "1,231 MiB", otherPct: 100 },
      ],
    },
  };
  const benchList = document.getElementById("bench-list");
  const benchCaption = document.getElementById("bench-caption");
  const renderBench = (key) => {
    const group = benchmarks[key];
    benchCaption.innerHTML = group.caption;
    benchList.innerHTML = group.rows.map((r) => `
      <div class="bf-bench-row">
        <div class="bf-bench-head">
          <span class="bf-bench-name">${r.name}</span>
          <span class="bf-bench-ratio">${r.ratio}</span>
        </div>
        <div class="bf-bar-track">
          <div class="bf-bar-line">
            <span class="bf-bar-label">${r.bfLabel}</span>
            <div class="bf-bar-fill-wrap"><div class="bf-bar-fill is-bf" style="width:${r.bfPct}%"></div></div>
            <span class="bf-bar-val">${r.bfVal}</span>
          </div>
          <div class="bf-bar-line">
            <span class="bf-bar-label">${r.otherLabel}</span>
            <div class="bf-bar-fill-wrap"><div class="bf-bar-fill is-other" style="width:${r.otherPct}%"></div></div>
            <span class="bf-bar-val is-other">${r.otherVal}</span>
          </div>
        </div>
      </div>
    `).join("");
  };
  renderBench("desktop");
  document.querySelectorAll("[data-bench]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-bench]").forEach((b) => b.setAttribute("aria-selected", String(b === btn)));
      renderBench(btn.dataset.bench);
    });
  });

  // 4. Interactive Skydive-simple UX + Micro-DSL streaming demo
  const scenarios = {
    github: {
      prompt: "open github",
      ms: "Reflex 0.2ms",
      app: "Safari",
      url: "https://github.com",
      cursor: { x: 40, y: 44 },
      hitBtn: null,
      ring: false,
      callout: "",
      status: "opened https://github.com locally without calling any model.",
      lines: [
        { cmd: 'url "https://github.com"', tag: "reflex · 0.2ms" },
        { cmd: "done", tag: "0 network tokens" },
      ],
    },
    circle: {
      prompt: "where is the export button?",
      ms: "AX 16ms | TTFT 389ms",
      app: "Safari",
      url: "https://blood-lang.org",
      cursor: { x: 84, y: 44 },
      hitBtn: "btn-export",
      ring: true,
      callout: "Export (#7)",
      status: "circled Export directly on your screen. zero clicks injected.",
      lines: [
        { cmd: 'annot circle #7 "Export"', tag: "streamed line 1 · 405ms" },
        { cmd: 'say "Top-right toolbar, next to Share."', tag: "overlay caption" },
        { cmd: "done", tag: "read-only" },
      ],
    },
    this: {
      prompt: "click this",
      ms: "AX 4ms | Exec 1ms",
      app: "Safari",
      url: "https://blood-lang.org",
      cursor: { x: 70, y: 44 },
      hitBtn: "btn-share",
      ring: false,
      callout: "",
      status: "resolved element under your pointer (@cursor -> Share #6) and pressed via AX.",
      lines: [
        { cmd: "click @cursor", tag: "hit-test #6 Share · 4ms" },
        { cmd: "done", tag: "0px error" },
      ],
    },
    menu: {
      prompt: "export as pdf",
      ms: "Reflex 6ms",
      app: "Safari",
      url: "https://blood-lang.org",
      cursor: { x: 84, y: 44 },
      hitBtn: "btn-export",
      ring: false,
      callout: "",
      status: 'invoked File -> "Export as PDF" directly via Accessibility without opening menus.',
      lines: [
        { cmd: 'menu "Export as PDF"', tag: "AXPress menu · 6ms" },
        { cmd: "done", tag: "pointer untouched" },
      ],
    },
  };
  const pillText = document.getElementById("pill-text");
  const pillMs = document.getElementById("pill-ms");
  const mockUrl = document.getElementById("mock-url");
  const mockStatus = document.getElementById("mock-status");
  const mockCursor = document.getElementById("mock-cursor");
  const mockRing = document.getElementById("mock-ring");
  const mockCallout = document.getElementById("mock-callout");
  const dslStream = document.getElementById("dsl-stream");
  const runScenario = (key) => {
    const s = scenarios[key];
    pillText.textContent = s.prompt;
    pillMs.textContent = s.ms;
    mockUrl.textContent = s.url;
    mockStatus.textContent = s.status;
    mockCursor.style.left = s.cursor.x + "%";
    mockCursor.style.top = s.cursor.y + "%";
    document.querySelectorAll(".bf-fake-btn").forEach((b) => b.classList.toggle("is-hit", b.id === s.hitBtn));
    mockRing.classList.toggle("is-on", s.ring);
    mockCallout.classList.toggle("is-on", Boolean(s.callout));
    if (s.callout) mockCallout.textContent = s.callout;
    dslStream.innerHTML = s.lines.map((l) =>
      `<div class="bf-dsl-line"><code>${l.cmd}</code><span class="bf-dsl-tag">${l.tag}</span></div>`
    ).join("");
  };
  runScenario("github");
  document.querySelectorAll("[data-scenario]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-scenario]").forEach((b) => b.dataset.active = String(b === btn));
      runScenario(btn.dataset.scenario);
    });
  });

  // 5. Typed effects switcher
  const effectViews = {
    readonly: {
      caption: "read-only paths literally omit <code>Input</code>. calling <code>Input.perform</code> here is a compile error.",
      html: `
        <span class="source-row"><code class="source-text"><span class="tk-k">pub fn</span> <span class="tk-f">run_readonly</span>(prompt: <span class="tk-t">str</span>, mode: <span class="tk-t">Mode</span>, config: <span class="tk-t">AgentConfig</span>) -&gt; <span class="tk-t">RunResult</span></code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-k">needs</span> { <mark>Desktop, Model, Clock, Ui</mark> }</code><i class="source-note">no Input service anywhere in the row</i></span>
        <span class="source-row"><code class="source-text">{</code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-c">// Desktop is read-only. Guide draws annotations via Ui; it can never click or type.</span></code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-f">execute_readonly_action</span>(action, snapshot, frame, mode)</code></span>
        <span class="source-row"><code class="source-text">}</code></span>
      `,
    },
    live: {
      caption: "only <code>pkg/core/src/gate.blood</code> invokes <code>Input.perform</code>, and only after consuming a linear <code>Approval</code>.",
      html: `
        <span class="source-row"><code class="source-text"><span class="tk-k">pub fn</span> <span class="tk-f">execute_gated_action</span>(<span class="tk-k">move</span> action: <span class="tk-t">Action</span>, ...) -&gt; <span class="tk-t">ExecOutcome</span></code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-k">needs</span> { Desktop, <mark>Input, Confirm</mark>, Clock, Ui }</code><i class="source-note">single choke point in workspace</i></span>
        <span class="source-row"><code class="source-text">{</code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-k">let</span> live_ctx = Desktop.<span class="tk-f">focused_context</span>()</code><i class="source-note">live terminal &amp; password check</i></span>
        <span class="source-row"><code class="source-text">    <span class="tk-k">let</span> approval = <span class="tk-f">mint_confirmed_approval</span>(<span class="tk-k">move</span> action, fp, nonce, epoch, asked, receipt)?</code></span>
        <span class="source-row"><code class="source-text">    Input.<span class="tk-f">perform</span>(<span class="tk-k">move</span> approval, refreshed_fp, x, y, x2, y2, handle, bg_only)?</code></span>
        <span class="source-row"><code class="source-text">}</code></span>
      `,
    },
    manifest: {
      caption: "the entire core package declares empty capabilities in <code>pkg/core/package.blood</code>.",
      html: `
        <span class="source-row"><code class="source-text"><span class="tk-t">Package</span> {</code></span>
        <span class="source-row"><code class="source-text">    name: <span class="tk-s">"fall_core"</span></code></span>
        <span class="source-row"><code class="source-text">    <mark>caps: []</mark></code><i class="source-note">zero Fs, Net, Env, Process, or FFI</i></span>
        <span class="source-row"><code class="source-text">}</code></span>
      `,
    },
  };
  const effCaption = document.getElementById("eff-caption");
  const effCode = document.getElementById("eff-code");
  const renderEffect = (key) => {
    effCaption.innerHTML = effectViews[key].caption;
    effCode.innerHTML = effectViews[key].html;
  };
  renderEffect("readonly");
  document.querySelectorAll("[data-eff]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-eff]").forEach((b) => b.setAttribute("aria-selected", String(b === btn)));
      renderEffect(btn.dataset.eff);
    });
  });

  // 6. Linear Approval interactive simulator
  const approvalCases = {
    fast: {
      status: "receipt arrived at +120 ms (below 500 ms guard)",
      badge: "fail ApprovalError.Denied",
      ok: false,
      highlight: "fast",
    },
    moved: {
      status: "live target fingerprint changed during confirmation",
      badge: "fail ApprovalError.Stale (token consumed)",
      ok: false,
      highlight: "fp",
    },
    esc: {
      status: "user tapped Esc twice; input epoch bumped 4 -> 5",
      badge: "fail ApprovalError.Stale (token consumed)",
      ok: false,
      highlight: "epoch",
    },
    valid: {
      status: "physical Ctrl+Opt+Return at +650 ms, live focus & epoch match",
      badge: "Permit { action, epoch: 4 } -> executed",
      ok: true,
      highlight: "ok",
    },
  };
  const appStatus = document.getElementById("approval-status");
  const appCode = document.getElementById("approval-code");
  const renderApproval = (key) => {
    const c = approvalCases[key];
    appStatus.innerHTML = `<span>${c.status}</span><span class="bf-verdict-badge ${c.ok ? "is-ok" : "is-err"}">${c.badge}</span>`;
    const m = (id, text, note) => c.highlight === id
      ? `<mark>${text}</mark><i class="source-note" data-tone="${c.ok ? "" : "warn"}">${note}</i>`
      : text;
    appCode.innerHTML = `
      <span class="source-row"><code class="source-text"><span class="tk-k">pub linear struct</span> <span class="tk-t">Approval</span> { <span class="tk-k">priv</span> action: <span class="tk-t">Action</span>, <span class="tk-k">priv</span> target_fingerprint: <span class="tk-t">str</span>, <span class="tk-k">priv</span> epoch: <span class="tk-t">u64</span>, ... }</code></span>
      <span class="source-row"><code class="source-text"></code></span>
      <span class="source-row"><code class="source-text">${m("fast", "if receipt.decided_ms &lt; asked_ms + 500 { fail .Denied }", "blocks accidental keypress")}</code></span>
      <span class="source-row"><code class="source-text"><span class="tk-k">let</span> <span class="tk-t">Approval</span> { action, digest, target_fingerprint, epoch, expires_ms, .. } = a</code><i class="source-note">consumed once</i></span>
      <span class="source-row"><code class="source-text">${m("epoch", "if epoch != live_epoch { fail .Stale }", "aborted by Esc x2 or takeover")}</code></span>
      <span class="source-row"><code class="source-text">${m("fp", "if live_fingerprint != target_fingerprint { fail .Stale }", "UI shifted during prompt")}</code></span>
      <span class="source-row"><code class="source-text">${m("ok", "Permit { action, epoch }", "dispatched to Input.Live")}</code></span>
    `;
  };
  renderApproval("fast");
  document.querySelectorAll("[data-case]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-case]").forEach((b) => b.dataset.active = String(b === btn));
      renderApproval(btn.dataset.case);
    });
  });

  // 7. Interactive 16x9 NEON SIMD Tile Grid
  const grid = document.getElementById("simd-grid");
  const countEl = document.getElementById("simd-count");
  const vecsEl = document.getElementById("simd-vecs");
  const maskEl = document.getElementById("simd-mask");
  const tiles = new Uint8Array(144);
  tiles[36] = 1;
  tiles[52] = 1;
  let dragging = false;
  let paintVal = 1;

  const updateSimd = () => {
    let total = 0;
    let activeVecs = 0;
    let firstMask = 0;
    for (let v = 0; v < 9; v++) {
      let mask = 0;
      for (let lane = 0; lane < 16; lane++) {
        if (tiles[v * 16 + lane]) {
          total++;
          mask |= (1 << lane);
        }
      }
      if (mask !== 0) {
        activeVecs++;
        if (firstMask === 0) firstMask = mask;
      }
    }
    countEl.textContent = String(total);
    vecsEl.textContent = String(activeVecs);
    maskEl.textContent = "0x" + firstMask.toString(16).padStart(4, "0").toUpperCase();
  };

  for (let i = 0; i < 144; i++) {
    const cell = document.createElement("div");
    cell.className = "bf-tile" + (tiles[i] ? " is-dirty" : "");
    cell.addEventListener("pointerdown", (e) => {
      e.preventDefault();
      dragging = true;
      paintVal = tiles[i] ? 0 : 1;
      tiles[i] = paintVal;
      cell.classList.toggle("is-dirty", Boolean(paintVal));
      updateSimd();
    });
    cell.addEventListener("pointerenter", () => {
      if (!dragging) return;
      tiles[i] = paintVal;
      cell.classList.toggle("is-dirty", Boolean(paintVal));
      updateSimd();
    });
    grid.appendChild(cell);
  }
  window.addEventListener("pointerup", () => { dragging = false; });
  document.getElementById("simd-reset").addEventListener("click", () => {
    tiles.fill(0);
    grid.querySelectorAll(".bf-tile").forEach((c) => c.classList.remove("is-dirty"));
    updateSimd();
  });
  updateSimd();
})();
