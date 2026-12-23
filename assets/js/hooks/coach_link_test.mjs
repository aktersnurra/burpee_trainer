import test from "node:test";
import assert from "node:assert/strict";
import { createCoachLink, LONG_PRESS_MS } from "./coach_link.mjs";

function fixture({ choice = true } = {}) {
	const events = {};
	const timers = new Map();
	let id = 0;
	const seen = { menus: 0 };
	const win = {
		setTimeout: (callback, ms) => (timers.set(++id, { callback, ms }), id),
		clearTimeout: (timer) => timers.delete(timer),
	};
	const el = { addEventListener: (name, callback) => (events[name] = callback), removeEventListener() {} };
	const bar = { dataset: {} };
	createCoachLink({ el, bar, win, openMenu: choice ? () => (seen.menus += 1) : undefined }).mount();
	return {
		seen,
		bar,
		down: () => events.pointerdown({ button: 0 }),
		up: () => events.pointerup({}),
		hold: () => [...timers.values()].filter((t) => t.ms === LONG_PRESS_MS).forEach((t) => t.callback()),
		// Whether the browser goes on to open the link, or its own menu.
		send: (name, props = {}) => {
			let prevented = false;
			events[name]({ ...props, preventDefault: () => (prevented = true), stopPropagation() {} });
			return !prevented;
		},
	};
}

test("a tap opens the chat at once and shows what it asks", () => {
	const f = fixture();
	f.down();
	f.up();
	assert.equal(f.send("click"), true);
	assert.equal(f.bar.dataset.asking, "");
	assert.equal(f.seen.menus, 0);
});

test("a long press opens the choice of coach and no chat; the next tap opens the chat", () => {
	const f = fixture();
	f.down();
	f.hold();
	f.up();
	assert.equal(f.send("click"), false);
	assert.equal(f.seen.menus, 1);

	f.down();
	f.up();
	assert.equal(f.send("click"), true);
});

test("a right-click opens the choice of coach, and with one coach is the browser's own", () => {
	const two = fixture();
	assert.equal(two.send("contextmenu", { pointerType: "mouse" }), false);
	assert.equal(two.seen.menus, 1);
	assert.equal(two.send("click"), true);

	assert.equal(fixture({ choice: false }).send("contextmenu"), true);
});
