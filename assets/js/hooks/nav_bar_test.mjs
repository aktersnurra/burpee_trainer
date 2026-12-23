import test from "node:test";
import assert from "node:assert/strict";
import { createNavBar, DOUBLE_TAP_MS, DRAIN_MS, FLOOD_MS, REFUSED_MS, RISE_MS, RUN_EVENT } from "./nav_bar.mjs";

const COUNT = FLOOD_MS + DRAIN_MS;

// A bar whose play counts the clicks that reach LiveView, on a clock the test moves.
function fixture() {
	let clock = 0;
	const timers = new Map();
	let nextTimer = 0;
	const events = { el: {}, doc: {} };
	const seen = { started: 0, ran: 0, primed: 0 };
	const listen = (store) => ({
		addEventListener: (name, callback) => (store[name] = callback),
		removeEventListener: (name) => delete store[name],
	});

	const click = (target) => {
		let stopped = false;
		events.el.click?.({ target, stopPropagation: () => (stopped = true) });
		return !stopped;
	};
	const target = (selector) => ({
		dataset: {},
		closest: (s) => (s === selector ? target_[selector] : null),
	});
	const target_ = {};
	target_["[data-arms]"] = { ...target("[data-arms]"), click: () => tapPlay() };
	target_["[data-start-choice]"] = target("[data-start-choice]");
	const tapPlay = () => {
		if (click(target_["[data-arms]"])) seen.started += 1;
	};

	let arms = true;
	const el = {
		dataset: {},
		...listen(events.el),
		contains: (node) => node === el,
		querySelector: (s) => (s === "[data-arms]" && arms ? target_["[data-arms]"] : null),
	};
	const doc = { hidden: false, ...listen(events.doc) };
	const win = {
		CustomEvent: class {
			constructor(type) {
				this.type = type;
			}
		},
		dispatchEvent: (event) => event.type === RUN_EVENT && (seen.ran += 1),
		setTimeout: (callback, ms) => {
			timers.set(++nextTimer, { callback, at: clock + ms });
			return nextTimer;
		},
		clearTimeout: (id) => timers.delete(id),
	};
	const bar = createNavBar({ el, doc, win, prime: () => (seen.primed += 1), now: () => clock });
	bar.mount();

	return {
		el,
		seen,
		doc,
		bar,
		tapPlay,
		tapOption: () => click(target_["[data-start-choice]"]),
		tapOutside: () => events.doc.pointerdown({ target: {} }),
		press: (key) => events.doc.keydown({ key }),
		hide: () => {
			doc.hidden = true;
			events.doc.visibilitychange();
		},
		trainedElsewhere: () => {
			arms = false;
			bar.updated();
		},
		wait: (ms) => {
			clock += ms;
			for (const [id, timer] of [...timers]) {
				if (timer.at > clock) continue;
				timers.delete(id);
				timer.callback();
			}
		},
	};
}

test("the first tap on play arms it, unlocks the sound, and starts when the time is up", () => {
	const f = fixture();
	f.tapPlay();
	assert.equal(f.el.dataset.play, "armed");
	assert.deepEqual(f.seen, { started: 0, ran: 0, primed: 1 });

	f.wait(COUNT - 1);
	assert.equal(f.seen.started, 0);
	f.wait(1);
	// The ink rises first; the workout is asked for once it covers the screen.
	assert.deepEqual(f.seen, { started: 0, ran: 1, primed: 1 });
	f.wait(RISE_MS);
	assert.deepEqual(f.seen, { started: 1, ran: 1, primed: 1 });
});

test("a second tap starts now, once; a double tap does not", () => {
	const f = fixture();
	f.tapPlay();
	f.wait(DOUBLE_TAP_MS - 1);
	f.tapPlay();
	assert.equal(f.seen.started, 0);

	f.wait(2);
	f.tapPlay();
	f.tapPlay();
	f.wait(COUNT);
	assert.equal(f.seen.started, 1);
});

test("an option gives the whole time back", () => {
	const f = fixture();
	f.tapPlay();
	f.wait(COUNT - 1);
	assert.equal(f.tapOption(), true);
	f.wait(COUNT - 1);
	assert.equal(f.seen.started, 0);
	f.wait(1);
	f.wait(RISE_MS);
	assert.equal(f.seen.started, 1);
});

test("a tap outside, Escape, leaving the page and a day trained elsewhere all put play back", () => {
	for (const cancel of ["tapOutside", "press", "hide", "trainedElsewhere"]) {
		const f = fixture();
		f.tapPlay();
		f[cancel]("Escape");
		assert.equal(f.el.dataset.play, undefined, cancel);
		f.wait(COUNT);
		assert.equal(f.seen.started, 0, cancel);
	}
});

test("a start the server refuses gives the bar back", () => {
	const f = fixture();
	f.tapPlay();
	f.wait(COUNT);
	assert.equal(f.el.dataset.play, "starting");
	f.wait(RISE_MS);
	assert.equal(f.el.dataset.play, "starting");
	f.wait(REFUSED_MS);
	assert.equal(f.el.dataset.play, undefined);
});

test("a bar that is gone starts nothing", () => {
	const f = fixture();
	f.tapPlay();
	f.bar.destroy();
	f.wait(COUNT);
	assert.equal(f.seen.started, 0);
});
