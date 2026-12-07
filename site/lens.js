// Liquid Glass, after github.com/ybouane/liquidglass: a glass element carries a live copy of
// what's behind it, bent at the rim by a displacement map shaped like its bevel, split a
// little into colours there, softly blurred and tinted (phone.css). An SVG filter on the copy
// rather than a backdrop filter, so WebKit draws it as well as Chromium.
window.Lens = (() => {
  const M = 40, filters = new Map();
  let made = 0;

  // One filter per shape: the map is the glass's size plus a margin, neutral grey where flat.
  function filterFor(w, h, r) {
    const key = `${w}x${h}r${r}`;
    if (filters.has(key)) return filters.get(key);
    const W = w + 2 * M, H = h + 2 * M, bevel = Math.min(22, r);
    const c = document.createElement("canvas"); c.width = W; c.height = H;
    const g = c.getContext("2d"), img = g.createImageData(W, H);
    // Signed distance to the rounded edge (negative inside).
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
    const id = `lg-${++made}`, S = Math.min(34, h * .55);
    const map = (sc, res) => `<feDisplacementMap in="SourceGraphic" in2="map" scale="${sc}" xChannelSelector="R" yChannelSelector="G" result="${res}"/>`;
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("width", "0"); svg.setAttribute("height", "0"); svg.setAttribute("aria-hidden", "true");
    svg.style.position = "absolute";
    // The area relative to the element: WebKit and Chromium place an absolute one differently.
    svg.innerHTML = `<filter id="${id}" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB">
      <feImage href="${c.toDataURL()}" x="0" y="0" width="${W}" height="${H}" preserveAspectRatio="none" result="map"/>
      ${map(S * 1.12, "r")}${map(S, "g")}${map(S * .88, "b")}
      <feColorMatrix in="r" type="matrix" values="1 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 1 0" result="rr"/>
      <feColorMatrix in="g" type="matrix" values="0 0 0 0 0  0 1 0 0 0  0 0 0 0 0  0 0 0 1 0" result="gg"/>
      <feColorMatrix in="b" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 1 0 0  0 0 0 1 0" result="bb"/>
      <feBlend in="rr" in2="gg" mode="screen" result="rg"/><feBlend in="rg" in2="bb" mode="screen"/></filter>`;
    document.body.appendChild(svg);
    filters.set(key, id);
    return id;
  }

  // `source`: the element behind the glass whose content shows through it.
  function attach(glass, source) {
    if (glass._lens) return glass._lens();
    const w = glass.offsetWidth, h = glass.offsetHeight;
    if (!w || !h) return;
    const r = Math.min(parseFloat(getComputedStyle(glass).borderTopLeftRadius) || 0, h / 2, w / 2);
    const lens = document.createElement("div"), inner = document.createElement("div");
    lens.className = "lens"; inner.className = "lens-in"; lens.appendChild(inner);
    glass.prepend(lens); glass.classList.add("lensed");
    inner.style.cssText = `left:${-M}px;top:${-M}px;width:${w + 2 * M}px;height:${h + 2 * M}px;filter:url(#${filterFor(w, h, r)}) blur(2.5px) saturate(1.6) brightness(1.04)`;
    let queued = false;
    // A timer, not an animation frame: WebKit pauses those while the page isn't painted.
    const sync = () => {
      if (queued) return; queued = true;
      setTimeout(() => {
        queued = false;
        // A redrawn screen has new buttons: this lens's are gone, so it stops listening.
        if (!glass.isConnected || !source.isConnected) { watch.disconnect(); source.removeEventListener("scroll", sync); return; }
        const gr = glass.getBoundingClientRect(), sr = source.getBoundingClientRect(), z = gr.width / glass.offsetWidth || 1;
        // A copy of the source itself, so it lays out the same; without glass (nor lenses)
        // inside it, and without the attributes the demos look things up by.
        const copy = source.cloneNode(true);
        // Lenses out (no copies inside copies), glass hidden but kept, so nothing moves up.
        copy.querySelectorAll(".lens, .touch").forEach((e) => e.remove());
        copy.querySelectorAll(".glass").forEach((e) => { e.style.visibility = "hidden"; });
        copy.removeAttribute("id");
        copy.classList.add("lens-rows");
        copy.style.cssText = `position:absolute;left:${(sr.left - gr.left) / z + M}px;top:${(sr.top - gr.top) / z + M}px;right:auto;bottom:auto;width:${source.offsetWidth}px;height:${source.offsetHeight}px;margin:0;transform:none;transition:none`;
        inner.replaceChildren(copy);
        copy.scrollTop = source.scrollTop;
        copy.querySelectorAll("*").forEach((e) => { for (const a of [...e.attributes]) if (a.name.startsWith("data-")) e.removeAttribute(a.name); });
      }, 16);
    };
    // What changes behind it, except the lenses themselves.
    const watch = new MutationObserver((records) => {
      if (records.some((m) => { const e = m.target.nodeType === 1 ? m.target : m.target.parentElement; return !e || !e.closest(".lens"); })) sync();
    });
    watch.observe(source, { childList: true, subtree: true, attributes: true, attributeFilter: ["style", "class"] });
    source.addEventListener("scroll", sync, { passive: true });
    glass._lens = sync;
    sync();
  }

  return { attach };
})();
