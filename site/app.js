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
    for (let i = 0; i < 16; i++) {
      drops.push({
        x: Math.random(),
        y: Math.random(),
        v: 0.0005 + Math.random() * 0.001,
        r: 1.4 + Math.random() * 2.0,
        len: 26 + Math.random() * 52,
        alpha: 0.08 + Math.random() * 0.14,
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

  // 3. Benchmarks switcher (measured numbers vs published competitor benchmarks)
  const benchmarks = {
    desktop: {
      caption: 'measured on Apple M5 Max against published latencies from <code>walidboulanouar/freefall</code>, <code>PycKamil/skyfall</code>, <code>owainlewis/skyfall</code>, and OpenAI Skydive. <span>lower is faster.</span>',
      cite: "sources: walidboulanouar/freefall README (M1 Pro push-to-talk medians), pratikgx/local-ai-field-notes (PycKamil/skyfall v0.2.7 on M5 Pro; cached local click is 278 ms on 2B Gemma 4), owainlewis/skyfall README (Codex Terra warm), CMU FlashCUA Aim Trainer (OpenAI Skydive 504 ms avg). blood-fall measured live on M5 Max with deepseek-v4.1-flash-1214-ultrafast.",
      rows: [
        { name: "Instant local command (open app / scroll)", ratio: "23x faster", bfLabel: "blood-fall", bfVal: "< 1 ms", bfPct: 4, otherLabel: "Freefall", otherVal: "23 ms", otherPct: 100 },
        { name: "Warm visual step vs owainlewis/skyfall", ratio: "4.5x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 22, otherLabel: "owainlewis", otherVal: "1,820 ms", otherPct: 100 },
        { name: "Warm pixel click vs Freefall (with safety gate)", ratio: "4.1x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 24, otherLabel: "Freefall", otherVal: "1,678 ms", otherPct: 100 },
        { name: "Warm AX element turn vs Freefall", ratio: "3.2x faster", bfLabel: "blood-fall", bfVal: "389 ms", bfPct: 31, otherLabel: "Freefall", otherVal: "1,232 ms", otherPct: 100 },
        { name: "Uncached vision click vs PycKamil/skyfall", ratio: "2.1x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 47, otherLabel: "PycKamil", otherVal: "864 ms", otherPct: 100 },
        { name: "Visual reaction turn vs OpenAI Skydive", ratio: "1.24x faster", bfLabel: "blood-fall", bfVal: "405 ms", bfPct: 80, otherLabel: "Skydive", otherVal: "504 ms", otherPct: 100 },
      ],
    },
    size: {
      caption: 'compiled Apple Silicon release artifacts with <code>--opt 3 --lto thin</code>. <span>no python venv, no electron, no mandatory 3.2 GB local runtime.</span>',
      cite: "sources: local Skydive.app inspection (43 MB), DeskDive README (~17 MB native Rust), PycKamil/skyfall M5 Pro field notes (1,231 MiB peak footprint with Gemma 4 E2B).",
      rows: [
        { name: "macOS app bundle vs OpenAI Skydive", ratio: "36x smaller", bfLabel: "BloodFall.app", bfVal: "1.2 MB", bfPct: 3, otherLabel: "Skydive.app", otherVal: "43.0 MB", otherPct: 100 },
        { name: "Standalone CLI binary vs DeskDive", ratio: "17x smaller", bfLabel: "blood-fall", bfVal: "1.0 MB", bfPct: 6, otherLabel: "DeskDive", otherVal: "~17 MB", otherPct: 100 },
        { name: "Core runtime memory vs PycKamil/skyfall", ratio: "1.9 MiB RSS", bfLabel: "blood-fall", bfVal: "1.9 MiB", bfPct: 2, otherLabel: "PycKamil", otherVal: "1,231 MiB", otherPct: 100 },
      ],
    },
    core: {
      caption: 'pure Blood 0.0.19 <code>blood bench -O3</code> micro-benchmarks on Apple M5 Max (peak RSS 1.9 MiB). <span>median vs p95 in nanoseconds.</span>',
      cite: "reproduce locally with `blood bench` inside the repository. count_changed_tiles_simd enforces 0 heap allocations via @budget(max_heap_allocs: 0).",
      rows: [
        { name: "SIMD 16x9 screen tile diff (0 heap allocs)", ratio: "34.2 GB/s", bfLabel: "median", bfVal: "29.9 ns", bfPct: 14, otherLabel: "p95", otherVal: "30.8 ns", otherPct: 15 },
        { name: "UTF-8 split SSE byte parser", ratio: "520.9 MB/s", bfLabel: "median", bfVal: "94.1 ns", bfPct: 43, otherLabel: "p95", otherVal: "99.7 ns", otherPct: 45 },
        { name: "Micro-DSL incremental line parser", ratio: "274.3 MB/s", bfLabel: "median", bfVal: "134.9 ns", bfPct: 61, otherLabel: "p95", otherVal: "174.8 ns", otherPct: 79 },
        { name: "ReflexEngine instant command match", ratio: "5.1M ops/s", bfLabel: "median", bfVal: "194.3 ns", bfPct: 88, otherLabel: "p95", otherVal: "204.3 ns", otherPct: 92 },
        { name: "SafetyGuardian policy classify", ratio: "4.5M ops/s", bfLabel: "median", bfVal: "219.9 ns", bfPct: 97, otherLabel: "p95", otherVal: "226.1 ns", otherPct: 100 },
      ],
    },
  };
  const benchList = document.getElementById("bench-list");
  const benchCaption = document.getElementById("bench-caption");
  const benchCite = document.getElementById("bench-cite");
  const renderBench = (key) => {
    const group = benchmarks[key];
    benchCaption.innerHTML = group.caption;
    benchCite.textContent = group.cite;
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

  // 4. Interactive single-pill UX + Micro-DSL demo
  const scenarios = {
    github: {
      prompt: "open github",
      ms: "Reflex <1ms",
      url: "https://github.com",
      cursor: { x: 40, y: 44 },
      hitBtn: null,
      ring: false,
      callout: "",
      status: "opened https://github.com locally without calling any model.",
      lines: [
        { cmd: 'url "https://github.com"', tag: "local reflex · <1ms" },
        { cmd: "done", tag: "0 network tokens" },
      ],
    },
    circle: {
      prompt: "where is the export button?",
      ms: "AX 16ms | TTFT 389ms",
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

  // 5. Combined Compiler-Proved Safety band (Linear Approval + Typed Effects + Zero-Cap Core)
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
  const approvalPanel = document.getElementById("safety-approval-panel");
  const appStatus = document.getElementById("approval-status");
  const safetyCaption = document.getElementById("safety-caption");
  const safetyCode = document.getElementById("safety-code");
  let activeApprovalCase = "fast";

  const renderApprovalCode = (key) => {
    activeApprovalCase = key;
    const c = approvalCases[key];
    appStatus.innerHTML = `<span>${c.status}</span><span class="bf-verdict-badge ${c.ok ? "is-ok" : "is-err"}">${c.badge}</span>`;
    const m = (id, text, note) => c.highlight === id
      ? `<mark>${text}</mark><i class="source-note" data-tone="${c.ok ? "" : "warn"}">${note}</i>`
      : text;
    safetyCode.innerHTML = `
      <span class="source-row"><code class="source-text"><span class="tk-k">pub linear struct</span> <span class="tk-t">Approval</span> { <span class="tk-k">priv</span> action: <span class="tk-t">Action</span>, <span class="tk-k">priv</span> target_fingerprint: <span class="tk-t">str</span>, <span class="tk-k">priv</span> epoch: <span class="tk-t">u64</span>, ... }</code></span>
      <span class="source-row"><code class="source-text"></code></span>
      <span class="source-row"><code class="source-text">${m("fast", "if receipt.decided_ms &lt; asked_ms + 500 { fail .Denied }", "blocks accidental keypress")}</code></span>
      <span class="source-row"><code class="source-text"><span class="tk-k">let</span> <span class="tk-t">Approval</span> { action, digest, target_fingerprint, epoch, expires_ms, .. } = a</code><i class="source-note">consumed once</i></span>
      <span class="source-row"><code class="source-text">${m("epoch", "if epoch != live_epoch { fail .Stale }", "aborted by Esc x2 or mouse takeover")}</code></span>
      <span class="source-row"><code class="source-text">${m("fp", "if live_fingerprint != target_fingerprint { fail .Stale }", "UI shifted during prompt")}</code></span>
      <span class="source-row"><code class="source-text">${m("ok", "Permit { action, epoch }", "dispatched to Input.Live")}</code></span>
    `;
  };

  const renderSafetyTab = (tab) => {
    if (tab === "approval") {
      approvalPanel.hidden = false;
      safetyCaption.hidden = true;
      renderApprovalCode(activeApprovalCase);
    } else if (tab === "effects") {
      approvalPanel.hidden = true;
      safetyCaption.hidden = false;
      safetyCaption.innerHTML = "read-only CLI and MCP runs literally omit <code>Input</code> from <code>needs</code>. calling <code>Input.perform</code> here fails at compile time.";
      safetyCode.innerHTML = `
        <span class="source-row"><code class="source-text"><span class="tk-k">pub fn</span> <span class="tk-f">run_readonly</span>(prompt: <span class="tk-t">str</span>, mode: <span class="tk-t">Mode</span>, config: <span class="tk-t">AgentConfig</span>) -&gt; <span class="tk-t">RunResult</span></code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-k">needs</span> { <mark>Desktop, Model, Clock, Ui</mark> }</code><i class="source-note">no Input service anywhere in the row</i></span>
        <span class="source-row"><code class="source-text">{</code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-c">// Desktop is read-only. Guide draws via Ui; it can never click or type.</span></code></span>
        <span class="source-row"><code class="source-text">    <span class="tk-f">execute_readonly_action</span>(action, snapshot, frame, mode)</code></span>
        <span class="source-row"><code class="source-text">}</code></span>
      `;
    } else {
      approvalPanel.hidden = true;
      safetyCaption.hidden = false;
      safetyCaption.innerHTML = "the entire core package declares empty ambient capabilities in <code>pkg/core/package.blood</code>; all macOS FFI stays private inside <code>pkg/macos</code>.";
      safetyCode.innerHTML = `
        <span class="source-row"><code class="source-text"><span class="tk-t">Package</span> {</code></span>
        <span class="source-row"><code class="source-text">    name: <span class="tk-s">"fall_core"</span></code></span>
        <span class="source-row"><code class="source-text">    <mark>caps: []</mark></code><i class="source-note">zero Fs, Net, Env, Process, or FFI</i></span>
        <span class="source-row"><code class="source-text">}</code></span>
      `;
    }
  };

  renderSafetyTab("approval");
  document.querySelectorAll("[data-safety]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-safety]").forEach((b) => b.setAttribute("aria-selected", String(b === btn)));
      renderSafetyTab(btn.dataset.safety);
    });
  });
  document.querySelectorAll("[data-case]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-case]").forEach((b) => b.dataset.active = String(b === btn));
      renderApprovalCode(btn.dataset.case);
    });
  });
})();
