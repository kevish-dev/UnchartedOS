// A silent interaction model. No media permissions or network requests.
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
const lyrics = find(".lines");
const modes = document.querySelectorAll("[data-view]");
let index = 0;
let playing = !matchMedia("(prefers-reduced-motion: reduce)").matches;

function time(seconds) {
  return Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
}

function renderPosition() {
  const elapsed = seek.valueAsNumber;
  const duration = tracks[index].seconds;
  seek.style.setProperty("--progress", (elapsed / duration) * 100 + "%");
  find("#elapsed").textContent = time(elapsed);
  find("#remaining").textContent = "−" + time(duration - elapsed);
  seek.setAttribute("aria-valuetext", time(elapsed) + " of " + time(duration));
  const current = Math.min(
    Math.floor(elapsed / 6),
    Math.ceil(duration / 6) - 1,
  );
  if (lyrics.hidden || lyrics.dataset.line === String(current)) return;
  lyrics.dataset.line = current;
  const lines = tracks[index].lines;
  const start = Math.max(0, Math.min(current - 1, Math.ceil(duration / 6) - 3));
  Array.from(lyrics.children).forEach((button, i) => {
    const line = start + i;
    button.classList.toggle("current", line === current);
    button.textContent = lines[line % lines.length];
    button.onclick = () => {
      seek.value = line * 6;
      renderPosition();
    };
  });
}

function changeTrack(step) {
  index = (index + step + tracks.length) % tracks.length;
  const track = tracks[index];
  find(".info strong").textContent = track.title;
  find(".info span").textContent = track.artist;
  find(".cover img").src = "assets/" + track.art + ".webp";
  find(".cover img").style.filter = index === 2 ? "hue-rotate(210deg)" : "";
  seek.max = track.seconds;
  seek.value = 0;
  delete lyrics.dataset.line;
  renderPosition();
}

function setMode(mode) {
  player.dataset.mode = mode;
  lyrics.hidden = mode !== "lyrics";
  cover.setAttribute(
    "aria-label",
    mode === "art" ? "Collapse artwork" : "Expand artwork",
  );
  modes.forEach((button) =>
    button.setAttribute("aria-pressed", button.dataset.view === mode),
  );
  if (mode !== "mini")
    player.parentElement.scrollIntoView({ block: "nearest" });
  renderPosition();
}

function updatePlayback() {
  player.classList.toggle("paused", !playing);
  const action = playing ? "Pause" : "Play";
  toggle.setAttribute("aria-label", action + " silent preview");
  toggle.querySelector("img").src =
    "assets/" + action.toLowerCase() + "-fill.svg";
}

for (let i = 0; i < 3; i++) lyrics.append(document.createElement("button"));
modes.forEach(
  (button) => (button.onclick = () => setMode(button.dataset.view)),
);
cover.onclick = () => setMode(player.dataset.mode === "art" ? "mini" : "art");
find("#prev").onclick = () => changeTrack(-1);
find("#next").onclick = () => changeTrack(1);
seek.oninput = renderPosition;
toggle.onclick = () => {
  playing = !playing;
  updatePlayback();
};
updatePlayback();
renderPosition();
setInterval(() => {
  if (!playing || document.hidden) return;
  if (seek.valueAsNumber >= Number(seek.max)) return changeTrack(1);
  seek.stepUp();
  renderPosition();
}, 1000);
