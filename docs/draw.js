(() => {
  document.documentElement.classList.add("js");
  if (!("IntersectionObserver" in window)) return;
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;

  document.documentElement.classList.add("js-draw");

  addEventListener("DOMContentLoaded", () => {
    const seen = new IntersectionObserver((entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        entry.target.classList.add("is-drawn");
        seen.unobserve(entry.target);
      }
    }, { threshold: 0.9 });

    document.querySelectorAll(".scribble").forEach((el) => seen.observe(el));
  });
})();
