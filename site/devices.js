// The iPad and Apple Watch demos: Inbox's screens with made-up mail. Each plays a short tour
// until someone touches it; then it's theirs to use. Delete is red, everywhere.
(() => {
  const ic = {
    archive: '<rect x="3" y="4" width="18" height="5" rx="1.5"/><path d="M5 9v10h14V9M10 13h4"/>',
    trash: '<path d="M4 7h16M10 7V4h4v3M6 7l1 13h10l1-13"/>',
    reply: '<path d="M10 6 4 12l6 6M4 12h10a6 6 0 0 1 6 6"/>',
    tray: '<path d="M3 13h5l1.5 3h5L16 13h5"/><path d="M5 5h14l2 8v6H3v-6z"/>',
    cal: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
    hash: '<path d="M5 9h15M4 15h15M10 3 8 21M16 3l-2 18"/>',
    back: '<path d="m15 5-7 7 7 7"/>',
  };
  const s = (n) => `<svg viewBox="0 0 24 24" aria-hidden="true">${ic[n]}</svg>`;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // A tour that any touch stops: wait() rejects once stopped.
  function Tour(root, cap, idle, steps, reset) {
    const t = { on: false, cancel: [] };
    t.wait = (ms) => new Promise((ok, no) => { const id = setTimeout(ok, ms); t.cancel.push(() => { clearTimeout(id); no("stop"); }); });
    t.stop = (person) => {
      t.cancel.forEach((c) => c()); t.cancel = [];
      if (!t.on) return;
      t.on = false; root.querySelector(".touch")?.classList.remove("on", "follow");
      if (person) cap.innerHTML = `${idle} <button class="replay" data-play>Play again</button>`;
    };
    t.play = async () => {
      t.stop(); reset(); t.on = true;
      try { for (;;) { for (const [c, f] of steps(t)) { cap.innerHTML = c; await t.wait(500); await f(); } await t.wait(800); reset(); } } catch { /* stopped */ }
    };
    root.addEventListener("pointerdown", (e) => { if (!e.target.closest("[data-play]")) t.stop(true); }, true);
    cap.addEventListener("click", (e) => { if (e.target.closest("[data-play]")) t.play(); });
    if (reduced) { cap.innerHTML = idle; return t; }
    const io = new IntersectionObserver((es) => { if (es[0].isIntersecting) { io.disconnect(); t.play(); } }, { threshold: 0.5 });
    io.observe(root);
    return t;
  }
  async function tapAt(t, root, scr, sel, fn) {
    const el = root.querySelector(sel); if (!el) return;
    const touch = root.querySelector(".touch"), k = scr.getBoundingClientRect().width / scr.offsetWidth || 1;
    const a = el.getBoundingClientRect(), b = scr.getBoundingClientRect();
    touch.classList.add("on");
    touch.style.transform = `translate(${(a.left - b.left + a.width / 2) / k}px, ${(a.top - b.top + a.height / 2) / k}px)`;
    await t.wait(650); touch.classList.remove("tap"); void touch.offsetWidth; touch.classList.add("tap"); await t.wait(150);
    fn(); await t.wait(250); touch.classList.remove("on");
  }

  // ───────── iPad ─────────
  const pad = document.getElementById("ipad-demo");
  if (pad) {
    const seed = () => [
      { id: "gh", a: "G", name: "GitHub", ini: "G", subj: "Your GitHub sign-in code", t: "now", unread: true, code: "7BF7C5", ver: "github.com",
        body: ["Here is your GitHub sign-in code: 7BF7C5", "It expires in 10 minutes. If you didn't try to sign in, you can ignore this mail."] },
      { id: "mara", a: "i", name: "Mara Lindqvist", ini: "ML", subj: "Studio visit on Thursday", t: "9:23", unread: true,
        body: ["Hi! Thursday at 10 works for us. I'll send the floor plan before then.", "Shall we meet at the entrance?"] },
      { id: "air", a: "G", name: "Northwind Air", ini: "NA", subj: "Your flight to Lisbon · NW 482", t: "8:02", ver: "northwind-air.example",
        body: ["NW 482 · Monday 12 January · Hamburg 07:15 → Lisbon 10:05 · Seat 14A", "Check-in opens 24 hours before departure."] },
      { id: "jo", a: "i", name: "Jo Okafor", ini: "JO", subj: "Re: Photos from the weekend", t: "Yesterday", body: ["These came out so well. Sending the rest tonight."] },
      { id: "ember", a: "G", name: "Ember Coffee", ini: "EC", subj: "Your order has shipped", t: "Thu", body: ["Your order #4471 is on its way and should arrive on Friday."] },
      { id: "alma", a: "G", name: "Alma Reyes", ini: "AR", subj: "Notes from today's call", t: "Wed", body: ["Thanks for the call! Next step: a first draft by Friday."] },
    ];
    let mails, st;
    const reset = () => { mails = seed(); st = { place: "all", sel: "mara", copied: false }; mails[1].unread = false; draw(); };
    pad.innerHTML = `
      <div class="pad-fit"><div class="pad-box"><div class="ipad" role="group" aria-label="A working demo of Inbox on iPad with made-up mail"><div class="pscr"></div></div></div></div>
      <div class="ptoast2" role="status"><span></span><button hidden>Undo</button></div>
      <div class="dv-caption"></div>`;
    const scr = pad.querySelector(".pscr"), box = pad.querySelector(".pad-box"), fit = pad.querySelector(".pad-fit");
    const touch = document.createElement("div"); touch.className = "touch"; scr.appendChild(touch);
    const toast = pad.querySelector(".ptoast2");
    const scale = () => { const k = fit.clientWidth / 924; box.style.transform = `scale(${k})`; fit.style.height = 700 * k + "px"; };
    new ResizeObserver(scale).observe(fit);
    const find = (id) => mails.find((m) => m.id === id);
    const shown = () => mails.filter((m) => !m.gone && (st.place === "all" || st.place === m.a));

    function draw() {
      const unread = (a) => mails.filter((m) => !m.gone && m.unread && (!a || m.a === a)).length || "";
      const side = `<aside class="side"><h6>Inbox</h6>
        <button data-place="all" class="${st.place === "all" ? "on" : ""}">${s("tray")}All inboxes<em>${unread()}</em></button>
        <button data-place="i" class="${st.place === "i" ? "on" : ""}"><span class="mk">i</span>iCloud<em>${unread("i")}</em></button>
        <button data-place="G" class="${st.place === "G" ? "on" : ""}"><span class="mk">G</span>Gmail<em>${unread("G")}</em></button><hr>
        <button data-place="cal" class="${st.place === "cal" ? "on" : ""}">${s("cal")}Calendar</button>
        <button data-place="codes" class="${st.place === "codes" ? "on" : ""}">${s("hash")}Codes</button></aside>`;
      let main;
      if (st.place === "cal") {
        main = `<div class="day"><h5>Today</h5>
          <div class="ev"><time>9:00</time><div><b>Design review</b><small>Studio · 1 h</small></div></div>
          <div class="ev"><time>12:30</time><div><b>Lunch with Jo</b><small>Café Lindwurm</small></div></div>
          <div class="ev"><time>16:00</time><div><b>Call with Mara</b><small>Join with one click</small></div></div></div>`;
      } else if (st.place === "codes") {
        const c = find("gh");
        main = `<div class="codes"><h5>Codes</h5>${c && !c.gone ? `<div class="card2"><div>7BF7C5<small>GitHub · now</small></div><button data-copy>${st.copied ? "Copied" : "Copy"}</button></div>` : '<p class="empty">No codes this week</p>'}</div>`;
      } else {
        const list = shown();
        if (!list.some((m) => m.id === st.sel)) st.sel = list[0]?.id ?? null;
        const m = find(st.sel);
        main = `<div class="plist"><h6>${st.place === "all" ? "All inboxes" : st.place === "i" ? "iCloud" : "Gmail"}</h6>
          <div class="psub">${list.filter((x) => x.unread).length} unread</div><div class="prs">
          ${list.map((x) => `<div class="pr${x.unread ? " unread" : ""}${x.id === st.sel ? " on" : ""}" data-id="${x.id}" role="button" tabindex="0">
            <i></i><b>${x.name}</b><time>${x.t}</time><small>${x.subj}</small>
            ${x.code ? `<span class="chip${st.copied ? " copied" : ""}">${x.code}<button data-copy>${st.copied ? "Copied" : "Copy"}</button></span>` : ""}</div>`).join("")}
          </div></div>
          <div class="pread">${m ? `<h5>${m.subj}</h5>
            <div class="from"><div class="av">${m.ini}</div><div><b>${m.name}</b><small>${m.a === "G" ? "Gmail" : "iCloud"} · ${m.t}</small></div></div>
            ${m.ver ? `<div class="ver">✓ Verified · ${m.ver}</div>` : ""}
            ${m.code ? `<div class="card2"><div>${m.code}<small>Sign-in code</small></div><button data-copy>${st.copied ? "Copied" : "Copy code"}</button></div>` : ""}
            ${m.body.map((p) => `<p>${p}</p>`).join("")}
            <div class="tools"><button data-arch aria-label="Archive">${s("archive")}</button><button class="del" data-del aria-label="Delete">${s("trash")}</button><button aria-label="Reply">${s("reply")}</button></div>`
            : '<div class="empty">No mail selected</div>'}</div>`;
      }
      scr.innerHTML = side + main; scr.appendChild(touch);
    }
    let tt;
    function say(text, undo) {
      toast.querySelector("span").textContent = text;
      const u = toast.querySelector("button"); u.hidden = !undo; u.onclick = () => { undo(); toast.classList.remove("show"); };
      // Inside the iPad's frame, scaled with it.
      pad.querySelector(".ipad").appendChild(toast);
      toast.classList.add("show"); clearTimeout(tt); tt = setTimeout(() => toast.classList.remove("show"), 3000);
    }
    const act = {
      open(id) { st.sel = id; const m = find(id); if (m) m.unread = false; draw(); },
      place(p) { st.place = p; draw(); },
      copy() { st.copied = true; draw(); navigator.clipboard?.writeText("7BF7C5").catch(() => {}); say("Copied · the clipboard forgets it in 90 s"); },
      remove(trash) {
        const m = find(st.sel); if (!m) return;
        scr.querySelector(`[data-id="${m.id}"]`)?.classList.add("gone");
        setTimeout(() => { m.gone = true; draw(); say(trash ? "Moved to the Trash" : "Archived", () => { m.gone = false; st.sel = m.id; draw(); }); }, 300);
      },
    };
    pad.addEventListener("click", (e) => {
      const b = e.target.closest("button, .pr"); if (!b) return;
      const d = b.dataset;
      if (d.copy !== undefined) { e.stopPropagation(); act.copy(); }
      else if (d.place) act.place(d.place);
      else if (d.arch !== undefined) act.remove(false);
      else if (d.del !== undefined) act.remove(true);
      else if (d.id) act.open(d.id);
    });
    const cap = pad.querySelector(".dv-caption");
    reset();
    Tour(pad, cap, "<b>Your turn.</b> Pick an inbox, open a mail, copy the code or delete one.", (t) => [
      ["<b>Laid out like the Mac:</b> your inboxes, the list and the open mail side by side.", async () => {
        await t.wait(600); await tapAt(t, pad, scr, '[data-id="gh"]', () => act.open("gh")); await t.wait(900);
        await tapAt(t, pad, scr, ".pread [data-copy]", act.copy); await t.wait(1800);
      }],
      ["<b>Delete is red</b>, and undone in a tap.", async () => {
        await tapAt(t, pad, scr, '[data-id="ember"]', () => act.open("ember")); await t.wait(900);
        await tapAt(t, pad, scr, "[data-del]", () => act.remove(true)); await t.wait(2400);
      }],
      ["<b>Calendar and Codes</b> are a tap away in the sidebar.", async () => {
        await tapAt(t, pad, scr, '[data-place="cal"]', () => act.place("cal")); await t.wait(2000);
        await tapAt(t, pad, scr, '[data-place="codes"]', () => act.place("codes")); await t.wait(1800);
        await tapAt(t, pad, scr, '[data-place="all"]', () => act.place("all")); await t.wait(800);
      }],
    ], reset);
  }

  // ───────── Apple Watch ─────────
  const w = document.getElementById("watch-demo");
  if (w) {
    const seed = () => [
      { id: "mara", name: "Mara Lindqvist", subj: "Studio visit on Thursday", t: "9:23", body: "Hi! Thursday at 10 works for us. Shall we meet at the entrance?" },
      { id: "lucia", name: "Lucía Fernández", subj: "Dinner on Friday?", t: "8:51", body: "Do you fancy dinner at ours on Friday? At eight?" },
      { id: "db", name: "Nordbahn", subj: "Your ticket: Hamburg → Berlin", t: "8:37", body: "Your ticket for 17 December is attached. Seat 42, coach 7." },
      { id: "ember", name: "Ember Coffee", subj: "Your order has shipped", t: "Thu", body: "Your order #4471 should arrive on Friday." },
    ];
    let mails, st;
    w.classList.add("watch-wrap");
    w.innerHTML = `
      <div class="watch-box"><div class="watch" role="group" aria-label="A working demo of Inbox on Apple Watch with made-up mail"><div class="wscr">
        <div class="wtime">9:41</div>
        <div class="wv home"></div><div class="wv mail" aria-live="polite"></div>
        <div class="wtoast" role="status"></div><div class="touch"></div>
      </div></div></div>
      <div class="dv-caption"></div>`;
    const scr = w.querySelector(".wscr"), home = w.querySelector(".wv.home"), mail = w.querySelector(".wv.mail"), toast = w.querySelector(".wtoast");
    const find = (id) => mails.find((m) => m.id === id);
    const reset = () => { mails = seed(); st = { code: false, sel: null }; w.classList.remove("open"); draw(); home.scrollTop = 0; };
    // As the Digital Crown would: the row into view on the Watch's own screen, not the page.
    const crown = async (t, id) => { const r = home.querySelector(`[data-id="${id}"]`); if (r) home.scrollTo({ top: r.parentNode.offsetTop - 70, behavior: "smooth" }); await t.wait(700); };
    function draw(fresh) {
      const list = mails.filter((m) => !m.gone);
      home.innerHTML = `<div class="wtitle">Inbox</div>
        ${st.code ? `<div class="wcard wcode${fresh ? " new" : ""}"><small>GitHub</small><div>482913</div><small>now</small></div>` : ""}
        <div class="wh">Today</div>
        <div class="wcard wev"><b>Design review</b><small>10:00</small></div>
        <div class="wh">${list.length} unread</div>
        ${list.map((m) => `<div class="wrow-wrap" data-wrap="${m.id}"><div class="wdel"><span data-wdel="${m.id}" role="button" aria-label="Delete">${s("trash")}</span></div>
          <div class="wrow" data-id="${m.id}" role="button" tabindex="0"><b>${m.name}</b><small>${m.subj}</small></div></div>`).join("")}`;
    }
    function open(id) {
      const m = find(id); if (!m) return; st.sel = id;
      mail.innerHTML = `<button class="wback" data-wback aria-label="Back">${s("back")}</button>
        <div class="wmail"><b>${m.name}</b><div class="ws">${m.subj}</div><p>${m.body}</p></div>
        <div class="wsaid"></div>
        <button class="wbtn" data-wreply>${s("reply")}Reply</button>
        <button class="wbtn" data-warch>${s("archive")}Archive</button>
        <button class="wbtn red" data-wtrash>${s("trash")}Delete</button>`;
      mail.scrollTop = 0; w.classList.add("open");
    }
    const back = () => w.classList.remove("open");
    let tt;
    const say = (text) => { toast.textContent = text; toast.classList.add("show"); clearTimeout(tt); tt = setTimeout(() => toast.classList.remove("show"), 2200); };
    function remove(id, what) {
      const m = find(id); if (!m) return;
      back();
      setTimeout(() => { home.querySelector(`[data-wrap="${id}"]`)?.classList.add("gone"); setTimeout(() => { m.gone = true; draw(); }, 300); say(what); }, 250);
    }
    w.addEventListener("click", (e) => {
      const b = e.target.closest("button, .wrow, [data-wdel]"); if (!b) return;
      const d = b.dataset;
      if (d.wback !== undefined) back();
      else if (d.wdel) remove(d.wdel, "Moved to the Trash");
      else if (d.wtrash !== undefined) remove(st.sel, "Moved to the Trash");
      else if (d.warch !== undefined) remove(st.sel, "Archived");
      else if (d.wreply !== undefined) { mail.querySelector(".wsaid").textContent = "See you there!"; setTimeout(() => { back(); say("Sent from your iPhone"); }, 900); }
      else if (d.id && !swiped) open(d.id);
    });
    // Swipe a row left: red Delete shows; far enough and it goes.
    let drag = null, swiped = false;
    const pull = (r, dx, anim) => { r.classList.toggle("drag", !anim); r.style.transform = dx ? `translateX(${dx}px)` : ""; };
    w.addEventListener("pointerdown", (e) => { const r = e.target.closest(".wrow"); swiped = false; if (r) drag = { r, x: e.clientX, dx: 0 }; });
    w.addEventListener("pointermove", (e) => { if (!drag) return; drag.dx = Math.min(0, e.clientX - drag.x); if (drag.dx < -5) { swiped = true; pull(drag.r, drag.dx, false); } });
    const end = () => { if (!drag) return; const { r, dx } = drag; drag = null; if (dx < -90) { pull(r, -r.offsetWidth, true); remove(r.dataset.id, "Moved to the Trash"); } else pull(r, dx < -30 ? -56 : 0, true); };
    w.addEventListener("pointerup", end); w.addEventListener("pointercancel", end);

    const cap = w.querySelector(".dv-caption");
    reset();
    Tour(w, cap, "<b>Your turn.</b> Open a mail, reply, or swipe one left.", (t) => [
      ["<b>A code arrives</b> on your wrist, large and green.", async () => { await t.wait(700); st.code = true; draw(true); await t.wait(2200); }],
      ["<b>Read and reply</b> by voice; your iPhone sends it.", async () => {
        await crown(t, "mara"); await tapAt(t, w, scr, '[data-id="mara"]', () => open("mara")); await t.wait(1200);
        mail.scrollTo({ top: 80, behavior: "smooth" }); await t.wait(700);
        await tapAt(t, w, scr, "[data-wreply]", () => {});
        const said = mail.querySelector(".wsaid");
        for (const ch of "See you there!") { said.textContent += ch; await t.wait(45); }
        await t.wait(700); back(); say("Sent from your iPhone"); await t.wait(2000);
      }],
      ["<b>Swipe to delete</b>, red as everywhere.", async () => {
        await crown(t, "db"); const r = home.querySelector('[data-id="db"]'); if (!r) return;
        const touch = w.querySelector(".touch"), a = r.getBoundingClientRect(), b = scr.getBoundingClientRect();
        const k = b.width / scr.offsetWidth || 1, y = (a.top - b.top + a.height / 2) / k, x0 = (a.right - b.left) / k - 20;
        touch.classList.add("on"); touch.style.transform = `translate(${x0}px, ${y}px)`; await t.wait(700);
        touch.classList.add("follow");
        for (let i = 1; i <= 30; i++) { const dx = -110 * (1 - Math.pow(1 - i / 30, 3)); pull(r, dx, false); touch.style.transform = `translate(${x0 + dx}px, ${y}px)`; await t.wait(16); }
        touch.classList.remove("follow", "on"); pull(r, -r.offsetWidth, true); remove("db", "Moved to the Trash"); await t.wait(2400);
      }],
    ], reset);
  }
})();
