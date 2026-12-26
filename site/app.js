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

  const benchmarks = {
    desktop: {
      caption: 'Apple M5 Max, macOS 27.3. <span>Low and high times for each operation.</span>',
      cite: "For a 768 px image, local vision took 302 ms to the first token and 451 ms for the full turn. A new window required 230 ms of ANE prefill. Warm Gemma load: 5.88 s.",
      labels: ["low", "high"],
      unit: "ms",
      rows: [
        { name: "Key delivery to macOS", ratio: "no model", values: [5, 19] },
        { name: "Gemma 4 E2B: warm AX scoring", ratio: "local", values: [41, 53] },
        { name: "Whisper Large v3 Turbo: warm transcription", ratio: "local", values: [130, 162] },
        { name: "oMLX text: first token", ratio: "local", values: [79, 174] },
        { name: "oMLX text: full turn", ratio: "local", values: [127, 234] },
        { name: "GPT-6 Luna Fast: full warm turn", ratio: "cloud", values: [500, 730] },
      ],
    },
    size: {
      caption: 'Apple Silicon build with <code>--opt 3 --lto thin</code>. <span>Model weights and oMLX are separate.</span>',
      cite: "The full app includes four signed libraries in Contents/Frameworks: LiteRT LM, Apple CoreAI dispatch, ONNX Runtime and the sherpa-onnx C API.",
      labels: ["CLI", "base app", "full app"],
      unit: "MB",
      rows: [
        { name: "Standalone CLI and BloodFall.app builds", ratio: "on disk", values: [1.7, 2, 70], prefixes: ["", "~", ""] },
      ],
    },
    core: {
      caption: 'Blood 0.0.23, <code>blood bench</code> at -O3 on Apple M5 Max. <span>Median and 95th percentile.</span>',
      cite: "Resident memory: 1.9 MiB for the tile difference and Micro-DSL benchmarks, 1.8 MiB for the other three.",
      labels: ["median", "p95"],
      unit: "ns",
      rows: [
        { name: "16x9 NEON tile difference (0 heap allocations)", ratio: "9,836.7 MB/s", values: [104.1, 111.6] },
        { name: "Micro-DSL line parser", ratio: "323.6 MB/s", values: [114.3, 126.3] },
        { name: "SSE parser with split UTF-8", ratio: "363.3 MB/s", values: [134.9, 153.8] },
        { name: "Safety policy classification", ratio: "1.8 MiB RSS", values: [200.4, 227.5] },
        { name: "Reflex command match", ratio: "1.8 MiB RSS", values: [274.3, 290.3] },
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
    const max = Math.max(...group.rows.flatMap((row) => row.values));
    benchList.innerHTML = group.rows.map((r) => `
      <div class="bf-bench-row">
        <div class="bf-bench-head">
          <span class="bf-bench-name">${r.name}</span>
          <span class="bf-bench-ratio">${r.ratio}</span>
        </div>
        <div class="bf-bar-track">
          ${r.values.map((value, i) => `
            <div class="bf-bar-line">
              <span class="bf-bar-label">${group.labels[i]}</span>
              <div class="bf-bar-fill-wrap"><div class="bf-bar-fill ${i ? "is-other" : "is-bf"}" style="width:${100 * value / max}%"></div></div>
              <span class="bf-bar-val ${i ? "is-other" : ""}">${r.prefixes?.[i] ?? ""}${value} ${group.unit}</span>
            </div>
          `).join("")}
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
    menu: {
      prompt: "export as pdf",
      ms: "Tier 0",
      url: "https://blood-lang.org",
      cursor: { x: 52, y: 64 },
      hitBtn: null,
      ring: false,
      callout: "",
      status: "File > Export as PDF. Choose where to save the file.",
      lines: [
        { cmd: 'menu "Export as PDF"', tag: "local menu match" },
        { cmd: "done", tag: "no model call" },
      ],
    },
    this: {
      prompt: "click this",
      ms: "Tier 0",
      url: "https://blood-lang.org",
      cursor: { x: 70, y: 44 },
      hitBtn: "btn-share",
      ring: false,
      callout: "",
      status: "Your pointer is over Share. The share sheet is open.",
      lines: [
        { cmd: "click @cursor", tag: "Share (#6) under pointer" },
        { cmd: "done", tag: "AXPress" },
      ],
    },
    share: {
      prompt: "send this to someone",
      ms: "Tier 1",
      url: "https://blood-lang.org",
      cursor: { x: 70, y: 44 },
      hitBtn: "btn-share",
      ring: false,
      callout: "",
      status: "Choose a recipient in the share sheet. Nothing has been sent.",
      lines: [
        { cmd: "click #6", tag: "Gemma AX match: Share" },
        { cmd: "done", tag: "share sheet open" },
      ],
    },
    circle: {
      prompt: "where is Export?",
      ms: "Guide",
      url: "https://blood-lang.org",
      cursor: { x: 84, y: 44 },
      hitBtn: null,
      ring: true,
      callout: "Export (#7)",
      status: "Export is next to Share in the toolbar.",
      lines: [
        { cmd: 'annot circle #7 "Export"', tag: "Guide overlay" },
        { cmd: "done", tag: "read-only" },
      ],
    },
    game: {
      prompt: "Open 2048",
      ms: "Tier 2",
      url: "https://play2048.co/",
      cursor: { x: 52, y: 64 },
      hitBtn: null,
      ring: false,
      callout: "",
      status: "Use the arrow keys to play 2048.",
      lines: [
        { cmd: 'url "https://play2048.co/"', tag: "oMLX text response" },
        { cmd: "done", tag: "234 ms full model turn" },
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
  runScenario("menu");
  document.querySelectorAll("[data-scenario]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-scenario]").forEach((b) => b.dataset.active = String(b === btn));
      runScenario(btn.dataset.scenario);
    });
  });

  const approvalCases = {
    fast: {
      status: "Tab at 120 ms, before the 500 ms minimum.",
      badge: "fail ApprovalError.Denied",
      ok: false,
      highlight: "fast",
    },
    moved: {
      status: "The window moved. The target fingerprint changed.",
      badge: "fail ApprovalError.Stale (token consumed)",
      ok: false,
      highlight: "fp",
    },
    esc: {
      status: "You pressed Esc twice. The input epoch changed.",
      badge: "fail ApprovalError.Stale (token consumed)",
      ok: false,
      highlight: "epoch",
    },
    valid: {
      status: "Physical Tab at 650 ms. Target and input epoch match.",
      badge: "Return permitted",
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
      <span class="source-row"><code class="source-text"><span class="tk-k">const</span> APPROVAL_MIN_DELAY_MS: <span class="tk-t">u64</span> = 500</code><i class="source-note">approval.blood excerpts</i></span>
      <span class="source-row"><code class="source-text">${m("fast", "if receipt.decided_ms &lt; asked_ms + APPROVAL_MIN_DELAY_MS {", "early Tab")}</code></span>
      <span class="source-row"><code class="source-text">    fail .Denied</code></span>
      <span class="source-row"><code class="source-text">}</code></span>
      <span class="source-row"><code class="source-text"></code></span>
      <span class="source-row"><code class="source-text"><span class="tk-k">let</span> <span class="tk-t">Approval</span> { action, digest, target_fingerprint, nonce: _, epoch, expires_ms } = a</code><i class="source-note">single use</i></span>
      <span class="source-row"><code class="source-text">if now_ms &gt; expires_ms { fail .Stale }</code></span>
      <span class="source-row"><code class="source-text">${m("epoch", "if epoch != live_epoch { fail .Stale }", "task stopped")}</code></span>
      <span class="source-row"><code class="source-text">if action.digest_u64() != digest { fail .Stale }</code></span>
      <span class="source-row"><code class="source-text">${m("fp", "if !target_fingerprint.is_empty() &amp;&amp; live_fingerprint != target_fingerprint {", "target changed")}</code></span>
      <span class="source-row"><code class="source-text">    fail .Stale</code></span>
      <span class="source-row"><code class="source-text">}</code></span>
      <span class="source-row"><code class="source-text">${m("ok", "Permit { action, epoch }", "checks passed")}</code></span>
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
      safetyCaption.innerHTML = "In <code>Guide</code> and <code>DryRun</code>, the read-only path omits <code>Input</code>. A call to <code>Input.perform</code> here is a compile error.";
      safetyCode.innerHTML = `
        <span class="source-row"><code class="source-text"><span class="tk-k">pub fn</span> <span class="tk-f">run_readonly</span>(prompt: <span class="tk-t">str</span>, mode: <span class="tk-t">Mode</span>, config: <span class="tk-t">AgentConfig</span>, thread: <span class="tk-t">AgentThread</span>)</code></span>
        <span class="source-row"><code class="source-text">    -&gt; <span class="tk-t">RunResult</span> <span class="tk-k">needs</span> { <mark>Desktop, Model, Clock, Ui, Trace</mark> } {</code><i class="source-note">no Input</i></span>
        <span class="source-row"><code class="source-text">    <span class="tk-k">provide</span> { AgentExecutor.Readonly } {</code></span>
        <span class="source-row"><code class="source-text">        <span class="tk-f">agent_run</span>(prompt, mode, config, thread, Clock.now_ms())</code></span>
        <span class="source-row"><code class="source-text">    }</code></span>
        <span class="source-row"><code class="source-text">}</code></span>
      `;
    } else {
      approvalPanel.hidden = true;
      safetyCaption.hidden = false;
      safetyCaption.innerHTML = "The <code>caps: []</code> declaration in <code>pkg/core/package.blood</code> means no ambient capabilities. The macOS FFI is in <code>pkg/macos</code>.";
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
