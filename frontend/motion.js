// Keep layout and controls usable with reduced motion or if a library fails to load.
const motion = (() => {
  const { gsap, ScrollTrigger } = window;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");
  const hero = document.querySelector(".hero");
  const demo = document.querySelector(".demo");
  const selection = document.querySelector(".selection");
  const ambience = document.querySelector(".ambience img");
  const enabled = () => gsap && !reduced.matches;
  let drift;

  function shine() {
    gsap.fromTo(
      ".glint",
      { xPercent: -100, x: 0 },
      {
        xPercent: 100,
        duration: 0.95,
        ease: "power2.inOut",
        overwrite: true,
      },
    );
  }

  function page() {
    gsap.from(".landscape", { scale: 1.07, duration: 1.6, ease: "power3.out" });
    const intro = gsap.timeline({
      defaults: {
        duration: 0.76,
        ease: "power3.out",
        clearProps: "transform,opacity,filter",
      },
    });
    intro
      .from("header", { opacity: 0, y: -14 }, 0)
      .from(
        "h1 span, h1 em",
        { y: 28, opacity: 0, filter: "blur(9px)", stagger: 0.12 },
        0.03,
      )
      .from(".intro p, .intro small", { opacity: 0, y: 10 }, 0.19)
      .from(".download-actions", { scale: 0.94, opacity: 0 }, 0.24)
      .from(".player", { y: 35, scale: 0.94, opacity: 0 }, 0.27)
      .from(".modes", { y: 18, opacity: 0 }, 0.39)
      .call(shine, [], 0.42);

    if (!ScrollTrigger) return;
    gsap.to(".landscape", {
      yPercent: 14,
      ease: "none",
      scrollTrigger: {
        trigger: hero,
        start: "top top",
        end: "bottom top",
        scrub: true,
      },
    });
    gsap.utils.toArray("#features article").forEach((article) => {
      gsap.from(article.querySelector("img"), {
        scale: 0.84,
        y: 34,
        opacity: 0.35,
        ease: "power1.out",
        scrollTrigger: {
          trigger: article,
          start: "top 98%",
          end: "top 58%",
          scrub: 0.35,
        },
      });
      gsap.from(article.querySelectorAll("h3, p"), {
        y: 22,
        opacity: 0,
        duration: 0.68,
        stagger: 0.09,
        ease: "power3.out",
        scrollTrigger: {
          trigger: article.querySelector("div"),
          start: "top 90%",
          once: true,
        },
      });
    });
    gsap.utils.toArray("h2").forEach((title) => {
      gsap.from(title, {
        y: 18,
        opacity: 0,
        filter: "blur(6px)",
        duration: 0.72,
        ease: "power3.out",
        scrollTrigger: { trigger: title, start: "top 93%", once: true },
      });
    });

    // Corresponding bars on both sides of the host share the same phase.
    const channels = document.querySelectorAll(".signal div");
    const wave = gsap.timeline({ paused: true, repeat: -1 });
    for (let i = 0; i < 32; i++) {
      const pair = Array.from(channels, (channel) => {
        const bar = document.createElement("i");
        bar.style.height = 14 + 26 * Math.abs(Math.sin(i * 0.61)) + "px";
        return channel.appendChild(bar);
      });
      wave.fromTo(
        pair,
        { scaleY: 0.18 },
        {
          scaleY: 1,
          duration: 0.32,
          repeat: 1,
          yoyo: true,
          ease: "sine.inOut",
        },
        i * 0.032,
      );
    }
    ScrollTrigger.create({
      trigger: "#together",
      animation: wave,
      toggleActions: "play pause resume pause",
    });
    return () => channels.forEach((channel) => channel.replaceChildren());
  }

  if (gsap) {
    if (ScrollTrigger) gsap.registerPlugin(ScrollTrigger);
    gsap.matchMedia().add("(prefers-reduced-motion: no-preference)", page);
    reduced.addEventListener("change", () => {
      if (!reduced.matches) return;
      drift?.pause();
      // Finish any in-flight UI changes without reverting the chosen view.
      for (const tween of gsap.getTweensOf([
        hero,
        ...demo.querySelectorAll("*"),
      ])) {
        if (tween !== drift && tween.isActive()) tween.progress(1);
      }
    });
  }

  function playback(playing, feedback = true) {
    if (!enabled()) return;
    const expanded = demo.querySelector(".player").dataset.mode !== "mini";
    if (playing && expanded) {
      drift ??= gsap.to(ambience, {
        xPercent: 10,
        rotation: 8,
        duration: 7,
        repeat: -1,
        yoyo: true,
        ease: "sine.inOut",
      });
      drift.resume();
    } else drift?.pause();
    if (feedback)
      gsap.fromTo(
        "#toggle img",
        { scale: 0.6 },
        { scale: 1, duration: 0.32, ease: "back.out(2)", overwrite: true },
      );
  }

  function mode(button) {
    const view = button.dataset.view;
    const origin = selection.getBoundingClientRect();
    const target = button.getBoundingClientRect();
    const x = origin.left - target.left;
    const scaleX = origin.width / target.width;
    button.prepend(selection);
    const values = {
      "--art": Number(view === "art"),
      "--lyrics": Number(view === "lyrics"),
    };
    const settle = () => {
      ScrollTrigger?.refresh();
      const bounds = demo.getBoundingClientRect();
      if (
        view !== "mini" &&
        bounds.top > 0 &&
        bounds.top < innerHeight &&
        bounds.bottom > innerHeight - 8
      )
        demo.scrollIntoView({ block: "nearest" });
    };
    if (!enabled()) {
      Object.entries(values).forEach(([key, value]) =>
        hero.style.setProperty(key, value),
      );
      settle();
      return;
    }
    gsap.to(hero, {
      ...values,
      duration: 0.44,
      ease: "power2.inOut",
      overwrite: true,
      onComplete: settle,
    });
    gsap.fromTo(
      selection,
      { x, scaleX },
      {
        x: 0,
        scaleX: 1,
        duration: 0.44,
        ease: "power3.out",
        overwrite: true,
        clearProps: "transform",
      },
    );
    shine();
  }

  function track(cover, step) {
    if (enabled() && demo.querySelector(".player").dataset.mode !== "mini") {
      // Fade out a static copy so the ambient colour follows the cover transition.
      const previous = ambience.cloneNode();
      ambience.after(previous);
      gsap.to(previous, {
        opacity: 0,
        duration: 0.25,
        onComplete: () => previous.remove(),
      });
    }
    ambience.src = cover.src;
    ambience.style.filter = "blur(32px) " + cover.style.filter;
    if (!enabled()) return;
    gsap.fromTo(
      cover,
      { opacity: 0.3, scale: 0.9, rotation: step * 5 },
      { opacity: 1, scale: 1, rotation: 0, duration: 0.25, overwrite: true },
    );
    gsap.fromTo(
      ".track",
      { opacity: 0, x: step * 14 },
      { opacity: 1, x: 0, duration: 0.25, overwrite: true },
    );
    gsap.fromTo(
      step > 0 ? "#next img" : "#prev img",
      { x: step * 5 },
      { x: 0, duration: 0.2, overwrite: true },
    );
  }

  function lines(container, offset) {
    if (!enabled() || container.inert) return;
    const rows = container.children;
    const adjacent = Math.abs(offset) === 1;
    gsap.fromTo(
      rows,
      { y: adjacent ? offset * rows[0].offsetHeight : 0 },
      {
        y: 0,
        duration: 0.43,
        ease: "power2.out",
        overwrite: true,
        clearProps: "transform",
      },
    );
    gsap.fromTo(
      container.querySelector(".current span"),
      { scale: 0.94 },
      {
        scale: 1,
        duration: 0.26,
        ease: "power2.out",
        overwrite: true,
      },
    );
  }

  return { mode, track, lines, playback, reduced };
})();
