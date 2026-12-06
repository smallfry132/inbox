// The live demo: a working copy of Inbox's Mac window with made-up mail (the app's own
// INBOX_DEMO data). Plays a short tour until someone clicks; then it's theirs to use.
(() => {
  const root = document.getElementById("demo");
  if (!root) return;

  const icon = {
    inbox: '<path d="M3 13h5l1.5 2.5h5L16 13h5M3 13l2.5-7h13L21 13v6H3z"/>',
    sent: '<path d="M21 3 3 10.5l7 2.5 2.5 7z"/><path d="m10 13 4-4"/>',
    archive: '<rect x="3" y="4" width="18" height="5" rx="1.5"/><path d="M5 9v10h14V9M10 13h4"/>',
    junk: '<path d="M4 6h16l-2 14H6zM9 6V4h6v2M9 11l6 5M15 11l-6 5"/>',
    trash: '<path d="M4 7h16M10 7V4h4v3M6 7l1 13h10l1-13M10 11v6M14 11v6"/>',
    cal: '<rect x="3.5" y="5" width="17" height="15" rx="2.5"/><path d="M3.5 10h17M8 3v4M16 3v4"/>',
    flag: '<path d="M5 21V4h11l-2 4 2 4H5"/>',
    reply: '<path d="M10 6 4 12l6 6M4 12h10a6 6 0 0 1 6 6"/>',
    search: '<circle cx="11" cy="11" r="6"/><path d="m20 20-4.5-4.5"/>',
    shield: '<path d="M12 3 5 6v6c0 4.5 3 7.5 7 9 4-1.5 7-4.5 7-9V6z"/><path d="m9 12 2 2 4-4"/>',
    warn: '<path d="M12 4 2.5 20h19z"/><path d="M12 10v4M12 17v.5"/>',
    eye: '<path d="M3 3l18 18M10.6 6.1A9.6 9.6 0 0 1 12 6c5 0 8.5 4 9.5 6a12 12 0 0 1-2.6 3.4M6.4 7.6C4.5 8.9 3.2 10.6 2.5 12c1 2 4.5 6 9.5 6 1.5 0 2.9-.4 4.1-1"/>',
    clip: '<path d="m20 11-8 8a5 5 0 0 1-7-7l8.5-8.5a3.3 3.3 0 0 1 4.7 4.7L9.7 16.7a1.7 1.7 0 0 1-2.4-2.4L15 6.6"/>',
    back: '<path d="m15 5-7 7 7 7"/>',
    cursor: '<path d="M4 2v17l4.5-4.2 3 6.7 3-1.4-3-6.6H18z"/>',
  };
  const svg = (name) => `<svg viewBox="0 0 24 24" aria-hidden="true">${icon[name]}</svg>`;

  const now = Date.now();
  const nextThursday = (() => { const d = new Date(); d.setDate(d.getDate() + ((4 - d.getDay() + 7) % 7 || 7)); return d; })();
  const fmtDay = (d) => d.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" });

  const seed = () => [
    { id: "gh", acct: "G", name: "GitHub", email: "noreply@github.com", subject: "[GitHub] Your sign-in code", min: 0, unread: true,
      code: "482913", verified: "github.com", late: true,
      body: ["Here is your GitHub sign-in code:", "482913", "It expires in 10 minutes. If you didn't try to sign in, you can ignore this mail."] },
    { id: "mara", acct: "i", name: "Mara Lindqvist", email: "mara@lindqvist-studio.example", subject: "Studio visit on Thursday", min: 14, unread: true,
      date: fmtDay(nextThursday), files: ["floor-plan.pdf"],
      body: ["Hi Alex,", "Thursday at 10 works for us. I'll bring the floor plan, and Jo can show you the workshop.", "Shall we meet at the entrance on Harbour Street?", "Mara"] },
    { id: "scam", acct: "G", name: "Lumen Bank", email: "security@lumen-bank-verify.example", subject: "Unusual sign-in: confirm your account", min: 38, unread: true,
      scam: ["It's signed “Lumen Bank”, but comes from lumen-bank-verify.example, not from Lumen Bank.",
             "A link reads “lumenbank.example” but goes to lumen-bank-verify.example."],
      body: ["Dear customer,", "We noticed an unusual sign-in to your account. Please confirm your details within 24 hours to avoid suspension.", "Confirm at lumenbank.example"] },
    { id: "lucia", acct: "i", name: "Lucía Fernández", email: "lucia.fernandez@example.es", subject: "¿Cena el viernes?", min: 44, unread: true,
      lang: "Spanish",
      body: ["¡Hola Alex!", "¿Te apetece cenar el viernes en casa? Hago paella y vienen Marta y Jo. A las ocho, ¿te va bien?", "Un abrazo,\nLucía"],
      english: ["Hi Alex!", "Do you fancy dinner at ours on Friday? I'm making paella and Marta and Jo are coming. At eight, does that work for you?", "Hugs,\nLucía"] },
    { id: "nord", acct: "G", name: "Nordbahn", email: "tickets@nordbahn.example", subject: "Your ticket: Hamburg → Berlin, 17 Dec", min: 52, verified: "nordbahn.example",
      files: ["ticket-ICE1009.pdf"], body: ["Have a good trip!", "ICE 1009 · Wed 17 Dec · Hamburg Hbf 08:24 → Berlin Hbf 10:05 · Coach 7, seat 64", "Your ticket is attached."] },
    { id: "jo", acct: "i", name: "Jo Okafor", email: "jo.okafor@example.org", subject: "Re: Photos from the weekend", min: 95, unread: true,
      files: ["lake.jpg", "dinner.jpg"], body: ["These came out so well! The one at the lake is my favourite. Sending the rest tonight."] },
    { id: "fn", acct: "G", name: "Field Notes", email: "letters@fieldnotes.example", subject: "Five small habits for a calmer inbox", min: 180, verified: "fieldnotes.example", letter: true },
    { id: "air", acct: "G", name: "Northwind Air", email: "trips@northwind-air.example", subject: "Your flight to Lisbon · NW 482", min: 240, verified: "northwind-air.example",
      date: "Mon, Jan 12", dateLabel: "Flight NW 482, 07:15", files: ["boarding-pass.pdf"],
      body: ["Your booking is confirmed.", "NW 482 · Monday 12 January · Hamburg 07:15 → Lisbon 10:05 · Seat 14A", "Check-in opens 24 hours before departure."] },
    { id: "priya", acct: "i", name: "Priya Natarajan", email: "priya.n@example.net", subject: "Dinner on Saturday?", min: 300, flag: true,
      body: ["We're having a small dinner on Saturday around 7. Would love for you to come. Bring nothing but yourself!"] },
    { id: "hanna", acct: "G", name: "Hanna Becker", email: "hanna.becker@example.de", subject: "Wohnungsbesichtigung am Samstag", min: 600,
      lang: "German",
      body: ["Hallo Alex,", "die Besichtigung ist am Samstag um 11 Uhr. Bring bitte deinen Ausweis mit, der Vermieter möchte ihn kurz sehen.", "Viele Grüße\nHanna"],
      english: ["Hi Alex,", "The viewing is on Saturday at 11. Please bring your ID, the landlord would like to see it briefly.", "Best wishes\nHanna"] },
    { id: "paper", acct: "i", name: "Paperline", email: "sign@paperline.example", subject: "Your lease is ready to sign", min: 1300, verified: "paperline.example",
      files: ["lease-agreement.pdf"], sign: true,
      body: ["Your lease for Harbour Street 12 is ready. Please sign and send it back by Friday."] },
    { id: "kenji", acct: "i", name: "Kenji Watanabe", email: "kenji@watanabe-design.example", subject: "Design review · Wed 17 Dec, 15:00 Tokyo", min: 1560,
      body: ["Hi Alex, can we do the review on Wednesday 17 December at 15:00 Tokyo time? I'll send an invite."] },
    { id: "ember", acct: "G", name: "Ember Coffee", email: "hello@embercoffee.example", subject: "Your order has shipped", min: 1800,
      body: ["Your order #4471 is on its way and should arrive on Friday."] },
    { id: "gym", acct: "i", name: "Harbour Gym", email: "info@harbourgym.example", subject: "New winter class schedule", min: 3000,
      body: ["The winter schedule starts on 5 January. Yoga moves to Tuesdays and Thursdays at 7."] },
    { id: "alma", acct: "G", name: "Alma Reyes", email: "alma.reyes@example.com", subject: "Notes from today's call", min: 3240,
      body: ["Thanks for the call! Notes are below. Next step: a first draft by Friday."] },
    { id: "tomas", acct: "i", name: "Tomas Berg", email: "tomas@example.org", subject: "Book recommendation", min: 4500,
      body: ["You have to read The Overstory. I'll lend you my copy."] },
  ];

  let mails, state;
  function reset() {
    mails = seed();
    state = { sel: null, acct: "all", copied: false, images: false, added: new Set(), arrived: false, translated: {}, view: "mail", calMode: "week" };
  }

  const when = (min) => {
    const d = new Date(now - min * 60000);
    if (min < 60 * 12) return d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
    if (min < 60 * 36) return "Yesterday";
    return d.toLocaleDateString("en-US", { weekday: "short" });
  };
  const initials = (n) => n.split(" ").map((w) => w[0]).slice(0, 2).join("");
  const label = { G: "Gmail", i: "iCloud" };
  const find = (id) => mails.find((m) => m.id === id);
  const shown = () => mails.filter((m) => !m.gone && (!m.late || state.arrived) && (state.acct === "all" || m.acct === state.acct));

  root.innerHTML = `
    <div class="mac-fit"><div class="mac-box"><div class="mac"><div class="mac-scr">
    <div class="menubar" aria-hidden="true"><b>Inbox</b><span>File</span><span>Edit</span><span>View</span><span>Mailbox</span><span>Message</span><span>Window</span><span>Help</span><span class="mb-right"><svg class="wifi" viewBox="0 0 24 24" aria-hidden="true"><path d="M2.5 9.2a14 14 0 0 1 19 0"/><path d="M5.6 12.4a9.5 9.5 0 0 1 12.8 0"/><path d="M8.7 15.6a5 5 0 0 1 6.6 0"/><circle cx="12" cy="19" r="1.4"/></svg><span class="batt"><i></i></span><button class="cc-btn" data-cc aria-label="Control Center"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="2.5" y="4.5" width="19" height="6.5" rx="3.25"/><circle cx="17.5" cy="7.75" r="1.7"/><rect x="2.5" y="13" width="19" height="6.5" rx="3.25"/><circle cx="6.5" cy="16.25" r="1.7"/></svg></button><em>Sun 6 Dec 9:41</em></span></div>
    <div class="notch" aria-hidden="true"></div>
    <div class="cc" aria-label="Control Center">
      <div class="cc-tile cc-net">
        <div class="cc-row"><span class="cc-dot on"><svg class="wifi" viewBox="0 0 24 24" aria-hidden="true"><path d="M2.5 9.2a14 14 0 0 1 19 0"/><path d="M5.6 12.4a9.5 9.5 0 0 1 12.8 0"/><path d="M8.7 15.6a5 5 0 0 1 6.6 0"/><circle cx="12" cy="19" r="1.4"/></svg></span><div><b>Wi-Fi</b><small>Home</small></div></div>
        <div class="cc-row"><span class="cc-dot on"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="m7 7 10 10-5 4V3l5 4L7 17"/></svg></span><div><b>Bluetooth</b><small>On</small></div></div>
        <div class="cc-row"><span class="cc-dot on"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="2"/><path d="M8 16a6 6 0 1 1 8 0"/><path d="M5.2 18.8a10 10 0 1 1 13.6 0"/></svg></span><div><b>AirDrop</b><small>Contacts Only</small></div></div>
      </div>
      <div class="cc-side">
        <div class="cc-tile cc-row"><span class="cc-dot"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/></svg></span><div><b>Focus</b></div></div>
        <div class="cc-tile cc-row"><span class="cc-dot"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="4" width="18" height="12" rx="2"/><rect x="9" y="11" width="12" height="9" rx="2"/></svg></span><div><b>Screen Mirroring</b></div></div>
      </div>
      <div class="cc-tile cc-slide"><b>Display</b><div class="cc-bar"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg><i style="--v:72%"></i></div></div>
      <div class="cc-tile cc-slide"><b>Sound</b><div class="cc-bar"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 9h4l5-4v14l-5-4H4z"/><path d="M16.5 8.5a5 5 0 0 1 0 7M19 6a8.5 8.5 0 0 1 0 12"/></svg><i style="--v:45%"></i></div></div>
    </div>
    <div class="win" role="group" aria-label="A working demo of Inbox with made-up mail">
      <aside class="side">
        <div class="lights" aria-hidden="true"><i></i><i></i><i></i></div>
        <div class="chips">
          <button data-acct="all" aria-pressed="true">All</button>
          <button data-acct="i" aria-pressed="false" aria-label="iCloud">i</button>
          <button data-acct="G" aria-pressed="false" aria-label="Gmail">G</button>
        </div>
        <div class="folders">
          <button data-folder="mail">${svg("inbox")}Inbox<b data-count></b></button>
          <div>${svg("sent")}Sent</div><div>${svg("archive")}Archive</div>
          <div>${svg("junk")}Junk</div><div>${svg("trash")}Trash</div><hr>
          <button data-folder="cal">${svg("cal")}Calendar</button>
        </div>
        <div class="foot">2 accounts · made-up mail</div>
      </aside>
      <section class="list">
        <header><div><b>All inboxes</b><small data-unread></small></div><div class="search">${svg("search")}Search</div></header>
        <div class="rows" role="list"></div>
      </section>
      <section class="reader" aria-live="polite"></section>
      <section class="cal" aria-label="Calendar"></section>
      <div class="toast" role="status"><span></span><button hidden>Undo</button><i></i></div>
    </div>
    <div class="cursor" aria-hidden="true">${svg("cursor")}</div>
    </div></div><div class="mac-base" aria-hidden="true"></div></div></div>
    <div class="under"><div class="steps" aria-hidden="true"></div><div class="caption"></div><button class="replay" hidden>Play the tour</button></div>`;

  const $ = (s) => root.querySelector(s);
  // A MacBook Air's screen (1470 × 956 points) with the window on it at its real size, the
  // whole Mac drawn at 1640 px wide and shown at the width there is.
  const fit = $(".mac-fit"), box = $(".mac-box"), screen = $(".mac-scr");
  new ResizeObserver(() => { const z = fit.clientWidth / 1640; box.style.transform = `scale(${z})`; fit.style.height = 1012 * z + "px"; }).observe(fit);
  const k = () => screen.getBoundingClientRect().width / screen.offsetWidth || 1;
  const rows = $(".rows"), reader = $(".reader"), toast = $(".toast"), cursor = $(".cursor");

  function renderList(enterId) {
    const list = shown();
    rows.innerHTML = list.map((m) => `
      <div class="row${m.unread ? " unread" : ""}${state.sel === m.id ? " sel" : ""}${m.id === enterId ? " new" : ""}" role="button" tabindex="0" data-id="${m.id}">
        <i class="dot"></i>
        <div class="who"><span class="acct" aria-hidden="true">${m.acct}</span><span>${m.name}</span></div>
        <time>${when(m.min)}</time>
        <div class="subj">${m.flag ? '<span class="flag">⚑</span>' : ""}${m.subject}</div>
        <span class="badge ${m.acct}">${label[m.acct]}</span>
        ${m.code ? `<span class="codechip${state.copied ? " copied" : ""}">${m.code}<button data-copy>${state.copied ? "Copied" : "Copy"}</button></span>` : ""}
      </div>`).join("");
    const unread = list.filter((m) => m.unread).length;
    $("[data-unread]").textContent = unread ? `${unread} unread` : "All read";
    $("[data-count]").textContent = unread || "";
    root.querySelectorAll(".chips button").forEach((b) => b.setAttribute("aria-pressed", b.dataset.acct === state.acct));
  }

  function renderReader() {
    const m = state.sel && find(state.sel);
    if (!m || m.gone) { reader.innerHTML = `<div class="empty">No mail selected</div>`; root.classList.remove("reading"); return; }
    let extra = "";
    if (m.code) extra += `<div class="card codecard"><small>Found in this message</small><div class="big">${m.code}</div>
      <span class="codechip${state.copied ? " copied" : ""}">${m.code}<button data-copy>${state.copied ? "Copied" : "Copy"}</button></span></div>`;
    if (m.scam) extra += `<div class="card warn"><b>${svg("warn")}This mail may not be from who it says</b><ul>${m.scam.map((s) => `<li>${s}</li>`).join("")}</ul>
      <small>Don't enter passwords or payment details from its links. If in doubt, open the site yourself.</small></div>`;
    const added = state.added.has(m.id);
    if (m.date) extra += `<div class="card datecard${added ? " added" : ""}">${svg("cal")}A date in this mail<button data-date>${added ? "✓ In your calendar" : m.date}</button></div>`;
    const tr = state.translated[m.id];
    if (m.lang) extra += `<div class="card tbar"><span class="tglyph" aria-hidden="true">文A</span><span>${tr ? `Translated from ${m.lang} on this Mac.` : `This mail is in ${m.lang}.`}</span>
      <em>Into English</em><button data-translate>${tr ? "Show Original" : "Translate"}</button></div>`;
    if (m.sign) extra += `<div class="card datecard">${svg("clip")}lease-agreement.pdf<button data-signhint>Sign and Reply</button></div>`;
    let body = ((tr ? m.english : m.body) || []).map((p) => `<p>${p.replace(/\n/g, "<br>")}</p>`).join("");
    if (m.letter) {
      if (!state.images) extra += `<div class="card imgbar">${svg("eye")}<span>Images from the web are off, so the sender can't see that you opened this.</span><button data-images>Load images</button></div>`;
      body = `<div class="letter"><div class="hero-img${state.images ? " loaded" : ""}">${state.images ? "" : "Blocked: image from fieldnotes.example"}</div>
        <h4>Five small habits for a calmer inbox</h4><p>Archive what's done, snooze what isn't due, and let the rest wait for the time you set aside for it.</p>
        <ol><li>Check mail at set times.</li><li>Archive, don't delete.</li><li>Leave one list a week.</li><li>Keep replies short.</li><li>Notifications for people only.</li></ol></div>`;
    }
    const files = m.files ? `<div class="files">${m.files.map((f) => `<span>${svg("clip")}${f}</span>`).join("")}</div>` : "";
    reader.innerHTML = `
      <div class="tools">
        <button class="back" data-back aria-label="Back">${svg("back")}</button>
        <button data-archive aria-label="Archive" title="Archive">${svg("archive")}</button>
        <button data-archive="trash" aria-label="Delete" title="Delete">${svg("trash")}</button>
        <button aria-label="Flag" title="Flag">${svg("flag")}</button><span class="sep"></span>
        <button aria-label="Reply" title="Reply">${svg("reply")}</button>
      </div>
      <div class="page${state.fresh === false ? "" : " enter"}">
        <h3>${m.subject}</h3>
        <div class="from"><div class="avatar">${initials(m.name)}</div>
          <div><b>${m.name}</b><small>${m.email} · ${when(m.min)}</small><small>To alex.rivera@${m.acct === "G" ? "gmail.com" : "icloud.com"}</small></div>
          ${m.verified ? `<span class="verified">${svg("shield")}Verified · ${m.verified}</span>` : ""}
        </div>${extra}${body}${files}
      </div>`;
    root.classList.add("reading");
  }

  // The calendar: this week (or the one with Mara's visit), what's planned, and what the mail suggests.
  const weekStart = (() => { const d = new Date(nextThursday); d.setHours(0, 0, 0, 0); d.setDate(d.getDate() - ((d.getDay() + 6) % 7)); return d; })();
  const events = [
    { day: 0, from: 9.5, len: 0.5, title: "Standup" },
    { day: 1, from: 12.5, len: 1, title: "Lunch with Alma" },
    { day: 2, from: 15, len: 1, title: "Team sync" },
    { day: 3, from: 10, len: 1.5, title: "Studio visit", where: "Harbour Street", from_mail: "mara", who: "Mara's mail" },
    { day: 4, from: 20, len: 2, title: "Dinner at Lucía's", from_mail: "lucia", who: "Lucía's mail" },
    { day: 5, from: 19, len: 2, title: "Dinner at Priya's" },
  ];
  const monthOnly = [
    { day: -5, from: 16, len: 1, title: "Dentist" },
    { day: 9, from: 15, len: 1, title: "Design review · Kenji" },
    { day: 10, from: 7, len: 1, title: "Yoga" },
    { day: 12, from: 19, len: 2, title: "Book club" },
    { day: 17, from: 18, len: 3, title: "Christmas Eve" },
  ];
  const dateOf = (i) => { const d = new Date(weekStart); d.setDate(d.getDate() + i); return d; };
  const H0 = 8, H1 = 23;
  const fmtH = (h) => `${Math.floor(h)}:${h % 1 ? "30" : "00"}`;
  const evLine = (e) => {
    const ghost = e.from_mail && !state.added.has(e.from_mail);
    return `<div class="agenda-ev${ghost ? " ghost" : ""}${e.from_mail && !ghost ? " new" : ""}"><time>${fmtH(e.from)}</time>
      <div><b>${e.title}</b><small>${ghost ? `Suggested from ${e.who}` : e.where || `${fmtH(e.from + e.len)}`}</small></div>
      ${ghost ? `<button data-add="${e.from_mail}">Add</button>` : ""}</div>`;
  };
  function renderCal() {
    const cal = $(".cal");
    const seg = `<div class="seg">${["next", "week", "month"].map((m) => `<button data-calmode="${m}" class="${state.calMode === m ? "on" : ""}">${m[0].toUpperCase() + m.slice(1)}</button>`).join("")}</div>`;
    if (state.calMode === "next") {
      const today = new Date(); today.setHours(0, 0, 0, 0);
      const offset = Math.round((today - weekStart) / 864e5);
      const list = [...events, ...monthOnly].filter((e) => e.day >= offset && e.day < offset + 14).sort((a, b) => a.day - b.day || a.from - b.from);
      const byDay = {};
      list.forEach((e) => (byDay[e.day] = byDay[e.day] || []).push(e));
      cal.innerHTML = `<header><b>Next 14 days</b>${seg}</header>
        <div class="agenda">${Object.keys(byDay).map(Number).sort((a, b) => a - b).map((d) => {
          const date = dateOf(d), rel = d - offset;
          const name = rel === 0 ? "Today" : rel === 1 ? "Tomorrow" : date.toLocaleDateString("en-US", { weekday: "long" });
          return `<section><h6>${name} <span>${date.toLocaleDateString("en-US", { month: "short", day: "numeric" })}</span></h6>${byDay[d].map(evLine).join("")}</section>`;
        }).join("")}</div>`;
      return;
    }
    if (state.calMode === "month") {
      const mid = dateOf(3), first = new Date(mid.getFullYear(), mid.getMonth(), 1);
      const gridStart = new Date(first); gridStart.setDate(1 - ((first.getDay() + 6) % 7));
      const all = [...events, ...monthOnly];
      const todayS = new Date().toDateString();
      const cells = [...Array(42)].map((_, i) => {
        const d = new Date(gridStart); d.setDate(gridStart.getDate() + i);
        const idx = Math.round((d - weekStart) / 864e5);
        const evs = all.filter((e) => e.day === idx && !(e.from_mail && !state.added.has(e.from_mail)));
        return `<button class="mcell${d.getMonth() !== mid.getMonth() ? " out" : ""}${d.toDateString() === todayS ? " today" : ""}" data-week="${idx}">
          <span>${d.getDate()}</span>${evs.map((e) => `<i class="${e.from_mail ? "new" : ""}">${e.title}</i>`).join("")}</button>`;
      }).join("");
      cal.innerHTML = `<header><b>${mid.toLocaleDateString("en-US", { month: "long", year: "numeric" })}</b>${seg}</header>
        <div class="mhead">${["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map((n) => `<span>${n}</span>`).join("")}</div>
        <div class="month">${cells}</div>`;
      return;
    }
    const days = [...Array(7)].map((_, i) => { const d = new Date(weekStart); d.setDate(d.getDate() + i); return d; });
    const today = new Date().toDateString();
    const fmt = (h) => `${Math.floor(h)}:${h % 1 ? "30" : "00"}`;
    cal.innerHTML = `
      <header><b>${weekStart.toLocaleDateString("en-US", { month: "long", year: "numeric" })}</b>${seg}</header>
      <div class="cal-days"><span></span>${days.map((d) => `<span class="${d.toDateString() === today ? "today" : ""}">${d.toLocaleDateString("en-US", { weekday: "short" })} <b>${d.getDate()}</b></span>`).join("")}</div>
      <div class="cal-grid" style="--rows:${H1 - H0}">
        <div class="hours">${[...Array(H1 - H0)].map((_, i) => `<span>${H0 + i}:00</span>`).join("")}</div>
        ${days.map((_, i) => `<div class="col">${events.filter((e) => e.day === i).map((e) => {
          const ghost = e.from_mail && !state.added.has(e.from_mail);
          // An hour or less: one line, title then time, so nothing is cut in half.
          return `<div class="ev${ghost ? " ghost" : ""}${e.from_mail && !ghost ? " new" : ""}${e.len <= 1 ? " short" : ""}" style="--from:${e.from - H0};--len:${e.len}">
            <b>${e.title}</b><small>${fmt(e.from)}${ghost ? ` · in ${e.who}` : e.where ? ` · ${e.where}` : ""}</small>
            ${ghost ? `<button data-add="${e.from_mail}">Add</button>` : ""}</div>`;
        }).join("")}</div>`).join("")}
      </div>`;
  }
  const render = (enterId) => {
    root.classList.toggle("cal-view", state.view === "cal");
    root.querySelectorAll("[data-folder]").forEach((b) => b.classList.toggle("on", b.dataset.folder === state.view));
    renderList(enterId); renderReader(); if (state.view === "cal") renderCal();
  };

  let toastTimer;
  function say(text, ms = 2600, undo) {
    toast.querySelector("span").textContent = text;
    const u = toast.querySelector("button");
    u.hidden = !undo; u.onclick = () => { undo(); toast.classList.remove("show"); };
    const bar = toast.querySelector("i");
    bar.classList.remove("run"); void bar.offsetWidth; bar.style.setProperty("--t", ms + "ms"); bar.classList.add("run");
    toast.classList.add("show");
    clearTimeout(toastTimer); toastTimer = setTimeout(() => toast.classList.remove("show"), ms);
  }

  // Actions, shared by people and the tour.
  const act = {
    open(id) { const m = find(id); if (!m) return; state.sel = id; state.view = "mail"; m.unread = false; render(); },
    folder(view) { state.view = view; render(); },
    add(id) { state.added.add(id); renderCal(); renderReader(); say(`Added to your calendar: ${id === "lucia" ? "Dinner at Lucía's, Friday 20:00" : "Studio visit, Thursday 10:00"}`, 2600); },
    copy() {
      state.copied = true; render();
      navigator.clipboard?.writeText("482913").catch(() => {});
      say("Copied. The clipboard forgets it in 90 seconds.", 3000);
    },
    images() { state.images = true; renderReader(); },
    date() { const m = find(state.sel); state.added.add(state.sel); renderReader(); say(`Added to your calendar: ${m.dateLabel || "Studio visit, 10:00"}`, 2600); },
    translate() {
      state.translated[state.sel] = !state.translated[state.sel];
      state.fresh = false; renderReader(); state.fresh = true;
      reader.querySelectorAll(".page p").forEach((p, i) => { p.style.animationDelay = i * 60 + "ms"; p.classList.add("swap"); });
    },
    archive(trash) {
      const m = find(state.sel); if (!m) return;
      const row = rows.querySelector(`[data-id="${m.id}"]`);
      row?.classList.add("leaving");
      setTimeout(() => {
        m.gone = true; const id = m.id; state.sel = null; render();
        say(trash ? "Moved to the Trash" : "Archived", 3200, () => { m.gone = false; state.sel = id; render(); });
      }, row ? 330 : 0);
    },
    account(a) { state.acct = a; if (state.sel && !shown().some((m) => m.id === state.sel)) state.sel = null; render(); },
    arrive() { state.arrived = true; renderList("gh"); },
  };

  // The menu bar's Control Center: opens and closes like the Mac's, a click anywhere else closes it.
  const cc = $(".cc");
  root.addEventListener("click", (e) => {
    if (e.target.closest("[data-cc]")) { cc.classList.toggle("open"); return; }
    if (!e.target.closest(".cc")) cc.classList.remove("open");
  }, true);
  root.addEventListener("click", (e) => {
    const t = e.target.closest("button, .row");
    if (!t || t.dataset.cc !== undefined) return;
    if (t.dataset.copy !== undefined) { e.stopPropagation(); act.copy(); }
    else if (t.dataset.images !== undefined) act.images();
    else if (t.dataset.date !== undefined) act.date();
    else if (t.dataset.folder) act.folder(t.dataset.folder);
    else if (t.dataset.calmode) { state.calMode = t.dataset.calmode; renderCal(); }
    else if (t.dataset.week !== undefined) { state.calMode = "week"; renderCal(); }
    else if (t.dataset.add) act.add(t.dataset.add);
    else if (t.dataset.translate !== undefined) act.translate();
    else if (t.dataset.signhint !== undefined) say("In the app, this opens the PDF to sign with your trackpad", 2600);
    else if (t.dataset.archive !== undefined) act.archive(t.dataset.archive === "trash");
    else if (t.dataset.back !== undefined) { state.sel = null; render(); }
    else if (t.dataset.acct) act.account(t.dataset.acct);
    else if (t.classList.contains("replay")) { play(); }
    else if (t.dataset.id) act.open(t.dataset.id);
  });
  root.addEventListener("keydown", (e) => {
    const row = e.target.closest(".row");
    if (row && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); act.open(row.dataset.id); }
  });

  // The tour: a pointer that does what a person would.
  const steps = [
    ["New mail arrives.", "<b>A code arrives.</b> Inbox finds it on your Mac, nothing is sent anywhere.", async () => { act.arrive(); await wait(1400); await click('[data-id="gh"] [data-copy]', act.copy); }],
    ["Scams", "<b>Scams are called out.</b> It names who the mail really comes from.", async () => { await click('[data-id="scam"]', () => act.open("scam")); }],
    ["Trackers", "<b>Trackers stay blocked</b> until you say so.", async () => { await click('[data-id="fn"]', () => act.open("fn")); await wait(1700); await click("[data-images]", act.images); }],
    ["Dates", "<b>Dates go to your calendar</b> in one click.", async () => { await click('[data-id="mara"]', () => act.open("mara")); await wait(1300); await click("[data-date]", act.date); await wait(1500); await click('[data-folder="cal"]', () => { state.calMode = "week"; act.folder("cal"); }); await wait(800); }],
    ["Translate", "<b>Mail in another language?</b> Translated on your Mac, nothing sent anywhere.", async () => { await click('[data-folder="mail"]', () => act.folder("mail")); await wait(600); await click('[data-id="lucia"]', () => act.open("lucia")); await wait(1500); await click("[data-translate]", act.translate); }],
    ["Archive", "<b>Done with it?</b> Archive, and undo if you change your mind.", async () => { await click("[data-archive]", () => act.archive(false)); }],
  ];
  const dots = $(".steps"); dots.innerHTML = steps.map(() => "<i></i>").join("");
  const caption = $(".caption"), replay = $(".replay");
  const wait = (ms) => new Promise((r, x) => { const t = setTimeout(r, ms); tour.cancel.push(() => { clearTimeout(t); x("stop"); }); });
  const tour = { running: false, cancel: [] };

  async function click(selector, fn) {
    const el = root.querySelector(selector);
    if (el && el.getClientRects().length) {
      const a = el.getBoundingClientRect(), b = screen.getBoundingClientRect(), z = k();
      cursor.classList.add("on");
      cursor.style.transform = `translate(${(a.left - b.left + Math.min(a.width / 2, 40 * z)) / z}px, ${(a.top - b.top + a.height / 2) / z}px)`;
      await wait(850);
      cursor.classList.remove("click"); void cursor.offsetWidth; cursor.classList.add("click");
      await wait(120);
    }
    fn();
    await wait(300);
  }

  async function play() {
    stop(); reset(); render();
    tour.running = true; replay.hidden = true;
    cursor.style.transform = `translate(900px, 560px)`;
    try {
      for (;;) {
        for (let i = 0; i < steps.length; i++) {
          [...dots.children].forEach((d, j) => d.classList.toggle("on", j === i));
          caption.innerHTML = steps[i][1];
          await wait(700);
          await steps[i][2]();
          await wait(2600);
        }
        await wait(1200); reset(); render();
      }
    } catch { /* stopped */ }
  }

  function stop(byPerson) {
    tour.cancel.forEach((c) => c()); tour.cancel = [];
    if (!tour.running) return;
    tour.running = false; cursor.classList.remove("on");
    [...dots.children].forEach((d) => d.classList.remove("on"));
    if (byPerson) { caption.innerHTML = "<b>It's yours now.</b> Click around, everything here is made up."; replay.hidden = false; }
  }
  // A person's click ends the tour; theirs from here.
  root.querySelector(".win").addEventListener("pointerdown", () => stop(true), true);

  reset(); state.arrived = true; render();
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (reduced) { caption.innerHTML = "Click around: everything here is made up."; replay.hidden = false; }
  else {
    // Start when it's on screen, not while someone reads the top of the page elsewhere.
    state.arrived = false; render();
    const io = new IntersectionObserver((es) => { if (es[0].isIntersecting) { io.disconnect(); play(); } }, { threshold: 0.4 });
    io.observe(root);
  }
})();
