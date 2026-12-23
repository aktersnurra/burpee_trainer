// The way into the runner and back. The bar has flooded with ink, the runner's ground; when the
// workout starts (nav_bar.mjs) its edge rises to the top of the screen, and only then is the
// camera setup or count-in asked for. Leaving a night screen (camera setup or the runner) by live navigation
// is the same path backwards: the screen falls to the bar, and the bar's ink draws back into play.
//
// The session is another LiveView, reached by live navigation, which the page-patch view
// transitions cannot capture; the curtain lives on <body>, outside the replaced main view.
// With reduced motion, or when no navigation follows, the page simply updates.
import { RISE_MS, RUN_EVENT } from "./hooks/nav_bar.mjs";

const BAR = "#nav-bar";
const FLOOD = ".nav-flood";
const NIGHT = ".session-night";
const NAVIGATION_WAIT_MS = RISE_MS + 1500;
const STUCK_MS = 5000;
const FADE_MS = 160;
// Over the bar the curtain fades in or out for a fifth of the way; the edge travels the rest.
const EDGE = 0.2;
const EASING = "cubic-bezier(.6, 0, .4, 1)";
const FULL = "inset(0px 0px 0px 0px round 0px)";

export function sessionCurtain(doc = document, win = window) {
	let curtain = null;
	let leavingNight = false;
	let timer = null;
	let grown = Promise.resolve();

	const reduced = () => win.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
	const barBox = () => {
		const flood = doc.querySelector(FLOOD);
		if (!flood) return null;
		const rect = flood.getBoundingClientRect();
		const radius = win.getComputedStyle?.(flood)?.borderRadius || "0px";
		return `inset(${rect.top}px ${win.innerWidth - rect.right}px ${win.innerHeight - rect.bottom}px ${rect.left}px round ${radius})`;
	};

	const clear = () => {
		win.clearTimeout(timer);
		timer = null;
		curtain?.remove();
		curtain = null;
	};
	const fade = (el) =>
		el.animate([{ opacity: 1 }, { opacity: 0 }], { duration: FADE_MS }).finished.finally(() => el.remove());
	const release = () => {
		const el = curtain;
		curtain = null;
		win.clearTimeout(timer);
		return el;
	};
	const fadeAway = () => {
		const el = release();
		if (el) fade(el);
	};
	const cover = () => {
		clear();
		curtain = doc.createElement("div");
		curtain.className = "session-curtain";
		curtain.setAttribute("aria-hidden", "true");
		doc.body.appendChild(curtain);
		return curtain;
	};

	win.addEventListener(RUN_EVENT, () => {
		const bar = barBox();
		if (!bar || reduced()) return;
		grown = cover()
			.animate(
				[
					{ clipPath: bar, opacity: 0 },
					{ clipPath: bar, opacity: 1, offset: EDGE, easing: EASING },
					{ clipPath: FULL, opacity: 1 },
				],
				{ duration: RISE_MS },
			)
			.finished.catch(() => {});
		// A start that leads nowhere (refused) lets go of the screen.
		timer = win.setTimeout(fadeAway, NAVIGATION_WAIT_MS);
	});

	win.addEventListener("phx:page-loading-start", (event) => {
		if (curtain) {
			win.clearTimeout(timer);
			timer = win.setTimeout(clear, STUCK_MS);
			return;
		}
		if (event.detail?.kind === "redirect") leaveNight();
	});

	const fall = () => {
		const el = release();
		if (!el) return;
		const box = barBox();
		if (!box) return fade(el);
		const bar = doc.querySelector(BAR);
		bar.dataset.play = "closing";
		el.animate(
			[
				{ clipPath: FULL, opacity: 1, easing: EASING },
				{ clipPath: box, opacity: 1, offset: 1 - EDGE },
				{ clipPath: box, opacity: 0 },
			],
			{ duration: RISE_MS },
		).finished.finally(() => {
			el.remove();
			if (bar.dataset.play === "closing") delete bar.dataset.play;
		});
	};

	const leaveNight = () => {
		leavingNight = !reduced() && Boolean(doc.querySelector(NIGHT));
		if (!leavingNight) return;
		cover();
		timer = win.setTimeout(clear, STUCK_MS);
	};

	// The browser's own Back (and the swipe) reports its load as any page's first, so the move
	// itself says that a night screen is being left.
	win.addEventListener("phx:navigate", (event) => {
		if (event.detail?.pop && !event.detail.patch) leaveNight();
	});

	win.addEventListener("phx:page-loading-stop", () => {
		if (!curtain) return;
		if (leavingNight) {
			leavingNight = false;
			// LiveView reports the load done (more than once) just before it puts the new view in
			// place, so the bar is looked up on the next frame.
			win.requestAnimationFrame(fall);
			return;
		}
		// Into the runner, once the edge is at the top: its ground is the curtain's ink, so the
		// curtain just goes (a light screen, the completion review of a draft, fades in).
		const el = curtain;
		grown.then(() => {
			if (curtain !== el) return;
			if (doc.querySelector(NIGHT)) clear();
			else fadeAway();
		});
	});
}
