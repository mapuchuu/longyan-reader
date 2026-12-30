// Keep the native player for keyboard controls, scrubbing and fullscreen.
(() => {
  const video = document.querySelector(".film video");
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  const moving = document.documentElement.classList.contains("motion");
  let resume = moving && !navigator.connection?.saveData;
  let visible = false;
  const lastSource = video.querySelector("source:last-child");
  function unavailable() {
    const still = new Image();
    still.src = video.poster;
    still.alt = "The film couldn’t load. Longyan reads Chinese in a news article, a chat and a novel.";
    video.replaceWith(still);
  }
  lastSource.addEventListener("error", unavailable, { once: true });
  video.addEventListener("error", unavailable, { once: true });
  function sync() {
    if (visible && !document.hidden) {
      if (resume) video.play().catch(() => {});
    } else if (!video.paused) {
      video.pause();
    }
  }
  video.addEventListener("pause", () => {
    if (visible && !document.hidden) resume = false;
  });
  video.addEventListener("play", () => { resume = true; });
  document.addEventListener("visibilitychange", sync);
  reduce.addEventListener("change", () => {
    if (reduce.matches) { resume = false; video.pause(); }
  });
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    sync();
  }).observe(video);
})();
