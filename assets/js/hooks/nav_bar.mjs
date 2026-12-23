// The bar at the foot of Home and Progress. A tap on play does not start at once: the bar floods
// with ink, the camera and the warm-up come out on either side, and a lighter band drains towards
// play. When it has drained, or on a second tap on play, the workout starts; a tap on an option
// gives the time back; a tap outside the bar, Escape or leaving the page puts play back.
//
// The state lives on the bar as `data-play` (armed, starting); the CSS draws it, and the server
// leaves the attribute alone. Starting is LiveView's own click on play, held back until now.
import { primeAudio } from "./session_audio.mjs";

// The flood takes this long, then the band drains.
export const FLOOD_MS = 420;
export const DRAIN_MS = 5000;
// A tap this soon after the first is the same tap twice, not a decision to start now.
export const DOUBLE_TAP_MS = 400;
// A start the server refused gives the bar back.
export const REFUSED_MS = 1500;
// The runner's curtain grows from the bar on this event (session_curtain.mjs).
export const RUN_EVENT = "burpee:run";
// The curtain's way to the top. The start goes out when it is there: a fast server would
// otherwise show the count-in before the ink had covered Home.
export const RISE_MS = 620;
const TAPPED_MS = 600;

export function createNavBar({ el, doc, win, prime = primeAudio, now = () => performance.now() }) {
	let timer = null;
	let tappedTimer = null;
	let armedAt = 0;
	let passing = false;

	const play = () => el.querySelector("[data-arms]");
	const is = (state) => el.dataset.play === state;
	const say = (text) => {
		const status = el.querySelector("#nav-status");
		if (status) status.textContent = text;
	};

	const rest = () => {
		win.clearTimeout(timer);
		delete el.dataset.play;
		say("");
	};

	const start = () => {
		if (!play()) return rest();
		win.clearTimeout(timer);
		el.dataset.play = "starting";
		say("Starting");
		win.dispatchEvent(new win.CustomEvent(RUN_EVENT));
		const reduced = win.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
		if (reduced) send();
		else timer = win.setTimeout(send, RISE_MS);
	};

	const send = () => {
		const button = play();
		if (!button) return rest();
		passing = true;
		button.click();
		passing = false;
		timer = win.setTimeout(rest, REFUSED_MS);
	};

	const countDown = () => {
		win.clearTimeout(timer);
		timer = win.setTimeout(start, FLOOD_MS + DRAIN_MS);
	};

	const arm = () => {
		prime();
		armedAt = now();
		el.dataset.play = "armed";
		say("Starting in 5 seconds. Press again to start now, or Escape to cancel.");
		countDown();
	};

	const refill = () => {
		const fuse = el.querySelector(".nav-fuse");
		if (fuse) {
			fuse.style.animation = "none";
			fuse.getBoundingClientRect();
			fuse.style.animation = "";
		}
		countDown();
	};

	const onClick = (event) => {
		const item = event.target.closest?.("[data-nav]");
		if (item) {
			win.clearTimeout(tappedTimer);
			el.dataset.tapped = item.dataset.nav;
			tappedTimer = win.setTimeout(() => delete el.dataset.tapped, TAPPED_MS);
			return;
		}
		if (event.target.closest?.("[data-start-choice]")) {
			if (is("armed")) refill();
			return;
		}
		const button = event.target.closest?.("[data-arms]");
		if (!button || passing) return;
		event.stopPropagation();
		if (is("starting")) return;
		if (!is("armed")) arm();
		else if (now() - armedAt > DOUBLE_TAP_MS) start();
	};

	const onPointerDown = (event) => {
		if (is("armed") && !el.contains(event.target)) rest();
	};
	const onKeyDown = (event) => {
		if (event.key === "Escape" && is("armed")) rest();
	};
	// A phone put away must not start a workout.
	const onVisibility = () => {
		if (doc.hidden && is("armed")) rest();
	};

	return {
		mount() {
			el.addEventListener("click", onClick);
			doc.addEventListener("pointerdown", onPointerDown);
			doc.addEventListener("keydown", onKeyDown);
			doc.addEventListener("visibilitychange", onVisibility);
		},
		// The server may take play away while it counts: the day was trained on another device.
		updated() {
			if (is("armed") && !play()) rest();
		},
		destroy() {
			win.clearTimeout(timer);
			win.clearTimeout(tappedTimer);
			el.removeEventListener("click", onClick);
			doc.removeEventListener("pointerdown", onPointerDown);
			doc.removeEventListener("keydown", onKeyDown);
			doc.removeEventListener("visibilitychange", onVisibility);
		},
	};
}

export default {
	mounted() {
		this.bar = createNavBar({ el: this.el, doc: document, win: window });
		this.bar.mount();
	},
	updated() {
		this.bar.updated();
	},
	destroyed() {
		this.bar.destroy();
	},
};
