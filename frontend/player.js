// The silent preview uses the same clock for seeking, progress and lyric timing.
const tracks = [
  {
    title: "Afterglow",
    artist: "Atlas Lane",
    art: "sunset",
    seconds: 232,
    lines: [
      "Salt on the windows",
      "Daylight drifts away",
      "We keep the afterglow",
      "Until the sky turns grey",
    ],
  },
  {
    title: "High Country",
    artist: "Ellis June",
    art: "alpine",
    seconds: 198,
    lines: [
      "Out beyond the pines",
      "I can see the river",
      "Turning silver in the light",
      "Threading through the hills",
    ],
  },
  {
    title: "Blue Hour",
    artist: "Northbound",
    art: "sunset",
    seconds: 260,
    lines: [
      "The last train hums",
      "Beneath the avenue",
      "Every open window",
      "Fills the street with blue",
    ],
  },
];
const find = (selector) => document.querySelector(selector);
const player = find(".player");
const seek = find("input");
const toggle = find("#toggle");
const cover = find(".cover");
const coverImage = cover.querySelector("img");
const lyrics = find(".lines");
const modes = document.querySelectorAll("[data-view]");
const lineSeconds = 6;
let index = 0;
let playing = !motion.reduced.matches;
let lastFrame = 0;
let frame;
let visible = true;

function time(seconds) {
  return Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
}

function renderPosition() {
  const elapsed = seek.valueAsNumber;
  const duration = tracks[index].seconds;
  seek.style.setProperty("--progress", (elapsed / duration) * 100 + "%");
  const second = Math.floor(elapsed);
  const label = time(second) + " of " + time(duration);
  if (seek.getAttribute("aria-valuetext") !== label) {
    find("#elapsed").textContent = time(second);
    find("#remaining").textContent = "−" + time(duration - second);
    seek.setAttribute("aria-valuetext", label);
  }
  if (lyrics.inert) return;
  const lineCount = Math.ceil(duration / lineSeconds);
  const current = Math.min(Math.floor(elapsed / lineSeconds), lineCount - 1);
  if (!motion.reduced.matches) {
    const lineStart = current * lineSeconds;
    const progress =
      (elapsed - lineStart) / Math.min(lineSeconds, duration - lineStart);
    lyrics.style.setProperty("--sung", progress * 100 + "%");
  }
  if (lyrics.dataset.line === String(current)) return;
  lyrics.dataset.line = current;
  const lines = tracks[index].lines;
  const start = Math.max(0, Math.min(current - 1, lineCount - 3));
  const offset = start - Number(lyrics.dataset.start ?? start);
  lyrics.dataset.start = start;
  Array.from(lyrics.children).forEach((button, i) => {
    const line = start + i;
    button.classList.toggle("current", line === current);
    button.firstChild.textContent = lines[line % lines.length];
    button.dataset.time = line * lineSeconds;
  });
  motion.lines(lyrics, offset);
}

function changeTrack(step) {
  index = (index + step + tracks.length) % tracks.length;
  const track = tracks[index];
  find(".info strong").textContent = track.title;
  find(".info span").textContent = track.artist;
  coverImage.src = "assets/" + track.art + ".webp";
  coverImage.style.filter = index === 2 ? "hue-rotate(210deg)" : "";
  motion.track(coverImage, step);
  seek.max = track.seconds;
  seek.value = 0;
  delete lyrics.dataset.line;
  delete lyrics.dataset.start;
  renderPosition();
}

function setMode(mode) {
  if (mode === player.dataset.mode) return;
  player.dataset.mode = mode;
  lyrics.inert = mode !== "lyrics";
  cover.setAttribute(
    "aria-label",
    mode === "art" ? "Collapse artwork" : "Expand artwork",
  );
  modes.forEach((button) =>
    button.setAttribute("aria-pressed", button.dataset.view === mode),
  );
  motion.mode(find('.modes [aria-pressed="true"]'));
  motion.playback(playing && visible, false);
  renderPosition();
}

function tick(now) {
  if (!lastFrame) lastFrame = now;
  const delta = now - lastFrame;
  if (delta >= (motion.reduced.matches ? 1000 : 1000 / 30)) {
    lastFrame = now;
    const position = seek.valueAsNumber + delta / 1000;
    if (position >= Number(seek.max)) changeTrack(1);
    else {
      seek.value = position;
      renderPosition();
    }
  }
  frame = requestAnimationFrame(tick);
}

function updatePlayback(feedback = false) {
  cancelAnimationFrame(frame);
  const active = playing && visible && !document.hidden;
  lastFrame = 0;
  if (active) frame = requestAnimationFrame(tick);
  motion.playback(active, feedback);
  player.classList.toggle("paused", !active);
  const action = playing ? "Pause" : "Play";
  toggle.setAttribute("aria-label", action + " silent preview");
  toggle.querySelector("img").src =
    "assets/" + action.toLowerCase() + "-fill.svg";
}

for (let i = 0; i < 3; i++) {
  const row = document.createElement("button");
  row.append(document.createElement("span"));
  row.onclick = () => {
    seek.value = row.dataset.time;
    lastFrame = 0;
    renderPosition();
  };
  lyrics.append(row);
}
modes.forEach(
  (button) => (button.onclick = () => setMode(button.dataset.view)),
);
cover.onclick = () => setMode(player.dataset.mode === "art" ? "mini" : "art");
find("#prev").onclick = () => changeTrack(-1);
find("#next").onclick = () => changeTrack(1);
seek.oninput = () => {
  lastFrame = 0;
  renderPosition();
};
toggle.onclick = () => {
  playing = !playing;
  updatePlayback(true);
};
new IntersectionObserver(([entry]) => {
  visible = entry.isIntersecting;
  updatePlayback();
}).observe(player);
document.addEventListener("visibilitychange", () => updatePlayback());
motion.reduced.addEventListener("change", () => {
  if (motion.reduced.matches) playing = false;
  lyrics.style.removeProperty("--sung");
  updatePlayback();
  renderPosition();
});
updatePlayback();
renderPosition();
