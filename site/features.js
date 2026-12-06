// Each feature scene starts playing once it's on screen.
(() => {
  const io = new IntersectionObserver((es) => es.forEach((e) => {
    if (e.isIntersecting) { e.target.classList.add("in"); io.unobserve(e.target); }
  }), { threshold: 0.35 });
  document.querySelectorAll(".stage, .ram").forEach((el) => io.observe(el));
})();
