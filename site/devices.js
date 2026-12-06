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
  // As the simulator shows Inbox on a 13-inch iPad in portrait: status bar, the list with its
  // glass buttons and search, the open mail beside it; the sidebar slides over.
  const pad = document.getElementById("ipad-demo");
  if (pad) {
    const pi = {
      side: '<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M9 4v16"/>',
      folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
      gear: '<circle cx="12" cy="12" r="3"/><path d="M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3M5.3 5.3l2.1 2.1M16.6 16.6l2.1 2.1M5.3 18.7l2.1-2.1M16.6 7.4l2.1-2.1"/>',
      compose: '<path d="M12 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-6"/><path d="M18.5 2.5a2.1 2.1 0 0 1 3 3L12 15l-4 1 1-4z"/>',
      search: '<circle cx="11" cy="11" r="6"/><path d="m20 20-4.5-4.5"/>',
      snooze: '<path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/>',
      clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
      chev: '<path d="m9 5 7 7-7 7"/>',
      dcal: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
      clip: '<path d="m20 11-8.5 8.5a5 5 0 0 1-7-7L13 4a3.3 3.3 0 0 1 4.7 4.7L9.2 17.2a1.7 1.7 0 0 1-2.4-2.4L14.5 7"/>',
      sign: '<path d="M3 17c3-6 5-9 6-7s-2 7 0 7 3-5 5-5 1 4 3 4 2-2 4-2"/><path d="M3 21h18"/>',
    };
    const p = (n) => `<svg viewBox="0 0 24 24" aria-hidden="true">${pi[n] || ic[n]}</svg>`;
    const wifi = '<svg class="wifi" viewBox="0 0 24 18" aria-hidden="true"><path d="M2.5 6.2a14 14 0 0 1 19 0"/><path d="M5.8 9.6a9.3 9.3 0 0 1 12.4 0"/><path d="M9 13a4.6 4.6 0 0 1 6 0"/><circle cx="12" cy="16" r="1.6"/></svg>';
    const seed = () => [
      { id: "gh", a: "G", name: "GitHub", ini: "G", subj: "Your GitHub sign-in code", t: "10:26 PM", unread: true, code: "7BF7C5", ver: "github.com",
        from: "noreply@github.com · Gmail", body: ["Here is your GitHub sign-in code: 7BF7C5", "It expires in 10 minutes. If you didn't try to sign in, you can ignore this mail."] },
      { id: "mara", a: "i", name: "Mara Lindqvist", ini: "ML", subj: "Studio visit on Thursday", t: "10:09 PM", from: "mara@studio.example · iCloud",
        date: "Thu, Dec 10 at 10:00 AM", att: "floor-plan.pdf", body: ["Hi! Thursday at 10 works for us. I'll send the floor plan before then. Shall we meet at the entrance?"] },
      { id: "kenji", a: "i", name: "Kenji Watanabe", ini: "KW", subj: "Invitation: Design review", t: "9:57 PM", unread: true, from: "kenji@atelier.example · iCloud",
        date: "Fri, Dec 11 at 2:00 PM", body: ["Kenji invited you to Design review, Friday 2–3 PM in the studio."] },
      { id: "db", a: "G", name: "Deutsche Bahn", ini: "DB", subj: "Ihre Fahrkarte: Hamburg → Berlin", t: "9:23 PM", from: "buchung@bahn.example · Gmail",
        body: ["Gute Reise! Ihre Fahrkarte für den 17. Dezember liegt im Anhang."] },
      { id: "lumen", a: "G", name: "Lumen Bank", ini: "LB", subj: "Unusual sign-in: confirm your account", t: "8:52 PM", unread: true, from: "security@lumen-bank-verify.example · Gmail", scam: true,
        body: ["Dear customer, we noticed an unusual sign-in. Please confirm your details within 24 hours to avoid suspension."] },
      { id: "jo", a: "i", name: "Jo Okafor", ini: "JO", subj: "Re: Photos from the weekend", t: "7:17 PM", from: "jo@okafor.example · iCloud", body: ["These came out so well. Sending the rest tonight."] },
      { id: "ember", a: "G", name: "Ember Coffee", ini: "EC", subj: "Your order has shipped", t: "Yesterday", from: "orders@ember.example · Gmail", body: ["Your order #4471 is on its way and should arrive on Friday."] },
    ];
    let mails, st;
    pad.innerHTML = `
      <div class="pad-fit"><div class="pad-box"><div class="ipad" role="group" aria-label="A working demo of Inbox on iPad with made-up mail"><div class="pscr"></div></div></div></div>
      <div class="dv-caption"></div>`;
    const scr = pad.querySelector(".pscr"), box = pad.querySelector(".pad-box"), fit = pad.querySelector(".pad-fit");
    const touch = document.createElement("div"); touch.className = "touch";
    new ResizeObserver(() => { const k = fit.clientWidth / 1072; box.style.transform = `scale(${k})`; fit.style.height = 1416 * k + "px"; }).observe(fit);
    const find = (id) => mails.find((m) => m.id === id);
    const shown = () => mails.filter((m) => !m.gone && (st.place === "all" || st.place === m.a));
    const reset = () => { mails = seed(); st = { place: "all", sel: "mara", copied: false, side: false }; draw(); };

    const status = `<div class="pstat"><span>9:41 AM</span><em>Sun Dec 6</em><span class="icons">${wifi}<span class="bat"><i></i></span></span></div>`;
    function sidebar() {
      const n = (a) => mails.filter((m) => !m.gone && m.unread && (!a || m.a === a)).length || "";
      const b = (pl, label, extra = "") => `<button data-place="${pl}" class="${st.place === pl ? "on" : ""}">${label}${extra}</button>`;
      return `<div class="pside"><h6>Inbox</h6>
        ${b("all", `${p("tray")}All inboxes`, `<em>${n()}</em>`)}
        ${b("i", '<span class="mk">i</span>iCloud', `<em>${n("i")}</em>`)}
        ${b("G", '<span class="mk">G</span>Gmail', `<em>${n("G")}</em>`)}<hr>
        ${b("cal", `${p("cal")}Calendar`)}${b("codes", `${p("hash")}Codes`)}</div>`;
    }
    function reader(m) {
      if (!m) return '<div class="pread"><div class="empty">No mail selected</div></div>';
      return `<div class="pread"><h5>${m.subj}</h5>
        <div class="from"><div class="pav">${m.ini}</div><div><b>${m.name}</b><small>${m.from} · ${m.t}</small></div></div>
        ${m.ver ? `<div class="ver">✓ Verified · ${m.ver}</div>` : ""}
        ${m.scam ? '<div class="warn"><b>⚠ This mail may not be from who it says</b><span>It\'s signed “Lumen Bank”, but comes from lumen-bank-verify.example.</span></div>' : ""}
        ${m.code ? `<div class="codecard"><div>${m.code}<small>Sign-in code</small></div><button data-copy>${st.copied ? "Copied" : "Copy Code"}</button></div>` : ""}
        ${m.date ? `<div class="dcard">${p("dcal")}A date in this mail<b>${m.date}</b></div>` : ""}
        ${m.body.map((x) => `<p>${x}</p>`).join("")}
        ${m.att ? `<div class="att"><div>${p("clip")}${m.att}</div><span aria-label="Sign">${p("sign")}</span></div>` : ""}
        <div class="ptools"><div class="cap glass"><button data-arch aria-label="Archive">${p("archive")}</button><button data-del aria-label="Delete">${p("trash")}</button></div>
          <button class="gbtn glass" aria-label="Reply">${p("reply")}</button></div></div>`;
    }
    function draw() {
      let main;
      const tools = (title, sub) => `<div class="ptool"><button class="gbtn glass" data-side aria-label="Sidebar">${p("side")}</button>
        <button class="gbtn glass" aria-label="Folders">${p("folder")}</button>
        <div class="ttl"><b>${title}</b><small>${sub}</small></div>
        <button class="gbtn glass" aria-label="Settings">${p("gear")}</button><button class="gbtn glass" aria-label="New mail">${p("compose")}</button></div>`;
      if (st.place === "cal") {
        main = `<div class="pfull">${tools("Calendar", "Today")}<h5>Today</h5>
          <div class="pev"><time>10:00 AM</time><div><b>Studio visit</b><small>With Mara · from her mail</small></div></div>
          <div class="pev"><time>12:30 PM</time><div><b>Lunch with Jo</b><small>Café Lindwurm</small></div></div>
          <div class="pev"><time>4:00 PM</time><div><b>Call with Kenji</b><small>Join with one click</small></div></div></div>`;
      } else if (st.place === "codes") {
        const c = find("gh");
        main = `<div class="pfull">${tools("Codes", "This week")}<h5>Codes</h5>
          ${c && !c.gone ? `<div class="codecard"><div>7BF7C5<small>GitHub · 10:26 PM</small></div><button data-copy>${st.copied ? "Copied" : "Copy"}</button></div>` : '<p class="empty">No codes this week</p>'}</div>`;
      } else {
        const list = shown();
        if (!list.some((m) => m.id === st.sel)) st.sel = list[0]?.id ?? null;
        const unread = list.filter((m) => m.unread).length;
        main = `<div class="plist">${tools(st.place === "all" ? "Inbox" : st.place === "i" ? "iCloud" : "Gmail", `${unread} unread · updated just now`)}
          <div class="pfind">${p("search")}Search</div><div class="prs">
          <div class="pinfo">${p("snooze")}<b>1 snoozed mail</b><small>Next back: Mon, Dec 7 at 8:00 AM</small>${p("chev").replace("<svg", '<svg class="chev"')}</div>
          <div class="pinfo">${p("clock")}<b>1 scheduled mail</b><small>Next: Mon, Dec 7 at 8:00 AM</small>${p("chev").replace("<svg", '<svg class="chev"')}</div>
          ${list.map((x) => `<div class="pwrap" data-wrap="${x.id}"><div class="red"><span>${p("trash")}Trash</span></div>
            <div class="pr${x.unread ? " unread" : ""}${x.id === st.sel ? " on" : ""}" data-id="${x.id}" role="button" tabindex="0">
            <i class="dot"></i><div class="pav">${x.ini}<em>${x.a}</em></div><b>${x.name}</b><time>${x.t}</time><div class="ps">${x.subj}</div>
            ${x.code ? `<span class="chip${st.copied ? " copied" : ""}">${x.code}<button data-copy>${st.copied ? "Copied" : "Copy"}</button></span>` : ""}</div></div>`).join("")}
          </div></div>${reader(find(st.sel))}`;
      }
      scr.innerHTML = status + main + sidebar() + '<div class="ptoast2 glass" role="status"><span></span><button hidden>Undo</button></div>';
      scr.classList.toggle("side-open", st.side);
      scr.appendChild(touch);
    }
    let tt;
    function say(text, undo) {
      const toast = scr.querySelector(".ptoast2");
      toast.querySelector("span").textContent = text;
      const u = toast.querySelector("button"); u.hidden = !undo; u.onclick = () => { undo(); };
      requestAnimationFrame(() => toast.classList.add("show")); clearTimeout(tt); tt = setTimeout(() => scr.querySelector(".ptoast2")?.classList.remove("show"), 3000);
    }
    const act = {
      open(id) { st.sel = id; const m = find(id); if (m) m.unread = false; draw(); },
      place(pl) { st.place = pl; st.side = false; draw(); },
      side() { st.side = !st.side; scr.classList.toggle("side-open", st.side); },
      copy() { st.copied = true; draw(); navigator.clipboard?.writeText("7BF7C5").catch(() => {}); say("Copied · the clipboard forgets it in 90 s"); },
      remove(id, trash) {
        const m = find(id || st.sel); if (!m) return;
        scr.querySelector(`[data-wrap="${m.id}"]`)?.classList.add("gone");
        setTimeout(() => { m.gone = true; draw(); say(trash ? "Moved to the Trash" : "Archived", () => { m.gone = false; st.sel = m.id; draw(); }); }, 320);
      },
    };
    let swiped = false;
    pad.addEventListener("click", (e) => {
      const b = e.target.closest("button, .pr"); if (!b) return;
      const d = b.dataset;
      if (d.copy !== undefined) { e.stopPropagation(); act.copy(); }
      else if (d.side !== undefined) act.side();
      else if (d.place) act.place(d.place);
      else if (d.arch !== undefined) act.remove(null, false);
      else if (d.del !== undefined) act.remove(null, true);
      else if (d.id && !swiped) act.open(d.id);
    });
    // Swipe a row left: the red Trash grows; far enough and the mail goes.
    let drag = null;
    const pull = (r, dx, anim) => { r.classList.toggle("drag", !anim); r.parentNode.classList.toggle("swiping", !!dx); r.style.transform = dx ? `translateX(${dx}px)` : ""; };
    const kk = () => scr.getBoundingClientRect().width / scr.offsetWidth || 1;
    pad.addEventListener("pointerdown", (e) => { const r = e.target.closest(".pr"); swiped = false; if (r && !e.target.closest("button")) drag = { r, x: e.clientX, dx: 0, k: kk() }; });
    pad.addEventListener("pointermove", (e) => { if (!drag) return; drag.dx = Math.min(0, (e.clientX - drag.x) / drag.k); if (drag.dx < -6) { swiped = true; pull(drag.r, drag.dx, false); } });
    const end = () => { if (!drag) return; const { r, dx } = drag; drag = null; if (dx < -120) { pull(r, -r.offsetWidth, true); act.remove(r.dataset.id, true); } else pull(r, 0, true); };
    pad.addEventListener("pointerup", end); pad.addEventListener("pointercancel", end);

    const cap = pad.querySelector(".dv-caption");
    reset();
    Tour(pad, cap, "<b>Your turn.</b> Open a mail, swipe one left, or open the sidebar.", (t) => [
      ["<b>The list and the open mail</b> side by side, as on your iPad.", async () => {
        await t.wait(600); await tapAt(t, pad, scr, '[data-id="gh"]', () => act.open("gh")); await t.wait(1000);
        await tapAt(t, pad, scr, ".pread [data-copy]", act.copy); await t.wait(2000);
      }],
      ["<b>Swipe to delete</b>, red as everywhere, and undone in a tap.", async () => {
        const r = scr.querySelector('[data-id="db"]'); if (!r) return;
        const a = r.getBoundingClientRect(), b = scr.getBoundingClientRect(), z = kk();
        const y = (a.top - b.top + a.height / 2) / z, x0 = (a.right - b.left) / z - 40;
        touch.classList.add("on"); touch.style.transform = `translate(${x0}px, ${y}px)`; await t.wait(750);
        touch.classList.add("follow");
        for (let i = 1; i <= 36; i++) { const dx = -210 * (1 - Math.pow(1 - i / 36, 3)); pull(r, dx, false); touch.style.transform = `translate(${x0 + dx}px, ${y}px)`; await t.wait(16); }
        touch.classList.remove("follow", "on"); pull(r, -r.offsetWidth, true); act.remove("db", true); await t.wait(2600);
      }],
      ["<b>Calendar and Codes</b> are in the sidebar.", async () => {
        await tapAt(t, pad, scr, "[data-side]", act.side); await t.wait(900);
        await tapAt(t, pad, scr, '[data-place="cal"]', () => act.place("cal")); await t.wait(2200);
        await tapAt(t, pad, scr, "[data-side]", act.side); await t.wait(800);
        await tapAt(t, pad, scr, '[data-place="all"]', () => act.place("all")); await t.wait(900);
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
    const pull = (r, dx, anim) => { r.classList.toggle("drag", !anim); r.parentNode.classList.toggle("swiping", !!dx); r.style.transform = dx ? `translateX(${dx}px)` : ""; };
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
