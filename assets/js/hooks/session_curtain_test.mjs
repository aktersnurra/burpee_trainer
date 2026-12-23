import test from "node:test";
import assert from "node:assert/strict";
import { sessionCurtain } from "../session_curtain.mjs";

function fixture({ reduced = false, night = false } = {}) {
	const listeners = {};
	const timers = [];
	const animations = [];
	const frames = [];
	const body = { children: [], appendChild: (el) => body.children.push(el) };
	const flood = { getBoundingClientRect: () => ({ top: 764, right: 390, bottom: 844, left: 0 }) };
	const bar = { dataset: {} };
	const state = { night };
	const doc = {
		body,
		querySelector: (s) =>
			s === ".session-night" ? (state.night ? {} : null) : state.night ? null : { ".nav-flood": flood, "#nav-bar": bar }[s],
		createElement: () => {
			const el = {
				style: {},
				setAttribute() {},
				remove: () => body.children.splice(body.children.indexOf(el), 1),
				animate: (frames, options) => {
					let done;
					const finished = new Promise((resolve) => (done = resolve));
					animations.push({ frames, options, done });
					return { finished };
				},
			};
			return el;
		},
	};
	const win = {
		innerWidth: 390,
		innerHeight: 844,
		matchMedia: () => ({ matches: reduced }),
		getComputedStyle: () => ({ borderRadius: "24px" }),
		addEventListener: (name, callback) => (listeners[name] = callback),
		setTimeout: (callback, ms) => timers.push({ callback, ms }) - 1,
		clearTimeout: () => {},
		requestAnimationFrame: (callback) => frames.push(callback),
	};
	sessionCurtain(doc, win);
	return {
		state,
		body,
		animations,
		bar,
		run: () => listeners["burpee:run"](),
		loadStart: (kind = "redirect") => listeners["phx:page-loading-start"]({ detail: { kind } }),
		back: () => listeners["phx:navigate"]({ detail: { pop: true, patch: false } }),
		frame: () => frames.splice(0).forEach((callback) => callback()),
		loadStop: () => listeners["phx:page-loading-stop"]({}),
	};
}

const settle = () => new Promise((resolve) => setImmediate(resolve));
const BAR = "inset(764px 0px 0px 0px round 24px)";
const path = (animation) => animation.frames.map((frame) => frame.clipPath);
const FULL = "inset(0px 0px 0px 0px round 0px)";

test("the bar grows into the runner, gone once the runner is up", async () => {
	const f = fixture();
	f.run();
	assert.equal(f.body.children.length, 1);
	assert.deepEqual(path(f.animations[0]), [BAR, BAR, FULL]);

	f.loadStart();
	f.state.night = true;
	f.loadStop();
	await settle();
	// The curtain stays until its edge is at the top.
	assert.equal(f.body.children.length, 1);
	f.animations[0].done();
	await settle();
	assert.equal(f.body.children.length, 0);
});

test("leaving a night screen is the same path back: to the bar, then the bar lets go of its ink", async () => {
	const f = fixture({ night: true });
	f.loadStart("redirect");
	assert.equal(f.body.children.length, 1);
	f.state.night = false;
	f.loadStop();
	f.frame();
	assert.deepEqual(path(f.animations[0]), [FULL, BAR, BAR]);
	assert.equal(f.bar.dataset.play, "closing");
	f.animations[0].done();
	await settle();
	assert.equal(f.bar.dataset.play, undefined);
	assert.equal(f.body.children.length, 0);
});

test("the browser's Back, which reports its load as a first one, falls the same way", () => {
	const f = fixture({ night: true });
	f.back();
	f.loadStart("initial");
	assert.equal(f.body.children.length, 1);
	f.state.night = false;
	f.loadStop();
	f.frame();
	assert.deepEqual(path(f.animations[0]), [FULL, BAR, BAR]);
});

test("reduced motion, light screens and patches just update", () => {
	const reduced = fixture({ reduced: true, night: true });
	reduced.run();
	reduced.loadStart();
	assert.equal(reduced.body.children.length, 0);

	const light = fixture();
	light.loadStart("redirect");
	assert.equal(light.body.children.length, 0);

	const patch = fixture({ night: true });
	patch.loadStart("patch");
	assert.equal(patch.body.children.length, 0);
});
