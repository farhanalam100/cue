// Adds a small Cue button to Claude, ChatGPT and Gemini. Nothing is read or sent until you click.
(() => {
  const host = document.createElement("div");
  const root = host.attachShadow({ mode: "open" });
  root.innerHTML = `
    <style>
      :host { --ink: #111; --paper: #fff; --blue: #2447f9; --yellow: #ffd83d;
              --mute: #5f5f5f; }
      .box { position: fixed; right: 20px; bottom: 20px; z-index: 2147483647;
             display: flex; flex-direction: column; align-items: flex-end; gap: 10px;
             font: 13px/1.4 "Helvetica Neue", Arial, sans-serif; color: var(--ink); }
      .card { width: 256px; background: var(--paper); border: 1.5px solid var(--ink);
              border-radius: 6px; overflow: hidden; }
      .card[hidden] { display: none; }
      button { font: inherit; color: inherit; cursor: pointer; border: 0;
               background: none; }
      button:focus-visible, input:focus-visible { outline: 2px solid var(--blue); }
      .pill { background: var(--ink); color: var(--paper); border-radius: 4px;
              padding: 8px 14px; font-weight: 700; display: flex; gap: 8px;
              align-items: center; }
      .dot { width: 8px; height: 8px; background: var(--yellow); }
      .action { display: block; width: 100%; text-align: left; padding: 10px 12px;
                font-weight: 700; border-top: 1px solid #ddd; }
      #add { border-top: 0; }
      .action::before { content: ""; position: absolute; inset: 0; z-index: -1;
              background: var(--yellow); transform: scaleX(0); transform-origin: left;
              transition: transform .45s ease; }
      .action:hover::before, .action:focus-visible::before { transform: scaleX(1); }
      .action small { display: block; font-weight: 400; color: var(--mute); }
      .action:hover small { color: var(--ink); }
      .panel { max-height: 240px; overflow: auto; padding: 12px;
               border-bottom: 1.5px solid var(--ink); overflow-wrap: anywhere; }
      .panel:empty { display: none; }
      label { display: flex; gap: 8px; align-items: flex-start; margin: 0 0 8px; }
      label span { flex: 1; }
      input { accent-color: var(--blue); margin: 3px 0 0; }
      label button { color: var(--mute); font-size: 12px; padding: 0;
                     text-decoration: underline; }
      b { display: block; color: var(--mute); font-weight: 400; font-size: 12px; }
      .primary { width: 100%; margin-top: 8px; padding: 8px; background: var(--blue);
                 color: #fff; font-weight: 700; border-radius: 4px; }
      /* ripple from the point that was pressed */
      .action, .primary { position: relative; overflow: hidden; isolation: isolate; }
      .ripple { position: absolute; z-index: -1; border-radius: 50%; pointer-events: none;
                background: #fff; transform: scale(0);
                animation: ripple .6s ease-out forwards; }
      @keyframes ripple { from { opacity: .75; } to { transform: scale(1); opacity: 0; } }
      @media (prefers-reduced-motion: reduce) { .ripple { display: none; } }
      .site { width: 16px; height: 16px; }
      @media (prefers-reduced-motion: reduce) { .action::before { transition: none; } }
    </style>
    <div class="box">
      <div class="card" hidden>
        <div class="panel" aria-live="polite"></div>
        <button class="action" id="add">Add my context
          <small>Preview before anything is added</small></button>
        <button class="action" id="remember">Remember this
          <small>Only for this side</small></button>
        <button class="action" id="both">Remember for both
          <small>Work and Personal</small></button>
      </div>
      <button class="pill" aria-expanded="false"><span class="dot"></span>Cue</button>
    </div>`;
  const card = root.querySelector(".card");
  const pill = root.querySelector(".pill");
  pill.onclick = () => {
    card.hidden = !card.hidden;
    pill.setAttribute("aria-expanded", String(!card.hidden));
  };
  document.body.append(host);

  // Show the site's own tab icon; keep the yellow dot if it cannot load.
  const dot = root.querySelector(".dot");
  const icon = document.querySelector('link[rel~="icon"]')?.href || "/favicon.ico";
  const logo = Object.assign(document.createElement("img"), { className: "site", alt: "" });
  logo.onload = () => dot.replaceWith(logo);
  logo.src = icon;

  const panel = root.querySelector(".panel");
  const composer = () => document.querySelector("#prompt-textarea") ||
    document.querySelector('div[contenteditable="true"]');
  const send = (path, body) => chrome.runtime.sendMessage({ path, body });
  const el = (tag, text) => Object.assign(document.createElement(tag), { textContent: text });
  const say = (text) => panel.replaceChildren(el("div", text));

  // keep the page's text selection when a button is pressed
  root.querySelector(".box").addEventListener("mousedown", (e) => {
    if (e.target.closest("button")) e.preventDefault();
  });

  async function remember(both) {
    const text = (String(getSelection()).trim() || composer()?.innerText.trim() || "");
    if (!text) return say("Select some text, or type it in the message box.");
    let res = await send("/save", text);
    if (res.id && both) res = await send("/share/" + res.id);
    say(res.error || (both ? "Saved for Work and Personal." : "Saved."));
  }

  async function preview() {
    const query = composer()?.innerText.trim().slice(0, 2000);
    if (!query) return say("Type your question first, then click again.");
    const res = await send("/recall", query);
    if (res.error) return say(res.error);
    if (!res.items.length) return say("No matching memories.");

    const total = el("b", "");
    const boxes = [];
    const update = () => {
      const n = boxes.filter((b) => b.box.checked).reduce((s, b) => s + b.item.tokens, 0);
      total.textContent = `About ${n} tokens`;
    };
    const rows = res.items.map((item) => {
      const row = el("label", "");
      const box = Object.assign(el("input", ""), { type: "checkbox", checked: true });
      box.onchange = update;
      const forget = el("button", "Forget");
      forget.onclick = async (e) => {
        e.preventDefault();
        const r = await send("/forget/" + item.id);
        if (r.error) return say(r.error);
        box.checked = false;
        box.disabled = forget.disabled = true;
        update();
      };
      row.append(box, el("span", item.text), forget);
      boxes.push({ box, item });
      return row;
    });
    const insert = Object.assign(el("button", "Add to message"), { className: "primary" });
    insert.onclick = () => {
      const picked = boxes.filter((b) => b.box.checked).map((b) => "- " + b.item.text);
      const target = composer();
      if (!picked.length || !target) return say("Nothing added.");
      target.focus();
      getSelection().collapse(target, 0); // put it before the question
      document.execCommand("insertText", false,
        "Context about me:\n" + picked.join("\n") + "\n\n");
      say("Added. Check it, then send.");
    };
    panel.replaceChildren(...rows, total, insert);
    update();
  }

  root.querySelector(".box").addEventListener("click", (e) => {
    const button = e.target.closest(".action, .primary");
    if (!button) return;
    const r = button.getBoundingClientRect();
    // keyboard presses have no position, so start from the middle
    const x = e.detail ? e.clientX - r.left : r.width / 2;
    const y = e.detail ? e.clientY - r.top : r.height / 2;
    const size = 2 * Math.hypot(Math.max(x, r.width - x), Math.max(y, r.height - y));
    const wave = el("span", "");
    wave.className = "ripple";
    wave.style.cssText =
      `width:${size}px;height:${size}px;left:${x - size / 2}px;top:${y - size / 2}px`;
    button.append(wave);
    wave.onanimationend = () => wave.remove();
  });

  root.getElementById("remember").onclick = () => remember(false);
  root.getElementById("both").onclick = () => remember(true);
  root.getElementById("add").onclick = preview;
})();
