// The iPhone demo: Inbox's iPhone screens with made-up mail (the app's own -demo data).
// A tour plays until someone taps; then rows open, swipe to delete, and replies can be undone.
(() => {
  const root = document.getElementById("phone-demo");
  if (!root) return;
  const ic = {
    search: '<circle cx="11" cy="11" r="6"/><path d="m20 20-4.5-4.5"/>',
    compose: '<path d="M12 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-6"/><path d="M18.5 2.5a2.1 2.1 0 0 1 3 3L12 15l-4 1 1-4z"/>',
    back: '<path d="m15 5-7 7 7 7"/>',
    archive: '<rect x="3" y="4" width="18" height="5" rx="1.5"/><path d="M5 9v10h14V9M10 13h4"/>',
    trash: '<path d="M4 7h16M10 7V4h4v3M6 7l1 13h10l1-13"/>',
    reply: '<path d="M10 6 4 12l6 6M4 12h10a6 6 0 0 1 6 6"/>',
    up: '<path d="M12 19V5M6 11l6-6 6 6"/>',
    folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
    gear: '<circle cx="12" cy="12" r="3"/><path d="M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3M5.3 5.3l2.1 2.1M16.6 16.6l2.1 2.1M5.3 18.7l2.1-2.1M16.6 7.4l2.1-2.1"/>',
    tray: '<path d="M3 13h5l1.5 3h5L16 13h5"/><path d="M5 5h14l2 8v6H3v-6z"/>',
    cal: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
    hash: '<path d="M5 9h15M4 15h15M10 3 8 21M16 3l-2 18"/>',
    snooze: '<path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/>',
    clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
    chev: '<path d="m9 5 7 7-7 7"/>',
    shield: '<path d="M12 3 5 6v5c0 4.5 3 8 7 10 4-2 7-5.5 7-10V6z"/><path d="m9 12 2 2 4-4"/>',
    dcal: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
    clip: '<path d="m20 11-8.5 8.5a5 5 0 0 1-7-7L13 4a3.3 3.3 0 0 1 4.7 4.7L9.2 17.2a1.7 1.7 0 0 1-2.4-2.4L14.5 7"/>',
    sign: '<path d="M3 17c3-6 5-9 6-7s-2 7 0 7 3-5 5-5 1 4 3 4 2-2 4-2"/><path d="M3 21h18"/>',
    updown: '<path d="m8 9 4-4 4 4M8 15l4 4 4-4"/>',
  };
  const s = (n) => `<svg viewBox="0 0 24 24" aria-hidden="true">${ic[n]}</svg>`;
  const seed = () => [
    { id: "gh", acct: "G", name: "GitHub", ini: "G", subj: "Your GitHub sign-in code", t: "10:26 PM", unread: true, code: "482913", late: true, verified: "github.com", addr: "noreply@github.com",
      body: ["Here is your GitHub sign-in code: 482913", "It expires in 10 minutes. If you didn't try to sign in, you can ignore this mail."] },
    { id: "mara", acct: "i", name: "Mara Lindqvist", ini: "ML", subj: "Studio visit on Thursday", t: "10:09 PM", unread: true, addr: "mara@studio.example",
      date: "Thu, Dec 10 at 10:00 AM", att: "floor-plan.pdf", body: ["Hi! Thursday at 10 works for us. I'll send the floor plan before then. Shall we meet at the entrance?"] },
    { id: "kenji", acct: "i", name: "Kenji Watanabe", ini: "KW", subj: "Invitation: Design review", t: "9:57 PM", unread: true, addr: "kenji@atelier.example",
      date: "Fri, Dec 11 at 2:00 PM", body: ["Kenji invited you to Design review, Friday 2–3 PM in the studio."] },
    { id: "db", acct: "G", name: "Deutsche Bahn", ini: "DB", subj: "Ihre Fahrkarte: Hamburg → Berlin", t: "9:23 PM", addr: "buchung@bahn.example",
      body: ["Gute Reise! Ihre Fahrkarte für den 17. Dezember liegt im Anhang."] },
    { id: "lumen", acct: "G", name: "Lumen Bank", ini: "LB", subj: "Unusual sign-in: confirm your account", t: "8:52 PM", unread: true, addr: "security@lumen-bank-verify.example", scam: true,
      body: ["Dear customer, we noticed an unusual sign-in. Please confirm your details within 24 hours to avoid suspension."] },
    { id: "jo", acct: "i", name: "Jo Okafor", ini: "JO", subj: "Re: Photos from the weekend", t: "7:17 PM", addr: "jo@okafor.example", body: ["These came out so well. Sending the rest tonight."] },
    { id: "lucia", acct: "i", name: "Lucía Fernández", ini: "LF", subj: "¿Cena el viernes?", t: "Yesterday", addr: "lucia@casa.example", body: ["¡Hola! ¿Te apetece cenar el viernes en casa? Hago paella. A las ocho, ¿te va bien?"] },
    { id: "ember", acct: "G", name: "Ember Coffee", ini: "EC", subj: "Your order has shipped", t: "Yesterday", addr: "orders@ember.example", body: ["Your order #4471 is on its way and should arrive on Friday."] },
  ];
  let mails, st;
  const reset = () => { mails = seed(); st = { sel: null, copied: false, arrived: false }; root.classList.remove("open", "composing"); };

  root.innerHTML = `
    <div class="device-box"><div class="device" role="group" aria-label="A working demo of Inbox on iPhone with made-up mail"><div class="screen">
      <div class="status"><span>9:41</span><b class="sicons"><svg class="sig" viewBox="0 0 18 12" aria-hidden="true"><rect x="0" y="8" width="3" height="4" rx="1"/><rect x="5" y="5.5" width="3" height="6.5" rx="1"/><rect x="10" y="3" width="3" height="9" rx="1"/><rect x="15" y="0" width="3" height="12" rx="1"/></svg><svg class="pwifi" viewBox="0 0 24 18" aria-hidden="true"><path d="M2.5 6.2a14 14 0 0 1 19 0"/><path d="M5.8 9.6a9.3 9.3 0 0 1 12.4 0"/><path d="M9 13a4.6 4.6 0 0 1 6 0"/><circle cx="12" cy="16" r="1.6"/></svg><i></i></b></div>
      <div class="island" aria-hidden="true">
        <div class="isl-full"><div class="bh"><svg class="logo" viewBox="0 0 1024 1024" aria-hidden="true"><rect width="1024" height="1024" rx="230" style="fill:var(--logo-bg);stroke:none"/><path transform="translate(200 296) scale(1.2)" style="fill:var(--logo-fg);stroke:none" d="M520 88v184c0 48.6-39.4 88-88 88H88c-48.6 0-88-39.4-88-88V88C0 39.4 39.4 0 88 0h344c48.6 0 88 39.4 88 88zM431.92 62.31 260 188.89 88.08 62.31c-7.56-5.57-18.2-3.95-23.77 3.61-5.57 7.56-3.95 18.2 3.61 23.77l182 134c6 4.41 14.16 4.41 20.16 0l182-134c7.56-5.57 9.18-16.21 3.61-23.77-5.57-7.56-16.21-9.18-23.77-3.61z"/></svg><span>GitHub · Sign-in code</span><em>now</em></div>
          <div class="bc">482913</div><div class="ba"><button data-bcopy>Copy Code</button><button data-bclose>Delete</button></div></div>
        <div class="isl-mini"><span class="isl-check">✓</span><span>Copied</span></div>
      </div>
      <div class="view list">
        <h4>Inbox</h4><div class="sub"></div>
        <div class="pchips"><span class="on">All</span><span>i</span><span>G</span></div>
        <div class="prows"></div>
        <div class="tabbar glass" aria-hidden="true"><div class="lens"><div class="lens-in"></div></div><span class="on">${s("tray")}Mail</span><span>${s("cal")}Calendar</span><span>${s("hash")}Codes</span></div>
      </div>
      <div class="view msg" aria-live="polite"></div>
      <div class="sheet">
        <div class="sheet-top"><button class="cancel glass" data-cancel>Cancel</button><b>Re: Studio visit on Thursday</b><button class="send" data-send aria-label="Send">${s("up")}</button></div>
        <div class="scard"><div class="field"><span>From</span><em>you@icloud.com ${s("updown")}</em></div>
          <div class="field"><span>To</span>Mara Lindqvist &lt;mara@studio.example&gt;<small>Cc</small></div>
          <div class="field">Re: Studio visit on Thursday</div></div>
        <div class="scard body"><div class="typed"></div>
          <div class="quote">On Dec 6, 2026 at 10:09 PM, Mara Lindqvist wrote:<br>&gt; Hi! Thursday at 10 works for us. I'll send the floor plan before then. Shall we meet at the entrance?</div></div>
      </div>
      <div class="ptoast glass" role="status"><span></span><button hidden>Undo</button><i></i></div>
      <div class="touch" aria-hidden="true"></div>
    </div></div></div>
    <div class="pcaption"></div>`;
  const $ = (q) => root.querySelector(q);
  const rows = $(".prows"), msg = $(".view.msg"), toast = $(".ptoast"), touch = $(".touch"), island = $(".island"), typed = $(".typed");
  const find = (id) => mails.find((m) => m.id === id);
  // The phone is drawn at its real size in points and shown smaller.
  const k = () => { const sc = root.querySelector(".screen"); return sc.getBoundingClientRect().width / sc.offsetWidth || 1; };

  function list(enter) {
    const shown = mails.filter((m) => !m.gone && (!m.late || st.arrived));
    // As in the app: what's snoozed and what's scheduled, above the mail.
    rows.innerHTML = `<div class="pinfo">${s("snooze")}<b>1 snoozed mail</b><small>Next back: Mon, Dec 7 at 8:00 AM</small>${s("chev")}</div>
      <div class="pinfo">${s("clock")}<b>1 scheduled mail</b><small>Next: Mon, Dec 7 at 8:00 AM</small>${s("chev")}</div>` + shown.map((m) => `
      <div class="prow-wrap${m.id === enter ? " new" : ""}" data-wrap="${m.id}">
        <div class="swipe-bg"><span>${s("trash")}Trash</span></div>
        <div class="prow${m.unread ? " unread" : ""}" data-id="${m.id}" role="button" tabindex="0">
          <i class="dot"></i><div class="pav">${m.ini}<em>${m.acct}</em></div>
          <b>${m.name}</b><time>${m.t}</time><div class="ps">${m.subj}</div>
          ${m.code ? `<span class="pcode${st.copied ? " copied" : ""}">${m.code.slice(0, 3)} ${m.code.slice(3)}<button data-copy>${st.copied ? "Copied" : "Copy"}</button></span>` : ""}
        </div></div>`).join("");
    const n = shown.filter((m) => m.unread).length;
    $(".sub").textContent = `${n ? n + " unread · " : ""}updated just now`;
  }
  function open(id) {
    const m = find(id); if (!m) return;
    st.sel = id; m.unread = false;
    msg.innerHTML = `
      <div class="topbar"><button class="circle glass" data-back aria-label="Back">${s("back")}</button><span></span></div>
      <div class="page2"><h5>${m.subj}</h5>
        <div class="mfrom"><div class="pav">${m.ini}</div><div><b>${m.name}</b><small>${m.addr} · ${m.acct === "G" ? "Gmail" : "iCloud"} · ${m.t}</small></div></div>
        ${m.verified ? `<div class="vchip">${s("shield")}Verified · ${m.verified}</div>` : ""}
        ${m.scam ? `<div class="mwarn"><b>⚠ This mail may not be from who it says</b>It's signed “Lumen Bank”, but comes from lumen-bank-verify.example.</div>` : ""}
        ${m.code ? `<div class="mcode${st.copied ? " copied" : ""}"><small>Found in this message</small><div>${m.code.slice(0, 3)} ${m.code.slice(3)}</div><button data-copy>${st.copied ? "Copied" : "Copy code"}</button><small>Leaves the clipboard after 90 seconds.</small></div>` : ""}
        ${m.date ? `<div class="mdate">${s("dcal")}<span>A date in this…</span><b>${m.date}</b></div>` : ""}
        ${m.body.map((p) => `<p>${p}</p>`).join("")}
        ${m.att ? `<div class="matt"><div>${s("clip")}${m.att}</div><span>${s("sign")}</span></div>` : ""}</div>
      <div class="mtools"><div class="capsule glass"><button data-archive aria-label="Archive">${s("archive")}</button><button data-archive="trash" aria-label="Delete">${s("trash")}</button></div>
        <button class="circle glass" data-reply aria-label="Reply">${s("reply")}</button></div>`;
    root.classList.add("open"); list();
  }
  const back = () => { root.classList.remove("open"); st.sel = null; };

  let tt;
  function say(text, ms, undo) {
    toast.querySelector("span").textContent = text;
    const u = toast.querySelector("button"); u.hidden = !undo; u.onclick = () => { undo(); toast.classList.remove("show"); };
    const bar = toast.querySelector("i"); bar.classList.remove("run"); void bar.offsetWidth; bar.style.setProperty("--t", ms + "ms"); bar.classList.add("run");
    toast.classList.add("show"); clearTimeout(tt); tt = setTimeout(() => toast.classList.remove("show"), ms);
  }
  // Expanded → a small "Copied" pill → back to the plain island.
  function copiedIsland() {
    island.classList.remove("expanded"); island.classList.add("compact");
    setTimeout(() => island.classList.remove("compact"), 1800);
  }
  const act = {
    copy() { st.copied = true; list(); if (st.sel) open(st.sel); navigator.clipboard?.writeText("482913").catch(() => {}); say("Copied · the clipboard forgets it in 90 s", 2600); },
    // From the open mail (Archive or Delete), or a row swiped away (always the Trash).
    remove(id, trash) {
      const m = find(id || st.sel); if (!m) return;
      if (!id) back();
      setTimeout(() => {
        const w = rows.querySelector(`[data-wrap="${m.id}"]`);
        w?.classList.add("gone");
        setTimeout(() => { m.gone = true; list(); say(trash ? "Moved to the Trash" : "Archived", 3000, () => { m.gone = false; list(); }); }, 330);
      }, id ? 120 : 380);
    },
    compose(text) { typed.textContent = text || ""; root.classList.add("composing"); },
    send() {
      root.classList.remove("composing");
      say("Sending to Mara Lindqvist", 5000, () => { act.compose(typed.textContent); });
    },
  };

  root.addEventListener("click", (e) => {
    const t = e.target.closest("button, .prow"); if (!t) return;
    const d = t.dataset;
    if (d.bcopy !== undefined) { e.stopPropagation(); act.copy(); copiedIsland(); st.arrived = true; list("gh"); }
    else if (d.copy !== undefined) { e.stopPropagation(); act.copy(); }
    else if (d.bclose !== undefined) { island.classList.remove("expanded"); st.arrived = true; list("gh"); }
    else if (d.back !== undefined) back();
    else if (d.archive !== undefined) act.remove(null, d.archive === "trash");
    else if (d.reply !== undefined) act.compose("Thursday at 10 is perfect. See you at the entrance!");
    else if (d.compose !== undefined) act.compose("");
    else if (d.cancel !== undefined) root.classList.remove("composing");
    else if (d.send !== undefined) act.send();
    else if (d.id && !swiped) open(d.id);
  });

  // Swipe a row left to delete it, as on the phone: the red grows with the swipe.
  function pull(r, dx, animate) {
    const w = r.parentNode;
    r.classList.toggle("drag", !animate); w.classList.toggle("dragging", !animate); w.classList.toggle("swiping", !!dx);
    r.style.transform = dx ? `translateX(${dx}px)` : "";
    w.style.setProperty("--rev", -dx + "px");
  }
  const swipeAway = (r) => { pull(r, -r.offsetWidth, true); act.remove(r.dataset.id, true); };
  let drag = null, swiped = false;
  root.addEventListener("pointerdown", (e) => {
    const r = e.target.closest(".prow"); swiped = false;
    if (r && !e.target.closest("button")) drag = { r, x: e.clientX, dx: 0, k: k() };
  });
  root.addEventListener("pointermove", (e) => {
    if (!drag) return;
    drag.dx = Math.min(0, (e.clientX - drag.x) / drag.k);
    if (drag.dx < -6) { swiped = true; pull(drag.r, drag.dx, false); }
  });
  const end = () => {
    if (!drag) return;
    const { r, dx } = drag; drag = null;
    if (dx < -110) swipeAway(r); else pull(r, 0, true);
  };
  root.addEventListener("pointerup", end); root.addEventListener("pointercancel", end);

  // Liquid Glass on the tab bar: what's behind it, bent at the rim and fringed with colour.
  const bar = $(".tabbar"), lensIn = bar.querySelector(".lens-in"), M = 40;
  function lensFilter() {
    const w = bar.offsetWidth, h = bar.offsetHeight, W = w + 2 * M, H = h + 2 * M, r = h / 2, bevel = 22;
    const c = document.createElement("canvas"); c.width = W; c.height = H;
    const g = c.getContext("2d"), img = g.createImageData(W, H);
    // Signed distance to the bar's rounded edge (negative inside).
    const sd = (x, y) => {
      const qx = Math.abs(x - M - w / 2) - (w / 2 - r), qy = Math.abs(y - M - h / 2) - (h / 2 - r);
      return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
    };
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
      const i = (y * W + x) * 4, d = -sd(x + .5, y + .5);
      let dx = 0, dy = 0;
      if (d > 0 && d < bevel) {
        // Toward the rim the glass curves away: light from further out is bent in.
        const t = 1 - d / bevel, m = t * t * (3 - 2 * t);
        const nx = sd(x + 1.5, y + .5) - sd(x - .5, y + .5), ny = sd(x + .5, y + 1.5) - sd(x + .5, y - .5), n = Math.hypot(nx, ny) || 1;
        dx = nx / n * m; dy = ny / n * m;
      }
      img.data[i] = 128 + 127 * dx; img.data[i + 1] = 128 + 127 * dy; img.data[i + 2] = 128; img.data[i + 3] = 255;
    }
    g.putImageData(img, 0, 0);
    const S = 34, ns = "http://www.w3.org/2000/svg";
    const map = (sc, res) => `<feDisplacementMap in="SourceGraphic" in2="map" scale="${sc}" xChannelSelector="R" yChannelSelector="G" result="${res}"/>`;
    const svg = document.createElementNS(ns, "svg");
    svg.setAttribute("width", "0"); svg.setAttribute("height", "0"); svg.style.position = "absolute";
    svg.innerHTML = `<filter id="lg-bar" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB">
      <feImage href="${c.toDataURL()}" x="0" y="0" width="${W}" height="${H}" preserveAspectRatio="none" result="map"/>
      ${map(S * 1.12, "r")}${map(S, "g")}${map(S * .88, "b")}
      <feColorMatrix in="r" type="matrix" values="1 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 1 0" result="rr"/>
      <feColorMatrix in="g" type="matrix" values="0 0 0 0 0  0 1 0 0 0  0 0 0 0 0  0 0 0 1 0" result="gg"/>
      <feColorMatrix in="b" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 1 0 0  0 0 0 1 0" result="bb"/>
      <feBlend in="rr" in2="gg" mode="screen" result="rg"/><feBlend in="rg" in2="bb" mode="screen"/></filter>`;
    root.appendChild(svg);
    lensIn.style.cssText = `left:${-M}px;top:${-M}px;width:${w + 2 * M}px;height:${h + 2 * M}px`;
  }
  // The copy follows the rows: scrolling, swipes, mail coming and going.
  let lensQueued = false;
  function syncLens() {
    if (lensQueued) return; lensQueued = true;
    // A timer, not an animation frame: WebKit pauses those while the page isn't painted.
    setTimeout(() => {
      lensQueued = false;
      const z = k(), rr = rows.getBoundingClientRect(), br = bar.getBoundingClientRect();
      const left = (rr.left - br.left) / z + M, top = (rr.top - br.top) / z + M - rows.scrollTop;
      lensIn.innerHTML = `<div class="lens-rows" style="left:${left}px;top:${top}px;width:${rows.clientWidth}px">${rows.innerHTML.replace(/data-(id|wrap|copy)=/g, "data-lens-$1=")}</div>`;
    }, 16);
  }
  lensFilter();
  new MutationObserver(syncLens).observe(rows, { childList: true, subtree: true, attributes: true, attributeFilter: ["style", "class"] });
  rows.addEventListener("scroll", syncLens, { passive: true });
  new MutationObserver(syncLens).observe(root, { attributes: true, attributeFilter: ["class"] });

  // Tour
  const cap = $(".pcaption");
  const tour = { on: false, cancel: [] };
  const wait = (ms) => new Promise((ok, no) => { const t = setTimeout(ok, ms); tour.cancel.push(() => { clearTimeout(t); no("stop"); }); });
  const scr = $(".screen");
  async function tapAt(sel, fn) {
    const el = root.querySelector(sel); if (!el) return;
    const a = el.getBoundingClientRect(), b = scr.getBoundingClientRect(), z = k();
    touch.classList.add("on"); touch.style.transform = `translate(${(a.left - b.left + a.width / 2) / z}px, ${(a.top - b.top + a.height / 2) / z}px)`;
    await wait(700); touch.classList.remove("tap"); void touch.offsetWidth; touch.classList.add("tap"); await wait(150);
    fn(); await wait(250);
  }
  async function type(text) { typed.textContent = ""; for (const ch of text) { typed.textContent += ch; await wait(38); } }
  async function swipeRow(id) {
    const r = rows.querySelector(`[data-id="${id}"]`); if (!r) return;
    const a = r.getBoundingClientRect(), b = scr.getBoundingClientRect(), y = (a.top - b.top + a.height / 2) / k();
    const x0 = scr.offsetWidth - 50;
    touch.classList.add("on"); touch.style.transform = `translate(${x0}px, ${y}px)`; await wait(750);
    // Finger and row move together, frame by frame, then let go past the threshold.
    touch.classList.add("follow");
    const span = r.offsetWidth * 0.62, frames = 40;
    for (let i = 1; i <= frames; i++) {
      const dx = -span * (1 - Math.pow(1 - i / frames, 3));
      pull(r, dx, false); touch.style.transform = `translate(${x0 + dx}px, ${y}px)`;
      await wait(16); // the tour's own timer: a tap stops the swipe halfway, not after
    }
    touch.classList.remove("follow", "on"); await wait(120);
    swipeAway(r); await wait(400);
  }
  const steps = [
    ["<b>A code arrives</b> in the Dynamic Island, with Copy Code right there.", async () => {
      await wait(400); island.classList.add("expanded"); await wait(1700);
      await tapAt("[data-bcopy]", () => { st.copied = true; copiedIsland(); navigator.clipboard?.writeText("482913").catch(() => {}); });
      touch.classList.remove("on"); await wait(700); st.arrived = true; list("gh"); await wait(2200);
    }],
    ["<b>Open a mail</b>, and reply with a tap.", async () => {
      await tapAt('[data-id="mara"]', () => open("mara")); await wait(1400);
      await tapAt("[data-reply]", () => act.compose("")); await wait(500);
      await type("Thursday at 10 is perfect. See you at the entrance!"); await wait(500);
    }],
    ["<b>Undo send</b> gives you a few seconds to take it back.", async () => {
      await tapAt("[data-send]", act.send); await wait(2400); back(); await wait(1600);
    }],
    ["<b>Swipe to delete.</b> Undo is right there if you didn't mean it.", async () => { await swipeRow("db"); await wait(2600); }],
  ];
  async function play() {
    stop(); reset(); list(); tour.on = true;
    try {
      for (;;) {
        for (const [c, f] of steps) { cap.innerHTML = c; await wait(500); await f(); }
        await wait(1000); stop(); tour.on = true; reset(); list();
          }
    } catch { /* stopped */ }
  }
  function stop(person) {
    tour.cancel.forEach((c) => c()); tour.cancel = [];
    if (!tour.on) return;
    tour.on = false; touch.classList.remove("on", "follow");
    if (person) {
      island.classList.remove("expanded", "compact"); st.arrived = true; list();
      cap.innerHTML = "<b>Your turn.</b> Tap a mail, swipe one left, or write a reply. <button class=\"replay\" data-play>Play again</button>";
    }
  }
  $(".device").addEventListener("pointerdown", () => stop(true), true);
  cap.addEventListener("click", (e) => { if (e.target.closest("[data-play]")) play(); });

  reset();
  syncLens();
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
    st.arrived = true; list(); cap.innerHTML = "Tap a mail, swipe one left, or write a reply. Everything here is made up.";
  } else {
    list();
    const io = new IntersectionObserver((es) => { if (es[0].isIntersecting) { io.disconnect(); play(); } }, { threshold: 0.5 });
    io.observe(root);
  }
})();
