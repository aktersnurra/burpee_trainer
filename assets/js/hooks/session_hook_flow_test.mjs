import test from "node:test";
import assert from "node:assert/strict";
import SessionHook from "./session_hook.js";
import { LEAVING_SAVED } from "../saved_transition.mjs";
import { loadProgress, saveProgress } from "./session_progress.mjs";
import { initialFlowState } from "./session_flow_fsm.mjs";
import { openSessionStore } from "./session_store.mjs";
import { currentFrame, initialSegmentState } from "./session_segment_fsm.mjs";
import {
	initialTrackingObserver,
	updateTrackingStatus,
} from "./pose_tracking_observer.mjs";
import {
	createPoseTracker,
	requestPreferredCameraStream,
	resolvePreviewVideo,
	trackingFinishPayload,
} from "./pose_tracker_impl.mjs";
import {
	programBurpeeCount,
	workoutTimelineFromProgram,
} from "./session_plan.mjs";
import * as PoseTrackerDiagnostics from "./pose_tracker_impl.mjs";

class FakeElement {
	constructor(tagName = "div") {
		this.tagName = tagName;
		this.children = [];
		this.parentElement = null;
		this.id = "";
		this.type = "";
		this.className = "";
		const classes = new Set();
		this.classList = {
			add: (...names) => names.forEach((name) => classes.add(name)),
			remove: (...names) => names.forEach((name) => classes.delete(name)),
			contains: (name) => classes.has(name),
			toggle: (name, force) => {
				const on = force === undefined ? !classes.has(name) : Boolean(force);
				if (on) classes.add(name);
				else classes.delete(name);
				return on;
			},
		};
		this.textContent = "";
		this.value = "";
		this.hidden = false;
		this.style = {};
		this.attributes = new Map();
		this.dataset = {};
		this.listeners = new Map();
	}

	toggleAttribute(name, force) {
		if (force) this.setAttribute(name, "");
		else this.removeAttribute(name);
	}

	focus() {
		this.focused = true;
	}

	setAttribute(name, value) {
		this.attributes.set(name, String(value));
	}

	getAttribute(name) {
		return this.attributes.get(name) ?? null;
	}

	removeAttribute(name) {
		this.attributes.delete(name);
	}

	hasAttribute(name) {
		return this.attributes.has(name);
	}

	append(...children) {
		for (const child of children) {
			child.parentElement = this;
			this.children.push(child);
		}
	}

	appendChild(child) {
		this.append(child);
		return child;
	}

	replaceChildren(...children) {
		this.children = [];
		this.append(...children);
	}

	remove() {
		this.removed = true;
	}

	addEventListener(type, listener) {
		const listeners = this.listeners.get(type) || [];
		listeners.push(listener);
		this.listeners.set(type, listeners);
	}

	removeEventListener(type, listener) {
		const listeners = this.listeners.get(type) || [];
		this.listeners.set(
			type,
			listeners.filter((candidate) => candidate !== listener),
		);
	}

	listenerCount(type) {
		return (this.listeners.get(type) || []).length;
	}

	dispatchEvent(event) {
		if (!event.target) event.target = this;
		event.currentTarget = this;
		for (const listener of this.listeners.get(event.type) || []) {
			listener.call(this, event);
		}

		if (event.bubbles && this.parentElement) {
			return this.parentElement.dispatchEvent(event);
		}
		return true;
	}

	querySelector(selector) {
		if (selector.startsWith("#")) return this.findById(selector.slice(1));
		return this.querySelectorAll(selector)[0] || null;
	}

	querySelectorAll(selector) {
		const matches = [];
		const visit = (element) => {
			const datasetKey = selector.match(/^\[data-([a-z-]+)\]$/)?.[1];
			const camelKey = datasetKey?.replace(/-([a-z])/g, (_, letter) =>
				letter.toUpperCase(),
			);
			if (
				(selector === "[data-session-panel]" &&
					element.hasAttribute?.("data-session-panel")) ||
				(camelKey && Object.hasOwn(element.dataset || {}, camelKey))
			) {
				matches.push(element);
			}
			for (const child of element.children || []) visit(child);
		};
		visit(this);
		return matches;
	}

	closest(selector) {
		let element = this;
		while (element) {
			if (selector.startsWith("#") && element.id === selector.slice(1)) {
				return element;
			}
			element = element.parentElement;
		}
		return null;
	}

	findById(id) {
		if (this.id === id) return this;

		for (const child of this.children) {
			const found = child.findById?.(id);
			if (found) return found;
		}

		return null;
	}
}

globalThis.CustomEvent = class {
	constructor(type, init = {}) {
		this.type = type;
		this.detail = init.detail;
		this.bubbles = Boolean(init.bubbles);
	}
};

globalThis.window ??= { dispatchEvent() {} };

const documentListeners = new Map();
globalThis.document = {
	root: null,
	documentElement: {},
	visibilityState: "visible",
	createElement(tagName) {
		return new FakeElement(tagName);
	},
	getElementById(id) {
		return this.root?.findById(id) || null;
	},
	addEventListener(type, listener) {
		const listeners = documentListeners.get(type) || [];
		listeners.push(listener);
		documentListeners.set(type, listeners);
	},
	removeEventListener(type, listener) {
		const listeners = documentListeners.get(type) || [];
		documentListeners.set(
			type,
			listeners.filter((candidate) => candidate !== listener),
		);
	},
	dispatchEvent(event) {
		for (const listener of documentListeners.get(event.type) || []) {
			listener.call(this, event);
		}
	},
};

globalThis.getComputedStyle = () => ({
	getPropertyValue() {
		return "";
	},
});

globalThis.performance = {
	now() {
		return 0;
	},
};

globalThis.requestAnimationFrame = () => 1;
globalThis.cancelAnimationFrame = () => {};
globalThis.setTimeout = () => 1;
globalThis.clearTimeout = () => {};

function appendStablePanels(root) {
	const panelIds = [
		"session-camera-setup",
		"session-runner-client",
		"session-completion-review",
	];
	for (const id of panelIds) {
		const panel = new FakeElement("section");
		panel.id = id;
		panel.hidden = true;
		panel.setAttribute("data-session-panel", "");
		panel.setAttribute("inert", "");
		const heading = new FakeElement("h1");
		heading.id =
			id === "session-camera-setup" ? "camera-setup-heading" : `${id}-heading`;
		panel.append(heading);
		root.append(panel);
	}

	const stableElements = [
		["camera-setup-failure-detail", "p", ""],
		["camera-setup-retry", "button", ""],
		["camera-setup-continue", "button", "Continue without camera"],
		["session-discard-btn", "button", ""],
		["session-completion-actions", "div", ""],
		["completion-reps-less", "button", ""],
		["completion-reps-more", "button", ""],
		["session-actual-reps", "p", "0"],
		["session-planned-reps", "span", "0"],
		["session-actual-duration", "p", "0:00"],
		["session-count-source", "p", ""],
		["session-count-source-text", "span", ""],
		["completion-reps-undo", "button", "Undo"],
		["completion-note-input", "textarea", ""],
		["completion-context-low-energy", "input", ""],
		["completion-context-high-energy", "input", ""],
		["completion-context-heat-affected", "input", ""],
		["completion-primary-limiter", "select", ""],
		["completion-preference-feedback", "select", ""],
		["workout_session_burpee_type", "input", ""],
		["session-completion-form", "form", ""],
		["session-save-btn", "button", ""],
		["session-save-status", "p", ""],
		["session-save-errors", "div", ""],
		["session-live-status", "div", ""],
		["completion-reps-error", "p", ""],
		["completion-note-error", "p", ""],
		["completion-context-low-energy-error", "p", ""],
		["completion-context-high-energy-error", "p", ""],
		["completion-context-heat-affected-error", "p", ""],
		["completion-primary-limiter-error", "p", ""],
		["completion-preference-feedback-error", "p", ""],
	];
	for (const [id, tag, text] of stableElements) {
		const element = new FakeElement(tag);
		element.id = id;
		element.textContent = text;
		if (id.endsWith("-field")) {
			element.hidden = true;
		}
		if (id === "camera-setup-retry") {
			element.hidden = true;
			element.setAttribute("inert", "");
		}
		if (id === "workout_session_burpee_type") element.value = "six_count";
		if (id.endsWith("-error") || id === "session-save-errors" || id === "session-save-status") {
			element.hidden = true;
		}
		let panelId = "session-completion-review";
		if (id.startsWith("camera-setup")) panelId = "session-camera-setup";
		root.findById(panelId).append(element);
	}

	const completion = root.findById("session-completion-review");
	for (const mood of [-1, 0, 1]) {
		const button = new FakeElement("button");
		button.dataset.mood = String(mood);
		completion.append(button);
	}
	for (const tag of ["tired", "great_energy", "bad_sleep", "sick", "travel", "hot"]) {
		const button = new FakeElement("button");
		button.dataset.tag = tag;
		completion.append(button);
	}
}

function startChoiceStorage({ camera, warmup }) {
	return {
		cookie: `burpee_start_camera=${camera ? "1" : "0"}; burpee_start_warmup=${warmup ? "1" : "0"}`,
	};
}

const withCamera = {
	enumerateDevices: async () => [{ kind: "videoinput", deviceId: "", label: "" }],
};

function buildHarness({
	poseTrackerReady = false,
	choices = { camera: false, warmup: false },
	mediaDevices = withCamera,
	openSessionStore,
	setTimeout: hookSetTimeout,
	clearTimeout: hookClearTimeout,
} = {}) {
	const events = [];
	const renderedModels = [];
	const downCueValues = [];
	const totalUpdates = [];
	const saveErrorReplies = [];
	const root = new FakeElement("div");
	root.id = "burpee-session";
	root.dataset.sessionProgram = JSON.stringify({
		events: [{ kind: "work", reps: 5, sec_per_rep: 2 }],
	});
	root.dataset.sessionId = "41";
	root.dataset.sourceKind = "plan";
	root.dataset.contentHash = "hash-1";
	root.dataset.clientSessionId = "client-1";
	globalThis.document.root = root;
	appendStablePanels(root);

	if (poseTrackerReady !== null) {
		const trackerVisibility = new FakeElement("div");
		trackerVisibility.id = "pose-tracker-visibility";
		const tracker = new FakeElement("div");
		tracker.id = "pose-tracker";
		if (poseTrackerReady) tracker.dataset.poseTrackerReady = "true";
		trackerVisibility.append(tracker);
		root.append(trackerVisibility);
	}

	const pauseActions = new FakeElement("div");
	pauseActions.id = "session-pause-actions";
	pauseActions.setAttribute("inert", "");
	const pauseChoices = new FakeElement("div");
	pauseChoices.id = "session-pause-choices";
	const finishEarly = new FakeElement("button");
	finishEarly.id = "finish-early-btn";
	finishEarly.setAttribute("disabled", "disabled");
	finishEarly.setAttribute("aria-pressed", "false");
	pauseChoices.append(finishEarly);
	for (const [id, tag] of [
		["session-abort-btn", "button"],
		["session-abort-error", "p"],
	]) {
		const element = new FakeElement(tag);
		element.id = id;
		element.hidden = id === "session-abort-error";
		pauseChoices.append(element);
	}
	pauseChoices.querySelector?.("#session-abort-btn")?.setAttribute("aria-pressed", "false");
	pauseActions.append(pauseChoices);
	root.append(pauseActions);

	const renderer = {
		resetReady() {},
		renderFlowState() {},
		renderCompletion() {},
		celebrate() {},
		updateTotalCounter(value) {
			totalUpdates.push(value);
		},
		updateTotalGoal() {},
		renderTimer() {},
		enterWorkPhase() {},
		updateCurrentSetRepCount() {},
		pulseCounted() {},
		armPauseChoice() {},
		armedPauseChoice() {
			return null;
		},
		updateWorkFill() {},
		enterRestPhase() {},
		renderRestProgress() {},
		renderDisplayModel(model) {
			renderedModels.push(model);
		},
		updatePauseButton() {},
		resetPauseChoice() {},
		clearTimers() {},
		clearCountdown() {},
		clearSaveErrors() {},
		renderSaveErrors(reply) {
			saveErrorReplies.push(reply);
		},
	};

	const audio = {
		ensureRunning() {},
		stop() {},
		playLeadBeep() {},
		playRepBeep() {},
		playLastRepBeep() {},
		playCountedClick() {},
		playRestChime() {},
		playLostBuzz() {},
		close() {},
	};

	const wakeLock = {
		acquire() {},
		release() {},
		reacquireWhenVisible() {},
	};

	return {
		...SessionHook,
		el: root,
		startChoiceStorage: startChoiceStorage(choices),
		mediaDevices,
		...(openSessionStore ? { openSessionStore } : {}),
		...(hookSetTimeout ? { setTimeout: hookSetTimeout } : {}),
		...(hookClearTimeout ? { clearTimeout: hookClearTimeout } : {}),
		renderer,
		audio,
		wakeLock,
		flow: initialFlowState(),
		segment: initialSegmentState(),
		tracking: initialTrackingObserver(),
		cameraSetReps: [],
		activeSegment: null,
		timeline: [],
		startTime: null,
		paused: false,
		rafId: null,
		countdownPaused: false,
		countdownCount: null,
		countdownTimeoutId: null,
		lastDownCueKey: null,
		pushEvent(name, payload) {
			events.push({ name, payload });
		},
		events,
		renderedModels,
		downCueValues,
		totalUpdates,
		saveErrorReplies,
	};
}

function trackedContext(timeline) {
	const ctx = buildHarness({ poseTrackerReady: true });
	ctx.activeSegment = "workout";
	ctx.timeline = timeline;
	ctx.segment = {
		...initialSegmentState(),
		mode: "running",
		timeline,
		clock: {
			...initialSegmentState().clock,
			elapsedSec: 2.5,
			totalDurationSec: 10,
		},
	};
	ctx.tracking = updateTrackingStatus(initialTrackingObserver(), "live");
	ctx.trackerReadiness = "ready";
	ctx.startPoseObservation();
	return ctx;
}

function mountedTrackedCountdown(timeline) {
	const ctx = buildHarness({ poseTrackerReady: true });
	const { renderer, audio, wakeLock } = ctx;
	ctx.handleEvent = () => {};
	ctx.mounted();
	ctx.renderer = renderer;
	ctx.audio = audio;
	ctx.wakeLock = wakeLock;
	ctx.flow = { ...ctx.flow, mode: "workout_running" };
	ctx.activeSegment = "workout";
	ctx.tracking = updateTrackingStatus(initialTrackingObserver(), "live");
	ctx.trackerReadiness = "ready";
	ctx.dispatchSegment({
		type: "SEGMENT_READY",
		timeline,
		burpeeCountTarget: timeline[0].reps,
	});
	ctx.dispatchSegment({ type: "COUNTDOWN_START", now: performance.now() });
	return ctx;
}

test("flow rendering reports whether the camera setup preview is visible", () => {
	const ctx = buildHarness({ poseTrackerReady: true });
	const tracker = ctx.el.querySelector("#pose-tracker");
	const visibility = [];
	tracker.addEventListener("pose-tracker:preview-visibility", (event) =>
		visibility.push(event.detail.visible),
	);

	ctx.flow = { ...ctx.flow, mode: "camera_setup" };
	ctx.runFlowCommand({ type: "renderFlow" });
	ctx.flow = { ...ctx.flow, mode: "warmup_running" };
	ctx.runFlowCommand({ type: "renderFlow" });

	assert.deepEqual(visibility, [true, false]);
});

test("session pause and resume suspend and resume the pose tracker", () => {
	const ctx = trackedContext([{ kind: "work", reps: 2, sec_per_rep: 4 }]);
	const tracker = ctx.el.querySelector("#pose-tracker");
	const commands = [];
	for (const type of ["pose-tracker:suspend", "pose-tracker:resume"]) {
		tracker.addEventListener(type, () => commands.push(type));
	}
	ctx.startTime = 1;

	ctx.pause();
	ctx.resume();

	assert.deepEqual(commands, ["pose-tracker:suspend", "pose-tracker:resume"]);
});

test("countdown pause and resume suspend and resume the pose tracker", () => {
	const ctx = buildHarness({ poseTrackerReady: true });
	const tracker = ctx.el.querySelector("#pose-tracker");
	const commands = [];
	for (const type of ["pose-tracker:suspend", "pose-tracker:resume"]) {
		tracker.addEventListener(type, () => commands.push(type));
	}
	ctx.countdownCount = 3;
	ctx.countdownShowCount = () => {};

	ctx.togglePause();
	ctx.togglePause();

	assert.deepEqual(commands, ["pose-tracker:suspend", "pose-tracker:resume"]);
	assert.equal(ctx.countdownPaused, false);
	assert.equal(ctx.countdownCount, 3);
});

test("clearing a countdown delegates count rendering to the renderer", () => {
	const ctx = buildHarness();
	let clearCalls = 0;
	ctx.renderer.clearCountdown = () => {
		clearCalls += 1;
	};

	ctx.clearCountdown();

	assert.equal(clearCalls, 1);
});

test("tracked reps use session elapsed time without updating visible reps", () => {
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);

	ctx.observePoseRep({ index: 1, confidence: 0.9 });

	assert.deepEqual(ctx.tracking.cadenceMs, [2_500]);
	assert.deepEqual(ctx.totalUpdates, []);
});

test("explicit rest and pause candidate reps are ignored", () => {
	const resting = trackedContext([{ kind: "rest", duration_sec: 10 }]);
	resting.observePoseRep({ index: 1, confidence: 0.9 });
	assert.deepEqual(resting.tracking.cadenceMs, []);

	const paused = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);
	paused.segment = { ...paused.segment, mode: "paused" };
	paused.observePoseRep({ index: 1, confidence: 0.9 });
	assert.deepEqual(paused.tracking.cadenceMs, []);
});

test("a rep the camera sees just after a set ends counts for it; later in the rest it does not", () => {
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
		{ kind: "rest", duration_sec: 10 },
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
	]);
	const at = (elapsedSec) => {
		ctx.segment = { ...ctx.segment, clock: { ...ctx.segment.clock, elapsedSec } };
	};

	// The set ends at 8 s; the camera sees its last rep stand up a second late.
	at(9);
	ctx.observePoseRep({ index: 1 });
	// Well into the rest is stretching, not a rep.
	at(13);
	ctx.observePoseRep({ index: 2 });

	assert.deepEqual(ctx.tracking.cadenceMs, [9_000]);
});

test("a rep the counter decides late is dated, and judged, when it happened", () => {
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
		{ kind: "rest", duration_sec: 10 },
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
	]);
	const at = (elapsedSec) => {
		ctx.segment = { ...ctx.segment, clock: { ...ctx.segment.clock, elapsedSec } };
	};

	at(5.7);
	ctx.observePoseRep({ index: 1, lagMs: 700 });
	// Decided 2.5 s into the rest, but it happened 1.8 s after the set ended.
	at(10.5);
	ctx.observePoseRep({ index: 2, lagMs: 700 });

	assert.deepEqual(ctx.tracking.cadenceMs, [5_000, 9_800]);
});

test("with the camera, a set ends when its reps are done and its time goes to the rest", () => {
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
		{ kind: "rest", duration_sec: 10 },
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
	]);
	const at = (elapsedSec) => {
		ctx.segment = { ...ctx.segment, clock: { ...ctx.segment.clock, elapsedSec } };
	};

	at(3);
	ctx.observePoseRep({ index: 1 });
	assert.equal(currentFrame(ctx.timeline, 5).event.kind, "work");
	at(5);
	ctx.observePoseRep({ index: 2 });

	assert.equal(currentFrame(ctx.timeline, 5.1).event.kind, "rest");
	// The next set starts when it always did.
	assert.equal(currentFrame(ctx.timeline, 17.9).event.kind, "rest");
	assert.equal(currentFrame(ctx.timeline, 18).index, 2);
});

test("with the camera, the screen counts the camera's reps; without it, the schedule's", () => {
	const timeline = [
		{ kind: "work", reps: 3, sec_per_rep: 4, sec_per_burpee: 3 },
		{ kind: "rest", duration_sec: 10 },
	];
	const ctx = trackedContext(timeline);
	ctx.observePoseRep({ index: 1 });
	ctx.renderRunningFrame(2.6, currentFrame(ctx.timeline, 2.6));

	let model = ctx.renderedModels.at(-1);
	assert.equal(model.primaryCount, 2);
	assert.equal(model.totalDone, 1);
	assert.equal(model.repProgress, 1 / 3);

	ctx.updatePoseStatus({ state: "lost" });
	ctx.renderRunningFrame(2.7, currentFrame(ctx.timeline, 2.7));
	model = ctx.renderedModels.at(-1);
	assert.equal(model.primaryCount, 3);
	assert.equal(model.totalDone, 0);
	assert.equal(model.repProgress, null);
});

test("with the camera, a rep after the timer counts at the workout's end, and none after it is final", () => {
	const ctx = trackedContext([{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 }]);
	ctx.draftWrite = Promise.resolve();
	ctx.flow = {
		...ctx.flow,
		mode: "workout_running",
		captureMode: "camera",
		trackingTrust: "observing",
	};
	ctx.segment = {
		...ctx.segment,
		mode: "done",
		clock: { ...ctx.segment.clock, elapsedSec: 8 },
	};

	ctx.runSegmentCommand({ type: "segmentDone", result: { burpeeCountDone: 2, durationSec: 8 } });
	assert.equal(ctx.flow.mode, "workout_running");

	// The last rep lands after the timer: it counts, at the workout's end.
	ctx.observePoseRep({ index: 1 });
	assert.deepEqual(ctx.tracking.cadenceMs, [8_000]);

	ctx.completeWorkoutSegment();
	assert.notEqual(ctx.flow.mode, "workout_running");
	// Once final, nothing more counts.
	ctx.observePoseRep({ index: 2 });
	assert.deepEqual(ctx.tracking.cadenceMs, [8_000]);
	ctx.destroyed();
});

function waitingLastSet(repsDuringSet) {
	const ctx = trackedContext([{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 }]);
	ctx.draftWrite = Promise.resolve();
	ctx.flow = {
		...ctx.flow,
		mode: "workout_running",
		captureMode: "camera",
		trackingTrust: "observing",
	};
	for (let index = 1; index <= repsDuringSet; index++) {
		ctx.segment = { ...ctx.segment, clock: { ...ctx.segment.clock, elapsedSec: 2 * index } };
		ctx.observePoseRep({ index });
	}
	ctx.segment = { ...ctx.segment, mode: "done", clock: { ...ctx.segment.clock, elapsedSec: 8 } };
	ctx.runSegmentCommand({ type: "segmentDone", result: { burpeeCountDone: 2, durationSec: 8 } });
	return ctx;
}

test("a short last set waits for its last rep, on screen and behind", () => {
	const ctx = waitingLastSet(1);
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.renderRunningFrame(8, null);
	assert.equal(ctx.renderedModels.at(-1).primaryCount, 1);
	assert.equal(ctx.renderedModels.at(-1).visual.pace, "behind");
	ctx.observePoseRep({ index: 2 });
	assert.notEqual(ctx.flow.mode, "workout_running");
	ctx.destroyed();
});

test("a last rep the camera never counts does not hold the finish screen back", (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const ctx = waitingLastSet(0);
	t.mock.timers.tick(9_000);
	// Each rep it does count starts the wait again.
	ctx.observePoseRep({ index: 1 });
	t.mock.timers.tick(9_000);
	assert.equal(ctx.flow.mode, "workout_running");

	// Paused, it waits for the athlete.
	ctx.startTime = 1;
	ctx.pause();
	t.mock.timers.tick(60_000);
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.resume();
	t.mock.timers.tick(10_000);
	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.endedEarly, false);
	ctx.destroyed();
});

test("without the camera, a set's rest starts when its last rep is done", () => {
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 20, sec_per_burpee: 8 },
		{ kind: "rest", duration_sec: 30 },
		{ kind: "work", reps: 2, sec_per_rep: 20, sec_per_burpee: 8 },
	]);
	ctx.updatePoseStatus({ state: "lost" });
	ctx.renderRunningFrame(27.9, currentFrame(ctx.timeline, 27.9));
	assert.equal(currentFrame(ctx.timeline, 27.9).event.kind, "work");
	ctx.renderRunningFrame(28.1, currentFrame(ctx.timeline, 28.1));
	assert.equal(currentFrame(ctx.timeline, 28.2).event.kind, "rest");
	assert.equal(currentFrame(ctx.timeline, 70).index, 2);
});

test("a complete last set keeps the brief wait for a rep the camera saw late", () => {
	const ctx = waitingLastSet(2);
	assert.notEqual(ctx.finalRepGraceTimeoutId ?? null, null);
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.destroyed();
});

test("Finish early or losing the camera ends a short last set's wait", () => {
	const finished = waitingLastSet(1);
	finished.paused = true;
	finished.onFinishEarly();
	assert.notEqual(finished.flow.mode, "workout_running");
	finished.destroyed();

	const lost = waitingLastSet(1);
	lost.updatePoseStatus({ state: "lost" });
	assert.equal(lost.pendingWorkoutResult, null);
	lost.destroyed();
});

test("a set short when its time ends runs into its rest and counts reps there until the count-in", () => {
	const timeline = [
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
		{ kind: "rest", duration_sec: 10 },
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 },
	];
	const at = (ctx, elapsedSec) => {
		ctx.segment = { ...ctx.segment, clock: { ...ctx.segment.clock, elapsedSec } };
	};

	const late = trackedContext(timeline);
	at(late, 2);
	late.observePoseRep({ index: 1 });
	late.renderRunningFrame(8.5, currentFrame(late.timeline, 8.5));
	assert.equal(currentFrame(late.timeline, 8.5).index, 0);
	assert.equal(late.renderedModels.at(-1).primaryCount, 1);
	assert.equal(late.renderedModels.at(-1).visual.pace, "behind");
	at(late, 12);
	late.observePoseRep({ index: 2 });
	assert.equal(currentFrame(late.timeline, 12.1).event.kind, "rest");
	assert.equal(currentFrame(late.timeline, 18).index, 2);

	const cutOff = trackedContext(timeline);
	at(cutOff, 2);
	cutOff.observePoseRep({ index: 1 });
	cutOff.renderRunningFrame(8.5, currentFrame(cutOff.timeline, 8.5));
	at(cutOff, 15.5);
	cutOff.observePoseRep({ index: 2 });
	assert.deepEqual(cutOff.tracking.cadenceMs, [2_000]);
});

function memoryStorage() {
	const kept = new Map();
	return {
		getItem: (key) => kept.get(key) ?? null,
		setItem: (key, value) => kept.set(key, value),
		removeItem: (key) => kept.delete(key),
	};
}

// A workout the phone closed the page on, opened again on the same session.
async function reopened({ camera = false, cadence = null, elapsedSec = 12, sessionId = 41 } = {}) {
	const timeline = [
		// The first set ended a second early, as the camera counted it.
		{ kind: "work", reps: 2, sec_per_rep: 4, duration_sec: 7, ended_early: true },
		{ kind: "rest", duration_sec: 3 },
		{ kind: "work", reps: 3, sec_per_rep: 4 },
	];
	const storage = memoryStorage();
	saveProgress(
		{
			session_id: sessionId,
			content_hash: "hash-1",
			elapsed_sec: elapsedSec,
			timeline,
			cadence_ms: cadence,
		},
		storage,
	);
	const ctx = buildHarness({ poseTrackerReady: true, choices: { camera, warmup: true } });
	const { renderer, audio, wakeLock } = ctx;
	ctx.progressStorage = storage;
	ctx.openSessionStore = async () => ({ loadDraft: async () => null, saveDraft: async () => {} });
	ctx.mounted();
	Object.assign(ctx, { renderer, audio, wakeLock });
	await ctx.started;
	return { ctx, storage, timeline };
}

test("a workout the phone closed is picked up where it was, without its warmup", async () => {
	const { ctx, timeline } = await reopened();
	assert.equal(ctx.flow.mode, "workout_running");
	assert.deepEqual(ctx.timeline, timeline);
	ctx.clearCountdown();
	ctx.beginSegment();
	assert.equal(ctx.startTime, -12_000);
	ctx.tick();
	assert.equal(ctx.segment.clock.elapsedSec, 12);
	assert.equal(ctx.segment.reps.burpeeCountDone, 2);
	ctx.destroyed();
});

test("picked up, the camera counts on from the reps it had; without them the schedule does", async () => {
	const { ctx } = await reopened({ camera: true, cadence: [3_000, 7_000, 11_000] });
	assert.equal(ctx.flow.mode, "camera_starting");
	ctx.activeSegment = "workout";
	ctx.timeline = ctx.resumeFrom.timeline;
	ctx.segment = {
		...ctx.segment,
		mode: "running",
		timeline: ctx.timeline,
		clock: { ...ctx.segment.clock, elapsedSec: 14 },
	};
	ctx.tracking = updateTrackingStatus(ctx.tracking, "live");
	ctx.startPoseObservation();
	// The new page's camera numbers its reps from one.
	ctx.observePoseRep({ index: 1 });
	assert.deepEqual(ctx.tracking.cadenceMs, [3_000, 7_000, 11_000, 14_000]);
	assert.equal(ctx.cameraSetRepTimes[2].length, 2);
	ctx.destroyed();

	const lost = await reopened({ camera: true, cadence: null });
	assert.equal(lost.ctx.flow.captureMode, "no_camera");
	lost.ctx.destroyed();
});

test("another session's place is not picked up", async () => {
	const { ctx } = await reopened({ sessionId: 40 });
	assert.equal(ctx.resumeFrom, null);
	assert.equal(ctx.flow.mode, "warmup_running");
	ctx.destroyed();
});

test("finishing early before a picked-up workout runs again keeps what was done", async () => {
	const { ctx, storage } = await reopened();
	ctx.pauseCountdown();
	ctx.onFinishEarly();
	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.burpeeCountActual, 2);
	assert.equal(ctx.flow.completion.durationSecActual, 12);
	// The finish screen's draft takes over once it is stored.
	await ctx.draftWrite;
	assert.equal(loadProgress({ sessionId: 41, contentHash: "hash-1" }, storage), null);
	ctx.destroyed();
});

test("a running workout keeps its place at each counted rep and when the camera is lost", () => {
	const ctx = trackedContext([{ kind: "work", reps: 5, sec_per_rep: 4 }]);
	const storage = memoryStorage();
	Object.assign(ctx, {
		progressStorage: storage,
		sessionId: 41,
		contentHash: "hash-1",
		startTime: 1,
		flow: { ...ctx.flow, captureMode: "camera" },
	});
	const kept = () => loadProgress({ sessionId: 41, contentHash: "hash-1" }, storage);
	ctx.observePoseRep({ index: 1 });
	assert.deepEqual(kept().cadence_ms, [2_500]);
	assert.equal(kept().elapsed_sec, 2.5);
	// Once the camera is lost, its count no longer covers the workout.
	ctx.updatePoseStatus({ state: "lost" });
	assert.equal(kept().cadence_ms, null);
});

test("finishing early with the camera completes at once: it happens while paused", () => {
	const ctx = trackedContext([{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 }]);
	ctx.draftWrite = Promise.resolve();
	ctx.flow = {
		...ctx.flow,
		mode: "workout_running",
		captureMode: "camera",
		trackingTrust: "observing",
	};
	ctx.finishingEarly = true;
	ctx.runSegmentCommand({ type: "segmentDone", result: { burpeeCountDone: 1, durationSec: 5 } });
	assert.notEqual(ctx.flow.mode, "workout_running");
	assert.equal(ctx.pendingWorkoutResult, undefined);
});

test("without the camera the workout completes at once", () => {
	const ctx = trackedContext([{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 4 }]);
	ctx.draftWrite = Promise.resolve();
	ctx.flow = { ...ctx.flow, mode: "workout_running", captureMode: "no_camera" };
	ctx.runSegmentCommand({ type: "segmentDone", result: { burpeeCountDone: 2, durationSec: 8 } });
	assert.notEqual(ctx.flow.mode, "workout_running");
});

test("tracking loss keeps workout state but forces timer fallback", () => {
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);
	const timelineBefore = ctx.timeline;
	ctx.flow = { ...ctx.flow, captureMode: "camera" };
	ctx.updatePoseStatus({ state: "lost" });

	assert.equal(ctx.segment.mode, "running");
	assert.equal(ctx.timeline, timelineBefore);
	assert.deepEqual(
		ctx.workoutCompletionResult({ burpeeCountDone: 2, durationSec: 10 }),
		{ burpeeCountDone: 2, durationSec: 10, cadenceMs: [] },
	);
	assert.equal(ctx.trackingCompletion.reason, "tracking_lost");
});

test("count-in hidden and done candidate reps are ignored", () => {
	for (const mode of ["countdown", "done"]) {
		const ctx = trackedContext([
			{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
		]);
		ctx.segment = { ...ctx.segment, mode };
		ctx.observePoseRep({ index: 1 });
		assert.deepEqual(ctx.tracking.cadenceMs, []);
	}

	const hidden = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);
	hidden.segment = {
		...hidden.segment,
		clock: { ...hidden.segment.clock, hiddenAt: 1_000 },
	};
	hidden.observePoseRep({ index: 1 });
	assert.deepEqual(hidden.tracking.cadenceMs, []);
});

test("countdown completion while hidden records hidden state and rejects a rep", () => {
	const originalNow = performance.now;
	const originalVisibility = document.visibilityState;
	performance.now = () => 500;
	document.visibilityState = "hidden";
	const ctx = mountedTrackedCountdown([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);

	try {
		ctx.beginSegment();
		ctx.observePoseRep({ index: 1 });

		assert.equal(ctx.segment.mode, "running");
		assert.equal(ctx.segment.clock.startTime, 500);
		assert.equal(ctx.segment.clock.hiddenAt, 500);
		assert.equal(ctx.hiddenAt, 500);
		assert.equal(ctx.rafId, null);
		assert.deepEqual(ctx.tracking.cadenceMs, []);
	} finally {
		ctx.destroyed();
		performance.now = originalNow;
		document.visibilityState = originalVisibility;
	}
});

test("hidden work candidates are rejected before visibility dispatch", () => {
	const originalVisibility = document.visibilityState;
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);

	try {
		document.visibilityState = "hidden";
		ctx.observePoseRep({ index: 1 });

		assert.equal(ctx.segment.mode, "running");
		assert.equal(ctx.segment.clock.hiddenAt, null);
		assert.deepEqual(ctx.tracking.cadenceMs, []);
	} finally {
		document.visibilityState = originalVisibility;
	}
});

test("visibility restoration after hidden countdown resumes at zero elapsed", () => {
	const originalNow = performance.now;
	const originalVisibility = document.visibilityState;
	let now = 500;
	performance.now = () => now;
	document.visibilityState = "hidden";
	const ctx = mountedTrackedCountdown([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);

	try {
		ctx.beginSegment();
		now = 800;
		document.visibilityState = "visible";
		ctx.onVisibility();
		ctx.tick();

		assert.equal(ctx.segment.mode, "running");
		assert.equal(ctx.segment.clock.startTime, 800);
		assert.equal(ctx.segment.clock.hiddenAt, null);
		assert.equal(ctx.segment.clock.elapsedSec, 0);
	} finally {
		ctx.destroyed();
		performance.now = originalNow;
		document.visibilityState = originalVisibility;
	}
});

test("hidden pause overlap resumes once and accepts the next work rep", () => {
	const originalNow = performance.now;
	const originalVisibility = document.visibilityState;
	let now = 100;
	performance.now = () => now;
	document.visibilityState = "visible";
	const ctx = mountedTrackedCountdown([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);

	try {
		ctx.beginSegment();
		now = 500;
		document.visibilityState = "hidden";
		ctx.onVisibility();
		now = 700;
		ctx.pause();
		now = 800;
		document.visibilityState = "visible";
		ctx.onVisibility();
		now = 1_000;
		ctx.resume();
		now = 1_200;
		ctx.tick();
		ctx.observePoseRep({ index: 1 });

		assert.equal(ctx.segment.mode, "running");
		assert.equal(ctx.segment.clock.startTime, 600);
		assert.equal(ctx.segment.clock.pauseTime, null);
		assert.equal(ctx.segment.clock.hiddenAt, null);
		assert.equal(ctx.hiddenAt, null);
		assert.equal(ctx.segment.clock.elapsedSec, 0.6);
		assert.deepEqual(ctx.tracking.cadenceMs, [600]);
	} finally {
		ctx.destroyed();
		performance.now = originalNow;
		document.visibilityState = originalVisibility;
	}
});

test("main-work start resets the detector and starts observation", () => {
	const ctx = buildHarness({ poseTrackerReady: true });
	const tracker = ctx.el.querySelector("#pose-tracker");
	let resets = 0;
	tracker.addEventListener("pose-tracker:reset", () => {
		resets += 1;
	});
	ctx.activeSegment = "workout";
	ctx.tracking = updateTrackingStatus(initialTrackingObserver(), "live");
	ctx.trackerReadiness = "ready";
	ctx.dispatchSegment({
		type: "SEGMENT_READY",
		timeline: [{ kind: "work", reps: 2, sec_per_rep: 4 }],
		burpeeCountTarget: 2,
	});
	ctx.dispatchSegment({ type: "COUNTDOWN_START", now: 0 });

	ctx.beginSegment();

	assert.equal(resets, 1);
	assert.equal(ctx.tracking.mode, "observing");
});

test("detector reset after resume preserves accepted cadence", () => {
	const ctx = trackedContext([
		{ kind: "work", reps: 2, sec_per_rep: 4, sec_per_burpee: 3 },
	]);
	const tracker = ctx.el.querySelector("#pose-tracker");
	let resets = 0;
	tracker.addEventListener("pose-tracker:reset", () => {
		resets += 1;
	});
	ctx.observePoseRep({ index: 1 });
	ctx.segment = {
		...ctx.segment,
		mode: "paused",
		clock: { ...ctx.segment.clock, startTime: 0, pauseTime: 0 },
	};
	ctx.paused = true;
	ctx.startTime = 0;

	ctx.resume();
	ctx.segment = {
		...ctx.segment,
		clock: { ...ctx.segment.clock, elapsedSec: 3.5 },
	};
	ctx.observePoseRep({ index: 2 });

	assert.equal(resets, 1);
	assert.deepEqual(ctx.tracking.cadenceMs, [2_500, 3_500]);
	assert.equal(ctx.tracking.lastIndex, 2);
	assert.equal(ctx.tracking.mode, "observing");
});

const trackerPoint = (score = 0.9, x = 0.5, y = 0.5) => ({ score, x, y });

function trackerSample({
	tMs = 0,
	closeness = 0.2,
	confidence = 0.9,
	leftWristY = null,
} = {}) {
	return {
		tMs,
		closeness,
		confidence,
		features: { visibleFraction: 0.5 },
		keypoints: {
			left_shoulder: trackerPoint(0.9, 0.42, 0.25),
			right_shoulder: trackerPoint(0.9, 0.58, 0.25),
			left_hip: trackerPoint(0.9, 0.45, 0.5),
			right_hip: trackerPoint(0.9, 0.55, 0.5),
			left_knee: trackerPoint(0.9, 0.46, 0.72),
			...(leftWristY === null
				? {}
				: { left_wrist: trackerPoint(0.9, 0.42, leftWristY) }),
		},
	};
}

function trackerFrame(sample, poseCount = 1) {
	return {
		poses: Array.from({ length: poseCount }, () => ({})),
		sample,
	};
}

function poseTrackerHarness({
	frames = [],
	holdDetector = false,
	getUserMedia,
	estimatePoses,
	detectorThrowsAfterReady = false,
	trackerElement = null,
} = {}) {
	const pushes = [];
	const localEvents = [];
	const events = [];
	const animationFrames = [];
	const cancelledAnimationFrameIds = [];
	const tracker = trackerElement || new FakeElement("div");
	tracker.id = "pose-tracker";

	const video = new FakeElement("video");
	video.id = "pose-tracker-preview";
	video.videoWidth = 640;
	video.videoHeight = 480;
	video.readyState = 4;
	video.paused = false;
	video.play = async () => {};
	video.getBoundingClientRect = () => ({ width: 320, height: 240 });

	const context = {
		setTransform() {},
		clearRect() {},
	};
	const canvas = new FakeElement("canvas");
	canvas.id = "pose-tracker-canvas";
	canvas.getBoundingClientRect = () => ({ width: 320, height: 240 });
	canvas.getContext = () => context;
	tracker.append(video, canvas);

	for (const type of [
		"pose-tracker:started",
		"pose-tracker:start-failed",
		"pose-tracker:readiness",
		"pose-tracker:rep",
		"pose-tracker:status",
		"pose-tracker:gesture-confirm",
		"pose-tracker:gesture-timeout",
		"pose-tracker:trace-chunk",
		"pose-tracker:finished",
	]) {
		tracker.addEventListener(type, (event) => {
			localEvents.push(event);
			events.push({ type: event.type, detail: event.detail });
		});
	}

	let nowMs = 0;
	let currentFrame = null;
	let consumedFrames = 0;
	let inferenceCalls = 0;
	const stoppedTrack = {
		stopped: false,
		stopCalls: 0,
		stop() {
			this.stopped = true;
			this.stopCalls += 1;
		},
	};
	const detector = {
		disposed: false,
		disposeCalls: 0,
		estimatePoses() {
			if (holdDetector) return new Promise(() => {});
			if (estimatePoses) {
				const callIndex = inferenceCalls;
				inferenceCalls += 1;
				return Promise.resolve(estimatePoses(callIndex)).then((frame) => {
					currentFrame = frame;
					consumedFrames += 1;
					return frame.poses;
				});
			}
			if (detectorThrowsAfterReady && consumedFrames === 8) {
				throw new Error("detector exploded");
			}
			currentFrame = frames[consumedFrames];
			if (!currentFrame) throw new Error("unexpected pose frame");
			consumedFrames += 1;
			return currentFrame.poses;
		},
		dispose() {
			this.disposed = true;
			this.disposeCalls += 1;
		},
	};

	let nextTimeoutId = 1;
	let mediaRequests = 0;
	const scheduledTimeouts = new Map();
	const clearedTimeoutIds = [];

	const hook = {
		el: tracker,
		pushEvent(name, payload) {
			pushes.push({ name, payload });
		},
	};
	const poseTracker = createPoseTracker(hook, {
		createBlazePoseDetector: async () => detector,
		mediaDevices: {
			async getUserMedia() {
				mediaRequests += 1;
				if (getUserMedia) return getUserMedia();
				return { getTracks: () => [stoppedTrack] };
			},
		},
		now: () => nowMs,
		requestAnimationFrame(callback) {
			animationFrames.push(callback);
			return animationFrames.length;
		},
		cancelAnimationFrame(id) {
			cancelledAnimationFrameIds.push(id);
		},
		sampleFromPose: () => currentFrame.sample,
		waitForVideoFrame: async () => video,
		webglAvailable: () => true,
		setTimeout(callback) {
			const id = nextTimeoutId;
			nextTimeoutId += 1;
			scheduledTimeouts.set(id, callback);
			return id;
		},
		clearTimeout(id) {
			clearedTimeoutIds.push(id);
			scheduledTimeouts.delete(id);
		},
	});

	const settle = async () => {
		await Promise.resolve();
		await Promise.resolve();
	};
	const settleAll = async () => {
		for (let index = 0; index < 8; index += 1) await Promise.resolve();
	};

	return {
		tracker,
		pushes,
		serverPushes: pushes,
		localEvents,
		events,
		detector,
		impl: poseTracker,
		poseTracker,
		scheduledTimeouts,
		clearedTimeoutIds,
		fireTimeout(id) {
			const callback = scheduledTimeouts.get(id);
			assert.ok(callback, `no timeout scheduled with id ${id}`);
			scheduledTimeouts.delete(id);
			callback();
		},
		get consumedFrames() {
			return consumedFrames;
		},
		get mediaRequests() {
			return mediaRequests;
		},
		get pendingAnimationFrames() {
			return animationFrames.length;
		},
		get cancelledAnimationFrameIds() {
			return [...cancelledAnimationFrameIds];
		},
		get resourceCleanupCalls() {
			return stoppedTrack.stopCalls + detector.disposeCalls;
		},
		flushPromises: settle,
		flushAllPromises: settleAll,
		async mount() {
			await poseTracker.mounted();
			tracker.dispatchEvent(new CustomEvent("pose-tracker:start"));
			await settle();
		},
		async start() {
			tracker.dispatchEvent(new CustomEvent("pose-tracker:start"));
			await settle();
		},
		async startAndArm(step, holdFramesRequired) {
			await poseTracker.mounted();
			tracker.dispatchEvent(
				new CustomEvent("pose-tracker:arm", {
					detail: { step, holdFramesRequired },
				}),
			);
			await this.start();
			await this.runUntilConsumed(frames.length);
		},
		async runUntilConsumed(expectedCount) {
			await settle();
			while (consumedFrames < expectedCount) {
				nowMs += 100;
				const callback = animationFrames.shift();
				assert.ok(
					callback,
					`missing animation frame before sample ${expectedCount}`,
				);
				await callback();
				await settle();
			}
		},
	};
}

function buildPoseTrackerHarness(frames = [], options = {}) {
	return poseTrackerHarness({ ...options, frames });
}

test("pose tracker mount is lazy and emits local startup failure", async () => {
	const harness = poseTrackerHarness({
		getUserMedia: async () => {
			throw new Error("permission denied");
		},
	});
	await harness.impl.mounted();
	assert.equal(harness.mediaRequests, 0);
	harness.tracker.dispatchEvent(new CustomEvent("pose-tracker:start"));
	await harness.flushPromises();
	assert.equal(harness.mediaRequests, 1);
	assert.deepEqual(harness.events.at(-1), {
		type: "pose-tracker:start-failed",
		detail: { reason: "permission denied", stage: "camera_stream" },
	});
	assert.deepEqual(harness.serverPushes, []);
});

test("pose tracker stop is safe while camera startup is pending", async () => {
	let resolveCamera;
	const track = {
		stopped: false,
		stop() {
			this.stopped = true;
		},
	};
	const harness = poseTrackerHarness({
		getUserMedia: () =>
			new Promise((resolve) => {
				resolveCamera = resolve;
			}),
	});
	await harness.impl.mounted();
	harness.tracker.dispatchEvent(new CustomEvent("pose-tracker:start"));
	await harness.flushPromises();
	harness.tracker.dispatchEvent(new CustomEvent("pose-tracker:stop"));
	resolveCamera({ getTracks: () => [track] });
	await harness.flushPromises();
	assert.equal(track.stopped, true);
	assert.equal(
		harness.events.some((event) => event.type === "pose-tracker:started"),
		false,
	);
});

test("stale inference settlement cannot affect a restarted tracker", async () => {
	for (const settlement of ["resolve", "reject"]) {
		let settleStaleInference;
		const harness = poseTrackerHarness({
			estimatePoses(callIndex) {
				if (callIndex === 0) {
					return new Promise((resolve, reject) => {
						settleStaleInference =
							settlement === "resolve"
								? () => resolve(trackerFrame(trackerSample({ confidence: 0.1 }), 0))
								: () => reject(new Error("stale detector exploded"));
					});
				}
				return trackerFrame(trackerSample());
			},
		});

		await harness.impl.mounted();
		await harness.start();
		harness.tracker.dispatchEvent(new CustomEvent("pose-tracker:stop"));
		await harness.start();
		await harness.flushAllPromises();
		const cleanupCalls = harness.resourceCleanupCalls;
		assert.equal(harness.pendingAnimationFrames, 1, settlement);

		settleStaleInference();
		await harness.flushAllPromises();

		assert.equal(harness.pendingAnimationFrames, 1, settlement);
		assert.equal(harness.resourceCleanupCalls, cleanupCalls, settlement);
		assert.equal(
			harness.events.some(
				(event) =>
					event.type === "pose-tracker:status" && event.detail.state === "lost",
			),
			false,
			settlement,
		);
	}
});

test("camera gesture cannot confirm while readiness is not_ready", async () => {
	const gestureFrames = Array.from({ length: 4 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100, leftWristY: 0.1 }), 0),
	);
	const harness = poseTrackerHarness({ frames: gestureFrames });
	await harness.startAndArm("camera_setup", 3);
	assert.equal(
		harness.events.some((event) => event.type === "pose-tracker:gesture-confirm"),
		false,
	);
});

test("detector exception emits local readiness loss and lost status", async () => {
	const readyFrames = Array.from({ length: 8 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 })),
	);
	const harness = poseTrackerHarness({
		frames: readyFrames,
		detectorThrowsAfterReady: true,
	});
	await harness.impl.mounted();
	await harness.start();
	await harness.runUntilConsumed(8);
	await harness.runUntilConsumed(9).catch(() => {});
	assert.equal(harness.tracker.dataset.poseTrackerReady, undefined);
	assert.deepEqual(harness.events.slice(-2), [
		{
			type: "pose-tracker:readiness",
			detail: { state: "not_ready" },
		},
		{
			type: "pose-tracker:status",
			detail: { state: "lost", reason: "detector_error" },
		},
	]);
	assert.deepEqual(harness.serverPushes, []);
});

test("session hook removes pose observer listeners on destroy", () => {
	const ctx = buildHarness({ poseTrackerReady: true });
	ctx.handleEvent = () => {};

	ctx.mounted();

	assert.equal(ctx.el.listenerCount("pose-tracker:rep"), 1);
	assert.equal(ctx.el.listenerCount("pose-tracker:status"), 1);
	assert.equal(ctx.el.listenerCount("pose-tracker:readiness"), 1);
	ctx.el.dispatchEvent(
		new CustomEvent("pose-tracker:readiness", {
			detail: { state: "ready" },
			bubbles: true,
		}),
	);
	assert.equal(ctx.trackerReadiness, "ready");

	ctx.destroyed();

	assert.equal(ctx.el.listenerCount("pose-tracker:rep"), 0);
	assert.equal(ctx.el.listenerCount("pose-tracker:status"), 0);
	assert.equal(ctx.el.listenerCount("pose-tracker:readiness"), 0);
});

test("root click and keydown controls are inert after hook destruction", async () => {
	const ctx = buildHarness({
		poseTrackerReady: null,
		choices: { camera: true, warmup: true },
	});
	const ring = new FakeElement("div");
	ring.id = "ring-container";
	ctx.el.append(ring);
	ctx.mounted();
	await ctx.started;

	assert.equal(ctx.el.listenerCount("click"), 1);
	assert.equal(ctx.el.listenerCount("keydown"), 1);
	assert.equal(ctx.flow.mode, "camera_starting");
	ctx.dispatchFlow({ type: "CAMERA_START_FAILED", reason: "x" });
	click(ctx, "camera-setup-retry");
	assert.equal(ctx.flow.mode, "camera_starting");
	ctx.dispatchFlow({ type: "CAMERA_START_FAILED", reason: "x" });

	let pauseToggles = 0;
	ctx.startTime = 0;
	ctx.togglePause = () => {
		pauseToggles += 1;
	};
	let mountedKeyPrevented = false;
	ctx.el.dispatchEvent({
		type: "keydown",
		target: ring,
		key: "Enter",
		repeat: false,
		preventDefault() {
			mountedKeyPrevented = true;
		},
	});
	assert.equal(pauseToggles, 1);
	assert.equal(mountedKeyPrevented, true);

	ctx.destroyed();
	assert.equal(ctx.el.listenerCount("click"), 0);
	assert.equal(ctx.el.listenerCount("keydown"), 0);

	click(ctx, "camera-setup-retry");
	let destroyedKeyPrevented = false;
	ctx.el.dispatchEvent({
		type: "keydown",
		target: ring,
		key: "Enter",
		repeat: false,
		preventDefault() {
			destroyedKeyPrevented = true;
		},
	});

	assert.equal(ctx.flow.mode, "camera_error");
	assert.equal(pauseToggles, 1);
	assert.equal(destroyedKeyPrevented, false);
});

test("visibility restoration resets detector phase", () => {
	const ctx = buildHarness({ poseTrackerReady: true });
	const tracker = ctx.el.querySelector("#pose-tracker");
	ctx.handleEvent = () => {};
	ctx.mounted();
	ctx.flow = { ...ctx.flow, mode: "workout_running" };
	ctx.activeSegment = "workout";
	ctx.timeline = [{ kind: "work", reps: 2, sec_per_rep: 4 }];
	ctx.segment = {
		...initialSegmentState(),
		mode: "running",
		timeline: ctx.timeline,
		clock: {
			...initialSegmentState().clock,
			startTime: 100,
			totalDurationSec: 8,
		},
	};
	ctx.startTime = 100;
	let resets = 0;
	tracker.addEventListener("pose-tracker:reset", () => {
		resets += 1;
	});
	const originalNow = performance.now;
	const originalVisibility = document.visibilityState;
	let now = 500;
	performance.now = () => now;

	try {
		document.visibilityState = "hidden";
		ctx.onVisibility();
		now = 800;
		document.visibilityState = "visible";
		ctx.onVisibility();

		assert.equal(resets, 1);
	} finally {
		performance.now = originalNow;
		document.visibilityState = originalVisibility;
		ctx.destroyed();
	}
});

function mountedFlowHarness(options = {}) {
	const ctx = buildHarness(options);
	ctx.handleEvent = () =>
		assert.fail("SessionHook must not await session_ready");
	ctx.mounted();
	ctx.audio = {
		ensureRunning() {},
		stop() {},
		playLeadBeep() {},
		playRepBeep() {},
		playLastRepBeep() {},
		playCountedClick() {},
		playRestChime() {},
		playLostBuzz() {},
		close() {},
	};
	ctx.wakeLock = {
		acquire() {},
		release() {},
		reacquireWhenVisible() {},
	};
	return ctx;
}

// Finish early asks first, like Abort: the first tap arms it, the second finishes.
function tapFinishEarly(ctx) {
	click(ctx, "finish-early-btn");
	click(ctx, "finish-early-btn");
}

function click(ctx, id) {
	let prevented = false;
	ctx.el.dispatchEvent({
		type: "click",
		target: ctx.el.querySelector(`#${id}`),
		preventDefault() {
			prevented = true;
		},
	});
	return prevented;
}

function trackerEvent(ctx, type, detail = {}) {
	ctx.el.dispatchEvent(new CustomEvent(type, { detail, bubbles: true }));
}

test("mount bootstraps the local flow synchronously from the root dataset", () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });

	assert.equal(ctx.flow.mode, "starting");
	assert.equal(ctx.sessionId, 41);
	assert.equal(ctx.contentHash, "hash-1");
	assert.equal(ctx.sourceKind, "plan");
	assert.equal(ctx.clientSessionId, "client-1");
	assert.deepEqual(ctx.timeline, []);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("mount keeps source-v2 work and rest payloads intact", () => {
	const ctx = buildHarness({ poseTrackerReady: true });
	const payload = {
		program_id: 99,
		program_hash: "source-v2",
		target_reps: 5,
		target_duration_sec: 14,
		events: [
			{ kind: "work", reps: 2, sec_per_rep: 2, sec_per_burpee: 1 },
			{ kind: "rest", duration_sec: 4 },
			{ kind: "work", reps: 3, sec_per_rep: 2, sec_per_burpee: 1 },
		],
	};
	ctx.el.dataset.sessionProgram = JSON.stringify(payload);
	ctx.handleEvent = () =>
		assert.fail(
			"SessionHook must not await session_ready for source-v2 payloads",
		);

	ctx.mounted();

	assert.deepEqual(workoutTimelineFromProgram(ctx.program), payload.events);
	assert.equal(programBurpeeCount(ctx.program), payload.target_reps);
	ctx.destroyed();
});

const flushHookPromises = () => new Promise((resolve) => setImmediate(resolve));

function completionDraft(overrides = {}) {
	return {
		session_id: 41,
		content_hash: "hash-1",
		client_session_id: "client-1",
		burpee_count_actual: 4,
		burpee_count_planned: 5,
		duration_sec_actual: 9,
		duration_sec_planned: 10,
		tracking: {
			enabled: true,
			trust: "finished",
			reason: null,
			detected_reps: 4,
			detected_duration_sec: 9,
			cadence_ms: [2_000, 4_000, 6_000, 8_000],
		},
		mood: 1,
		tags: ["great_energy"],
		context_low_energy: false,
		context_high_energy: false,
		context_heat_affected: false,
		primary_limiter: null,
		preference_feedback: null,
		note_post: "Strong finish",
		...overrides,
	};
}

test("trace chunks serialize without blocking the tracker event callback", async () => {
	let resolveFirst;
	const calls = [];
	const store = {
		loadDraft: async () => null,
		appendTraceChunk(sessionId, clientSessionId, chunk) {
			assert.equal(sessionId, 41);
			assert.equal(clientSessionId, "client-1");
			calls.push(structuredClone(chunk));
			if (chunk.chunk_index === 0) {
				return new Promise((resolve) => {
					resolveFirst = resolve;
				});
			}
			return Promise.resolve();
		},
	};
	let openCalls = 0;
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => {
			openCalls += 1;
			return store;
		},
	});

	const firstChunk = { chunk_index: 0, payload: { frame: 0 } };
	const secondChunk = { chunk_index: 1, payload: { frame: 1 } };
	const firstResult = ctx.el.dispatchEvent(
		new CustomEvent("pose-tracker:trace-chunk", {
			detail: { chunk: firstChunk },
			bubbles: true,
		}),
	);
	ctx.el.dispatchEvent(
		new CustomEvent("pose-tracker:trace-chunk", {
			detail: { chunk: secondChunk },
			bubbles: true,
		}),
	);
	await flushHookPromises();

	assert.equal(firstResult, true);
	assert.equal(openCalls, 1);
	assert.deepEqual(calls, [firstChunk]);
	resolveFirst();
	await ctx.traceWrite;
	assert.deepEqual(calls, [firstChunk, secondChunk]);
	assert.equal(ctx.el.listenerCount("pose-tracker:trace-chunk"), 1);
	ctx.destroyed();
	assert.equal(ctx.el.listenerCount("pose-tracker:trace-chunk"), 0);
});

test("storage rejection leaves the local workout and completion operational", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => {
			throw new Error("storage failed");
		},
	});

	await ctx.started;
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();
	await flushHookPromises();

	assert.equal(ctx.traceRetentionAvailable, false);
	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.burpeeCountActual, 5);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("trace write rejection degrades retention without changing workout flow", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({
			loadDraft: async () => null,
			appendTraceChunk: async () => {
				throw new Error("write failed");
			},
		}),
	});
	await ctx.started;
	const flow = ctx.flow;
	trackerEvent(ctx, "pose-tracker:trace-chunk", {
		chunk: { chunk_index: 0, payload: { frame: 0 } },
	});
	await ctx.traceWrite;

	assert.equal(ctx.traceRetentionAvailable, false);
	assert.equal(ctx.flow, flow);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("completion display and every stable edit queue the full draft", async () => {
	const saved = [];
	const store = {
		loadDraft: async () => null,
		async saveDraft(draft) {
			saved.push(structuredClone(draft));
		},
	};
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => store,
	});
	await ctx.draftRestore;
	const renderCompletion = ctx.renderer.renderCompletion.bind(ctx.renderer);
	ctx.renderer.renderCompletion = (completion) => {
		assert.ok(ctx.inMemoryCompletionDraft, "draft must be queued before render");
		renderCompletion(completion);
	};
	ctx.flow = {
		...ctx.flow,
		mode: "workout_running",
		captureMode: "camera",
		trackingTrust: "observing",
		workoutTimeline: [{ kind: "work", reps: 5, sec_per_rep: 2 }],
	};
	ctx.dispatchFlow({
		type: "SESSION_DONE",
		result: {
			burpeeCountDone: 4,
			durationSec: 9,
			detectedReps: 4,
			detectedDurationSec: 9,
			cadenceMs: [2_000, 4_000, 6_000, 8_000],
		},
	});
	await ctx.draftWrite;

	assert.equal(saved.length, 1);
	assert.deepEqual(
		saved[0],
		completionDraft({
			client_session_id: "client-1",
			burpee_count_provenance: "scheduled",
			scheduled_reps_done: 4,
			// A camera still watching when the workout ends never finished counting.
			tracking: {
				enabled: true,
				trust: "degraded",
				reason: "tracking_incomplete",
				detected_reps: 4,
				detected_duration_sec: 9,
				cadence_ms: [2_000, 4_000, 6_000, 8_000],
			},
			mood: null,
			ended_early: false,
			tags: [],
			context_low_energy: false,
			context_high_energy: false,
			context_heat_affected: false,
			primary_limiter: null,
			preference_feedback: null,
			note_post: "",
		}),
	);

	click(ctx, "completion-reps-more");
	await ctx.draftWrite;
	assert.equal(saved.at(-1).burpee_count_actual, 5);
	assert.equal(saved.at(-1).burpee_count_provenance, "manual");
	assert.equal(ctx.el.querySelector("#session-actual-reps").textContent, "5");

	const mood = ctx.el
		.querySelectorAll("[data-mood]")
		.find((button) => button.dataset.mood === "1");
	ctx.el.dispatchEvent({ type: "click", target: mood });
	await ctx.draftWrite;
	assert.equal(saved.at(-1).mood, 1);

	const note = ctx.el.querySelector("#completion-note-input");
	note.value = "Strong finish";
	ctx.el.dispatchEvent({ type: "input", target: note });
	await ctx.draftWrite;
	assert.equal(saved.at(-1).note_post, "Strong finish");
	assert.equal(saved.length, 4);
	ctx.destroyed();
});

test("an older camera draft that never says where its count came from is the camera's", async () => {
	const draft = completionDraft();
	delete draft.burpee_count_provenance;
	draft.tracking = { ...draft.tracking, trust: "finished", detected_reps: 4 };
	draft.burpee_count_actual = 4;
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({ loadDraft: async () => draft }),
	});
	await ctx.draftRestore;
	assert.equal(ctx.flow.completion.burpeeCountProvenance, "camera_confirmed");
	assert.equal(
		ctx.el.querySelector("#session-count-source-text").textContent,
		"Counted by camera",
	);
	ctx.destroyed();
});

test("a draft saved with an unsettled camera opens as one that lost tracking", async () => {
	const draft = completionDraft();
	draft.tracking = { ...draft.tracking, trust: "arming" };
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({ loadDraft: async () => draft }),
	});
	await ctx.draftRestore;
	assert.equal(ctx.completionPayload().tracking.trust, "degraded");
	ctx.destroyed();
});

test("exact session draft resumes while preserving the server client UUID", async () => {
	const store = { loadDraft: async () => completionDraft() };
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => store,
	});
	await ctx.draftRestore;

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.clientSessionId, "client-1");
	assert.equal(ctx.el.dataset.clientSessionId, "client-1");
	assert.equal(ctx.el.querySelector("#session-actual-reps").textContent, "4");
	assert.equal(
		ctx.el.querySelector("#completion-note-input").value,
		"Strong finish",
	);
	assert.equal(
		ctx.el
			.querySelectorAll("[data-mood]")
			.find((button) => button.dataset.mood === "1")
			.getAttribute("aria-pressed"),
		"true",
	);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("degraded tracking reason survives completion draft round-trip exactly", async () => {
	const saved = [];
	const first = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({
			loadDraft: async () => null,
			async saveDraft(draft) {
				saved.push(structuredClone(draft));
			},
		}),
	});
	await first.draftRestore;
	first.flow = {
		...first.flow,
		mode: "workout_running",
		captureMode: "camera",
		trackingTrust: "degraded",
		trackingReason: "confidence_lost/core-pose",
		workoutTimeline: [{ kind: "work", reps: 5, sec_per_rep: 2 }],
	};
	first.dispatchFlow({
		type: "SESSION_DONE",
		result: { burpeeCountDone: 4, durationSec: 9 },
	});
	await first.draftWrite;

	assert.equal(saved.length, 1);
	assert.equal(saved[0].tracking.reason, "confidence_lost/core-pose");
	first.destroyed();

	const restoredWrites = [];
	const restored = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({
			loadDraft: async () => saved[0],
			async saveDraft(draft) {
				restoredWrites.push(structuredClone(draft));
			},
		}),
	});
	await restored.draftRestore;
	await restored.draftWrite;

	assert.equal(restored.flow.mode, "completion_review");
	assert.equal(restored.flow.trackingReason, "confidence_lost/core-pose");
	assert.equal(
		restoredWrites.at(-1).tracking.reason,
		"confidence_lost/core-pose",
	);
	assert.deepEqual(restored.events, []);
	restored.destroyed();
});

test("draft load settlement after destroy cannot restore, render, or save", async () => {
	let resolveDraft;
	let signalLoadStarted;
	const draftPending = new Promise((resolve) => {
		resolveDraft = resolve;
	});
	const loadStarted = new Promise((resolve) => {
		signalLoadStarted = resolve;
	});
	const saved = [];
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({
			loadDraft() {
				signalLoadStarted();
				return draftPending;
			},
			async saveDraft(draft) {
				saved.push(draft);
			},
		}),
	});
	await loadStarted;
	const dispatched = [];
	const dispatchFlow = ctx.dispatchFlow.bind(ctx);
	ctx.dispatchFlow = (event) => {
		dispatched.push(event.type);
		dispatchFlow(event);
	};
	let completionRenders = 0;
	ctx.renderer.renderCompletion = () => {
		completionRenders += 1;
	};

	ctx.destroyed();
	resolveDraft(completionDraft());
	await ctx.draftRestore;
	await ctx.draftWrite;

	await ctx.started;
	assert.equal(ctx.flow.mode, "starting");
	assert.equal(ctx.clientSessionId, "client-1");
	assert.deepEqual(dispatched, []);
	assert.equal(completionRenders, 0);
	assert.deepEqual(saved, []);
});

test("mismatched session, content hash, or client draft is ignored", async () => {
	for (const mismatch of [
		{ session_id: 42 },
		{ content_hash: "other-hash" },
		{ client_session_id: "other-client" },
	]) {
		const ctx = mountedFlowHarness({
			poseTrackerReady: true,
			openSessionStore: async () => ({
				loadDraft: async () => completionDraft(mismatch),
			}),
		});
		await ctx.started;
		assert.equal(ctx.flow.mode, "workout_running");
		assert.equal(ctx.clientSessionId, "client-1");
		ctx.destroyed();
	}
});

test("camera through completion review requires no server event", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: false },
	});
	const tracker = ctx.el.querySelector("#pose-tracker");
	const trackerCommands = [];
	for (const type of [
		"pose-tracker:start",
		"pose-tracker:stop",
		"pose-tracker:arm",
	]) {
		tracker.addEventListener(type, (event) =>
			trackerCommands.push({ type, detail: event.detail }),
		);
	}
	const heading = () => ctx.el.querySelector("#camera-setup-heading").textContent;

	await ctx.started;
	assert.equal(ctx.flow.mode, "camera_starting");
	assert.equal(ctx.el.querySelector("#session-camera-setup").hidden, false);
	assert.equal(heading(), "Starting camera");
	trackerEvent(ctx, "pose-tracker:started");
	assert.equal(heading(), "Step into frame");
	trackerEvent(ctx, "pose-tracker:readiness", { state: "ready" });
	assert.equal(heading(), "Hand up");
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "camera_setup" });
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	// The camera's count waits a moment for a last rep that stands up after the timer.
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.completeWorkoutSegment();

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(
		ctx.el.querySelector("#session-completion-review").hidden,
		false,
	);
	assert.equal(ctx.el.querySelector("#session-actual-reps").textContent, "5");
	assert.equal(
		ctx.el.querySelector("#session-actual-duration").textContent,
		"0:10",
	);
	assert.deepEqual(ctx.events, []);
	assert.ok(
		trackerCommands.some(
			({ type, detail }) => type === "pose-tracker:arm" && detail?.step === null,
		),
	);
	ctx.destroyed();
});

test("completed workout stays quiescent across hidden and visible lifecycle", async () => {
	const originalVisibility = document.visibilityState;
	const originalRequestAnimationFrame = globalThis.requestAnimationFrame;
	const scheduledFrames = [];
	globalThis.requestAnimationFrame = (callback) => {
		scheduledFrames.push(callback);
		return scheduledFrames.length;
	};

	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	let wakeLockReleases = 0;
	let wakeLockReacquires = 0;
	ctx.wakeLock = {
		acquire() {},
		release() {
			wakeLockReleases += 1;
		},
		reacquireWhenVisible() {
			wakeLockReacquires += 1;
		},
	};

	try {
		await ctx.started;
		ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
		ctx.startTime = 1;
		scheduledFrames.length = 0;
		ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
		ctx.completeWorkoutSegment();

		assert.equal(ctx.flow.mode, "completion_review");
		assert.equal(
			ctx.el.querySelector("#session-completion-review").hidden,
			false,
		);
		assert.equal(ctx.activeSegment, null);
		assert.equal(ctx.startTime, null);
		assert.equal(ctx.rafId, null);
		assert.equal(ctx.countdownTimeoutId, null);
		assert.equal(ctx.countdownRafId, null);
		assert.equal(wakeLockReleases, 1);
		const completedFlow = ctx.flow;
		const completedSegment = ctx.segment;

		document.visibilityState = "hidden";
		ctx.onVisibility();
		document.visibilityState = "visible";
		ctx.onVisibility();

		assert.deepEqual(scheduledFrames, []);
		assert.equal(wakeLockReacquires, 0);
		assert.equal(ctx.segment, completedSegment);
		assert.equal(ctx.flow, completedFlow);
		assert.equal(ctx.segment.mode, "done");
		assert.equal(ctx.flow.mode, "completion_review");
		assert.equal(
			ctx.el.querySelector("#session-completion-review").hidden,
			false,
		);
	} finally {
		document.visibilityState = originalVisibility;
		globalThis.requestAnimationFrame = originalRequestAnimationFrame;
		ctx.destroyed();
	}
});

test("camera failure during workout keeps timer result authoritative", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: true },
	});
	await ctx.started;
	trackerEvent(ctx, "pose-tracker:started");
	trackerEvent(ctx, "pose-tracker:readiness", { state: "ready" });
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "camera_setup" });
	assert.equal(ctx.flow.mode, "warmup_running");
	ctx.dispatchFlow({ type: "SEGMENT_DONE", segment: "warmup" });
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	trackerEvent(ctx, "pose-tracker:status", {
		state: "lost",
		reason: "detector_error",
	});
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();

	assert.equal(ctx.flow.trackingTrust, "degraded");
	assert.equal(ctx.flow.completion.burpeeCountActual, 5);
	assert.deepEqual(ctx.flow.completion.cadenceMs, []);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("without the camera, play is the only tap before the countdown", async () => {
	for (const [warmup, segment] of [
		[true, "warmup"],
		[false, "workout"],
	]) {
		const ctx = mountedFlowHarness({
			poseTrackerReady: true,
			choices: { camera: false, warmup },
		});
		const arms = [];
		ctx.el
			.querySelector("#pose-tracker")
			.addEventListener("pose-tracker:arm", (event) => arms.push(event.detail));
		await ctx.started;

		assert.equal(ctx.flow.mode, `${segment}_running`);
		assert.equal(ctx.activeSegment, segment);
		assert.equal(ctx.countdownCount, 5);
		assert.equal(
			ctx.el.querySelector("#session-runner-client").hidden,
			false,
		);
		assert.deepEqual(arms, []);
		ctx.destroyed();
	}
});

test("manual no-camera journey reaches local completion review", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	assert.equal(ctx.flow.mode, "workout_running");
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(
		ctx.el.querySelector("#session-completion-review").hidden,
		false,
	);
	assert.equal(ctx.el.querySelector("#session-actual-reps").textContent, "5");
	assert.equal(
		ctx.el.querySelector("#session-actual-duration").textContent,
		"0:10",
	);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("a stored draft opens the finish screen and never starts", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: true },
		openSessionStore: async () => ({
			loadDraft: async () => completionDraft(),
		}),
	});
	const starts = [];
	ctx.el
		.querySelector("#pose-tracker")
		.addEventListener("pose-tracker:start", () => starts.push(true));
	await ctx.started;

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.activeSegment, null);
	assert.deepEqual(starts, []);
	ctx.destroyed();
});

test("a second raised hand cannot restart the warmup", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: true },
	});
	await ctx.started;
	trackerEvent(ctx, "pose-tracker:started");
	trackerEvent(ctx, "pose-tracker:readiness", { state: "ready" });
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "camera_setup" });
	const firstSegment = ctx.segment;
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "camera_setup" });
	assert.equal(ctx.segment, firstSegment);
	assert.equal(ctx.flow.mode, "warmup_running");
	ctx.destroyed();
});

test("delayed stale gesture confirms cannot act once the camera has started", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: false },
	});
	await ctx.started;
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "camera_setup" });
	assert.equal(ctx.flow.mode, "camera_starting");
	trackerEvent(ctx, "pose-tracker:started");
	trackerEvent(ctx, "pose-tracker:readiness", { state: "ready" });
	trackerEvent(ctx, "pose-tracker:gesture-confirm");
	assert.equal(ctx.flow.mode, "camera_setup");
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "warmup" });
	assert.equal(ctx.flow.mode, "camera_setup");
	ctx.destroyed();
});

test("camera escape actions use stable copy and stop locally", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: true },
	});
	const tracker = ctx.el.querySelector("#pose-tracker");
	const commands = [];
	tracker.addEventListener("pose-tracker:arm", (event) =>
		commands.push({ type: event.type, detail: event.detail }),
	);
	tracker.addEventListener("pose-tracker:stop", (event) =>
		commands.push({ type: event.type, detail: event.detail }),
	);
	await ctx.started;
	trackerEvent(ctx, "pose-tracker:started");
	assert.equal(
		ctx.el.querySelector("#camera-setup-continue").textContent,
		"Continue without camera",
	);
	click(ctx, "camera-setup-continue");

	assert.equal(ctx.flow.captureMode, "no_camera");
	assert.equal(ctx.flow.mode, "warmup_running");
	assert.equal(ctx.activeSegment, "warmup");
	assert.deepEqual(commands.slice(-2), [
		{
			type: "pose-tracker:arm",
			detail: { step: null, holdFramesRequired: 0 },
		},
		{ type: "pose-tracker:stop", detail: undefined },
	]);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("ready armed camera-setup dispatches one gesture-confirm when wrist streak completes", async () => {
	const readyFrames = Array.from({ length: 8 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 })),
	);
	const raisedFrames = Array.from({ length: 3 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: 800 + index * 100, leftWristY: 0.1 })),
	);
	const harness = buildPoseTrackerHarness([...readyFrames, ...raisedFrames]);

	await harness.impl.mounted();
	harness.tracker.dispatchEvent(
		new CustomEvent("pose-tracker:arm", {
			detail: { step: "camera_setup", holdFramesRequired: 3 },
		}),
	);

	await harness.start();
	await harness.runUntilConsumed(11);

	assert.deepEqual(
		harness.localEvents
			.filter(({ type }) => type === "pose-tracker:gesture-confirm")
			.map(({ detail }) => detail),
		[{ step: "camera_setup" }],
	);

	harness.poseTracker.destroyed();
});

test("camera setup auto-timer does not start until readiness is actually achieved", async () => {
	// Regression test: arming happens the instant the user picks tracked
	// mode, well before the pose network has ever seen a stable person in
	// frame. The auto-confirm timer must not start ticking until readiness
	// genuinely becomes ready/optimal -- otherwise camera setup silently
	// auto-confirms ~1.5s after arming regardless of whether anyone is even
	// in the picture.
	const notReadyFrames = Array.from({ length: 3 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 }), 0),
	);
	const harness = buildPoseTrackerHarness(notReadyFrames);

	await harness.impl.mounted();
	harness.tracker.dispatchEvent(
		new CustomEvent("pose-tracker:arm", {
			detail: { step: "camera_setup", holdFramesRequired: 15 },
		}),
	);

	await harness.start();
	await harness.runUntilConsumed(3);

	assert.equal(harness.scheduledTimeouts.size, 0);
	assert.equal(harness.tracker.dataset.poseTrackerReady, undefined);

	harness.poseTracker.destroyed();
});

test("camera setup auto-timer starts once readiness becomes ready while armed", async () => {
	const readyFrames = Array.from({ length: 8 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 })),
	);
	const harness = buildPoseTrackerHarness(readyFrames);

	await harness.impl.mounted();
	harness.tracker.dispatchEvent(
		new CustomEvent("pose-tracker:arm", {
			detail: { step: "camera_setup", holdFramesRequired: 15 },
		}),
	);

	await harness.start();
	await harness.runUntilConsumed(7);
	assert.equal(harness.scheduledTimeouts.size, 0);

	await harness.runUntilConsumed(8);
	assert.equal(harness.tracker.dataset.poseTrackerReady, "true");
	assert.equal(harness.scheduledTimeouts.size, 1);

	const [timeoutId] = harness.scheduledTimeouts.keys();
	harness.fireTimeout(timeoutId);

	assert.deepEqual(
		harness.localEvents
			.filter(({ type }) => type === "pose-tracker:gesture-confirm")
			.map(({ type }) => type),
		["pose-tracker:gesture-confirm"],
	);

	harness.poseTracker.destroyed();
});

test("camera setup auto-timer stops if readiness is lost before it fires", async () => {
	const readyFrames = Array.from({ length: 8 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 })),
	);
	const lostFrames = Array.from({ length: 3 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: 800 + index * 100 }), 0),
	);
	const harness = buildPoseTrackerHarness([...readyFrames, ...lostFrames]);

	await harness.impl.mounted();
	harness.tracker.dispatchEvent(
		new CustomEvent("pose-tracker:arm", {
			detail: { step: "camera_setup", holdFramesRequired: 15 },
		}),
	);

	await harness.start();
	await harness.runUntilConsumed(8);
	assert.equal(harness.scheduledTimeouts.size, 1);

	await harness.runUntilConsumed(11);
	assert.equal(harness.tracker.dataset.poseTrackerReady, undefined);
	assert.equal(harness.scheduledTimeouts.size, 0);
	assert.deepEqual(
		harness.localEvents.filter(
			({ type }) => type === "pose-tracker:gesture-confirm",
		),
		[],
	);

	harness.poseTracker.destroyed();
});

test("armed warmup step leaves no-gesture timeout to the session hook", async () => {
	const notRaisedFrames = Array.from({ length: 2 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 })),
	);
	const harness = buildPoseTrackerHarness(notRaisedFrames);

	await harness.impl.mounted();
	harness.tracker.dispatchEvent(
		new CustomEvent("pose-tracker:arm", {
			detail: { step: "warmup", holdFramesRequired: 15 },
		}),
	);

	await harness.start();
	await harness.runUntilConsumed(2);

	assert.equal(harness.scheduledTimeouts.size, 0);
	assert.deepEqual(
		harness.localEvents.filter(
			({ type }) => type === "pose-tracker:gesture-timeout",
		),
		[],
	);

	harness.poseTracker.destroyed();
});

test("gesture confirm during camera-setup arm cancels the pending auto-timer", async () => {
	const readyFrames = Array.from({ length: 8 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 })),
	);
	const raisedFrames = Array.from({ length: 2 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: 800 + index * 100, leftWristY: 0.1 })),
	);
	const harness = buildPoseTrackerHarness([...readyFrames, ...raisedFrames]);

	await harness.impl.mounted();
	harness.tracker.dispatchEvent(
		new CustomEvent("pose-tracker:arm", {
			detail: { step: "camera_setup", holdFramesRequired: 2 },
		}),
	);

	await harness.start();
	await harness.runUntilConsumed(8);
	assert.equal(harness.scheduledTimeouts.size, 1);

	await harness.runUntilConsumed(10);

	assert.deepEqual(
		harness.localEvents
			.filter(({ type }) => type === "pose-tracker:gesture-confirm")
			.map(({ type }) => type),
		["pose-tracker:gesture-confirm"],
	);
	assert.equal(harness.scheduledTimeouts.size, 0);
	assert.equal(harness.clearedTimeoutIds.length, 1);

	harness.poseTracker.destroyed();
});

test("pose tracker binds only to the preview rendered inside its hook", () => {
	const root = new FakeElement("div");
	root.id = "burpee-session";
	globalThis.document.root = root;

	const stalePreview = new FakeElement("video");
	stalePreview.id = "pose-tracker-preview";
	root.append(stalePreview);

	const tracker = new FakeElement("div");
	tracker.id = "pose-tracker";
	const preview = new FakeElement("video");
	preview.id = "pose-tracker-preview";
	tracker.append(preview);
	root.append(tracker);

	assert.equal(resolvePreviewVideo({ el: tracker }), preview);
	assert.equal(preview.muted, true);
	assert.equal(preview.playsInline, true);
	assert.equal(preview.autoplay, true);
});

test("tracked pose overlay resizes and draws visible keypoints", () => {
	assert.equal(typeof PoseTrackerDiagnostics.resizePoseCanvas, "function");
	assert.equal(typeof PoseTrackerDiagnostics.drawPoseOverlay, "function");

	const calls = [];
	const context = {
		setTransform(...args) {
			calls.push(["setTransform", ...args]);
		},
		clearRect(...args) {
			calls.push(["clearRect", ...args]);
		},
		save() {
			calls.push(["save"]);
		},
		scale(...args) {
			calls.push(["scale", ...args]);
		},
		translate(...args) {
			calls.push(["translate", ...args]);
		},
		beginPath() {},
		moveTo(...args) {
			calls.push(["moveTo", ...args]);
		},
		lineTo(...args) {
			calls.push(["lineTo", ...args]);
		},
		stroke() {
			calls.push(["stroke"]);
		},
		arc(...args) {
			calls.push(["arc", ...args]);
		},
		fill() {
			calls.push(["fill"]);
		},
		restore() {
			calls.push(["restore"]);
		},
	};
	const canvas = {
		width: 0,
		height: 0,
		getBoundingClientRect() {
			return { width: 200, height: 300 };
		},
		getContext() {
			return context;
		},
	};
	const video = { videoWidth: 400, videoHeight: 600 };
	const pose = {
		keypoints: [
			{ name: "left_shoulder", x: 100, y: 150, score: 0.9 },
			{ name: "right_shoulder", x: 300, y: 150, score: 0.9 },
			{ name: "nose", x: 200, y: 50, score: 0.1 },
		],
	};

	PoseTrackerDiagnostics.resizePoseCanvas(canvas, 2);
	PoseTrackerDiagnostics.drawPoseOverlay(canvas, pose, video);

	assert.equal(canvas.width, 400);
	assert.equal(canvas.height, 600);
	assert.deepEqual(
		calls.find(([name]) => name === "setTransform"),
		["setTransform", 2, 0, 0, 2, 0, 0],
	);
	assert.deepEqual(
		calls.find(([name]) => name === "moveTo"),
		["moveTo", 50, 75],
	);
	assert.deepEqual(
		calls.find(([name]) => name === "lineTo"),
		["lineTo", 150, 75],
	);
	assert.equal(calls.filter(([name]) => name === "arc").length, 2);
});

test("camera preview diagnostics report the rendered video boundary", () => {
	assert.equal(typeof PoseTrackerDiagnostics.previewDiagnostics, "function");

	const video = {
		isConnected: true,
		videoWidth: 1920,
		videoHeight: 1080,
		readyState: 4,
		paused: false,
		parentElement: { id: "pose-tracker-preview-frame" },
		getBoundingClientRect() {
			return { width: 0, height: 0 };
		},
	};

	assert.deepEqual(PoseTrackerDiagnostics.previewDiagnostics(video), {
		connected: true,
		rendered_width: 0,
		rendered_height: 0,
		video_width: 1920,
		video_height: 1080,
		ready_state: 4,
		paused: false,
		parent_id: "pose-tracker-preview-frame",
	});
});

test("tracker finish uses observer cadence instead of tracker-relative time", () => {
	assert.deepEqual(
		trackingFinishPayload({
			durationMs: 10_000,
			cadenceMs: [2_500, 5_100],
		}),
		{
			reps: 2,
			duration_ms: 10_000,
			cadence_ms: [2_500, 5_100],
		},
	);
});

test("detector initialization emits local started without marking pose readiness", async () => {
	const harness = buildPoseTrackerHarness([], { holdDetector: true });

	await harness.mount();

	assert.equal(harness.tracker.dataset.poseTrackerReady, undefined);
	assert.deepEqual(
		harness.events.filter(({ type }) => type === "pose-tracker:started"),
		[{ type: "pose-tracker:started", detail: {} }],
	);
	assert.deepEqual(harness.pushes, []);
	harness.poseTracker.destroyed();
});

test("readiness transitions update the dataset and stay local", async () => {
	const readyFrames = Array.from({ length: 8 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: index * 100 })),
	);
	const lostFrames = Array.from({ length: 3 }, (_, index) =>
		trackerFrame(trackerSample({ tMs: 800 + index * 100 }), 0),
	);
	const harness = buildPoseTrackerHarness([...readyFrames, ...lostFrames]);

	await harness.mount();
	await harness.runUntilConsumed(8);
	assert.equal(harness.tracker.dataset.poseTrackerReady, "true");

	await harness.runUntilConsumed(11);
	assert.equal(harness.tracker.dataset.poseTrackerReady, undefined);
	assert.deepEqual(
		harness.localEvents
			.filter(({ type }) => type === "pose-tracker:readiness")
			.map(({ bubbles, detail }) => ({ bubbles, detail })),
		[
			{ bubbles: true, detail: { state: "ready" } },
			{ bubbles: true, detail: { state: "not_ready" } },
		],
	);
	assert.deepEqual(harness.pushes, []);
	harness.poseTracker.destroyed();
});

test("camera selection matches the working debug page", async () => {
	const calls = [];
	const stream = { id: "front-camera" };
	const mediaDevices = {
		async getUserMedia(constraints) {
			calls.push(constraints);
			return stream;
		},
		async enumerateDevices() {
			throw new Error("the debug camera path does not enumerate devices");
		},
	};

	assert.equal(await requestPreferredCameraStream(mediaDevices), stream);
	assert.deepEqual(calls, [{ video: { facingMode: "user" }, audio: false }]);
});

test("pause actions are inert and disabled whenever hidden", () => {
	const ctx = buildHarness({ poseTrackerReady: null });
	const actions = ctx.el.querySelector("#session-pause-actions");
	const finishEarly = ctx.el.querySelector("#finish-early-btn");
	ctx.activeSegment = "workout";
	ctx.startTime = 0;
	ctx.paused = true;

	ctx.updatePauseActionsVisibility();
	assert.equal(actions.style.opacity, "1");
	assert.equal(actions.style.pointerEvents, "auto");
	assert.equal(actions.attributes.get("aria-hidden"), "false");
	assert.equal(actions.hasAttribute("inert"), false);
	assert.equal(finishEarly.hasAttribute("disabled"), false);

	ctx.paused = false;
	ctx.updatePauseActionsVisibility();
	assert.equal(actions.style.opacity, "0");
	assert.equal(actions.style.pointerEvents, "none");
	assert.equal(actions.attributes.get("aria-hidden"), "true");
	assert.equal(actions.hasAttribute("inert"), true);
	assert.equal(finishEarly.hasAttribute("disabled"), true);
});

test("running frames derive rest set progress from the hook timeline", () => {
	const ctx = buildHarness({ poseTrackerReady: null });
	const timeline = Object.freeze([
		Object.freeze({ kind: "work", reps: 6, sec_per_rep: 4 }),
		Object.freeze({ kind: "rest", duration_sec: 30 }),
		Object.freeze({ kind: "work", reps: 6, sec_per_rep: 4 }),
		Object.freeze({ kind: "rest", duration_sec: 30 }),
		Object.freeze({ kind: "work", reps: 8, sec_per_rep: 4 }),
	]);

	ctx.dispatchSegment({
		type: "SEGMENT_READY",
		timeline,
		burpeeCountTarget: 20,
	});
	ctx.activeSegment = "workout";
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 0 });
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 30 });

	assert.equal(ctx.renderedModels.length, 1);
	assert.equal(ctx.renderedModels[0].setProgress, "1/3");
	assert.equal(ctx.renderedModels[0].sessionProgress, 30 / 140);

	const warmupCtx = buildHarness({ poseTrackerReady: null });
	warmupCtx.dispatchSegment({
		type: "SEGMENT_READY",
		timeline,
		burpeeCountTarget: 20,
	});
	warmupCtx.activeSegment = "warmup";
	warmupCtx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 0 });
	warmupCtx.dispatchSegment({ type: "TICK", elapsedSec: 30 });
	assert.equal(warmupCtx.renderedModels[0].sessionProgress, null);
});

test("any pause can finish early, so a session can always reach discard", () => {
	for (const [activeSegment, startTime, countdownPaused, paused] of [
		["workout", null, true, false],
		["warmup", null, true, false],
		["warmup", 0, false, true],
	]) {
		const ctx = buildHarness({ poseTrackerReady: null });
		const finishEarly = ctx.el.querySelector("#finish-early-btn");
		Object.assign(ctx, { activeSegment, startTime, countdownPaused, paused });
		ctx.updatePauseActionsVisibility();
		assert.equal(finishEarly.hasAttribute("disabled"), false, activeSegment);
	}
});

test("finishing early in the warmup opens the finish screen with nothing counted", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: true },
	});
	const stops = [];
	ctx.el
		.querySelector("#pose-tracker")
		.addEventListener("pose-tracker:stop", () => stops.push(true));
	await ctx.started;
	trackerEvent(ctx, "pose-tracker:started");
	trackerEvent(ctx, "pose-tracker:readiness", { state: "ready" });
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "camera_setup" });
	assert.equal(ctx.flow.mode, "warmup_running");
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.paused = true;

	tapFinishEarly(ctx);

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.burpeeCountActual, 0);
	assert.equal(ctx.flow.completion.durationSecActual, 0);
	assert.equal(ctx.activeSegment, null);
	assert.ok(stops.length > 0);
	// The server takes only a settled camera: the count never started, so it was lost.
	const { tracking } = ctx.completionPayload();
	assert.equal(tracking.trust, "degraded");
	assert.equal(tracking.reason, "tracking_incomplete");
	ctx.destroyed();
});

test("finishing early in the workout countdown with the camera on can be saved", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: false },
	});
	await ctx.started;
	trackerEvent(ctx, "pose-tracker:started");
	trackerEvent(ctx, "pose-tracker:readiness", { state: "ready" });
	trackerEvent(ctx, "pose-tracker:gesture-confirm", { step: "camera_setup" });
	assert.equal(ctx.flow.mode, "workout_running");
	assert.equal(ctx.flow.trackingTrust, "observing");
	ctx.countdownPaused = true;

	tapFinishEarly(ctx);

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.completionPayload().tracking.trust, "degraded");
	ctx.destroyed();
});

test("finishing early during the countdown opens the finish screen too", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	assert.equal(ctx.countdownCount, 5);
	ctx.countdownPaused = true;

	tapFinishEarly(ctx);

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.burpeeCountActual, 0);
	assert.equal(ctx.countdownCount, null);
	ctx.destroyed();
});

function prepareTrustedCompletion(ctx) {
	const timeline = [{ kind: "work", reps: 5, sec_per_rep: 2 }];
	ctx.flow = {
		...ctx.flow,
		mode: "workout_running",
		captureMode: "camera",
		trackingTrust: "observing",
	};
	ctx.activeSegment = "workout";
	ctx.timeline = timeline;
	ctx.segment = {
		...initialSegmentState(),
		mode: "running",
		timeline,
		clock: {
			...initialSegmentState().clock,
			elapsedSec: 2.5,
			totalDurationSec: 10,
		},
	};
	ctx.tracking = updateTrackingStatus(initialTrackingObserver(), "live");
	ctx.trackerReadiness = "ready";
	ctx.startPoseObservation();
	ctx.observePoseRep({ index: 1 });
	ctx.segment = {
		...ctx.segment,
		clock: { ...ctx.segment.clock, elapsedSec: 5.1 },
	};
	ctx.observePoseRep({ index: 2 });
}

test("trusted completion consumes synchronous tracker output before stop", () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	const tracker = ctx.el.querySelector("#pose-tracker");
	const commandOrder = [];
	const trackerOutput = {
		reps: 3,
		duration_ms: 9_500,
		cadence_ms: [2_000, 4_000, 7_000],
	};
	tracker.addEventListener("pose-tracker:finish", () => {
		commandOrder.push("finish");
		tracker.dispatchEvent(
			new CustomEvent("pose-tracker:finished", {
				bubbles: true,
				detail: trackerOutput,
			}),
		);
	});
	tracker.addEventListener("pose-tracker:stop", () => {
		commandOrder.push("stop");
		assert.deepEqual(ctx.trackerFinished, trackerOutput);
	});
	prepareTrustedCompletion(ctx);

	const result = ctx.workoutCompletionResult({
		burpeeCountDone: 5,
		durationSec: 10,
	});

	assert.deepEqual(result, {
		burpeeCountDone: 5,
		durationSec: 10,
		detectedReps: 3,
		detectedDurationSec: 9.5,
		cadenceMs: [2_000, 4_000, 7_000],
	});
	assert.deepEqual(commandOrder, ["finish", "stop"]);
	assert.equal(ctx.flow.trackingTrust, "finished");
	ctx.destroyed();
});

test("missing tracker finish degrades completion to timer authority", () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	prepareTrustedCompletion(ctx);

	const result = ctx.workoutCompletionResult({
		burpeeCountDone: 5,
		durationSec: 10,
	});

	assert.deepEqual(result, {
		burpeeCountDone: 5,
		durationSec: 10,
		cadenceMs: [],
	});
	assert.equal(ctx.flow.trackingTrust, "degraded");
	assert.equal(ctx.flow.trackingReason, "tracking_incomplete");
	ctx.destroyed();
});

test("real trusted completion handshake preserves finish data and cleans tracker resources", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	const harness = poseTrackerHarness({
		frames: [trackerFrame(trackerSample())],
		trackerElement: ctx.el.querySelector("#pose-tracker"),
	});

	try {
		await harness.impl.mounted();
		await harness.start();
		await harness.runUntilConsumed(1);
		prepareTrustedCompletion(ctx);
		assert.equal(harness.resourceCleanupCalls, 0);
		assert.equal(harness.pendingAnimationFrames, 1);

		const result = ctx.workoutCompletionResult({
			burpeeCountDone: 5,
			durationSec: 10,
		});

		assert.deepEqual(ctx.trackerFinished, {
			reps: 2,
			duration_ms: 10_000,
			cadence_ms: [2_500, 5_100],
		});
		assert.deepEqual(result, {
			burpeeCountDone: 5,
			durationSec: 10,
			detectedReps: 2,
			detectedDurationSec: 10,
			cadenceMs: [2_500, 5_100],
		});
		assert.equal(harness.resourceCleanupCalls, 2);
		assert.equal(harness.detector.disposed, true);
		assert.deepEqual(harness.cancelledAnimationFrameIds, [1]);
	} finally {
		harness.poseTracker.destroyed();
		ctx.destroyed();
	}
});

test("pose tracker finished output stays local", () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	trackerEvent(ctx, "pose-tracker:finished", {
		reps: 3,
		duration_ms: 10_000,
		cadence_ms: [2_500, 5_000, 7_500],
	});

	assert.deepEqual(ctx.trackerFinished, {
		reps: 3,
		duration_ms: 10_000,
		cadence_ms: [2_500, 5_000, 7_500],
	});
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

function prepareSaveReview(ctx, overrides = {}) {
	ctx.clientSessionId = "client-save";
	ctx.flow = {
		...ctx.flow,
		mode: "completion_review",
		captureMode: "camera",
		trackingReason: null,
		completion: {
			burpeeCountActual: 4,
			burpeeCountPlanned: 5,
			durationSecActual: 9,
			durationSecPlanned: 10,
			detectedReps: 4,
			detectedDurationSec: 9,
			trackingTrust: "finished",
			cadenceMs: [2_000, 4_000, 6_000, 8_000],
			mood: 1,
			tags: ["tired", "great_energy"],
			notePost: "Strong finish",
			...overrides,
		},
	};
	ctx.inMemoryCompletionDraft = ctx.completionDraft();
	ctx.renderer.renderFlowState(ctx.flow);
}

function submitCompletion(ctx) {
	let prevented = false;
	ctx.el.dispatchEvent({
		type: "submit",
		target: ctx.el.querySelector("#session-completion-form"),
		preventDefault() {
			prevented = true;
		},
	});
	return prevented;
}

test("Save serializes planned seconds as an integer despite runtime floating-point drift", () => {
	const ctx = mountedFlowHarness();
	prepareSaveReview(ctx, { durationSecPlanned: 1200.0000000000002 });
	assert.equal(ctx.completionPayload().workout_session.duration_sec_planned, 1200);
	assert.equal(ctx.flow.completion.durationSecPlanned, 1200.0000000000002);
	ctx.destroyed();
});

test("Save omits removed feedback even when an old draft has contradictory energy", () => {
	const ctx = mountedFlowHarness();
	prepareSaveReview(ctx, {
		contextLowEnergy: true,
		contextHighEnergy: true,
		contextHeatAffected: true,
		primaryLimiter: "legs",
		preferenceFeedback: "avoid",
	});

	assert.equal(ctx.inMemoryCompletionDraft.context_low_energy, true);
	assert.equal(ctx.inMemoryCompletionDraft.context_high_energy, true);
	assert.equal(ctx.inMemoryCompletionDraft.primary_limiter, "legs");
	assert.deepEqual(ctx.completionPayload().workout_session, {
		burpee_type: "six_count",
		burpee_count_actual: 4,
		burpee_count_planned: 5,
		duration_sec_actual: 9,
		duration_sec_planned: 10,
		client_session_id: "client-save",
		mood: 1,
		tags: "tired,great_energy",
		note_post: "Strong finish",
	});
	ctx.destroyed();
});

test("final Save excludes stale feedback and shows errors for removed fields", async () => {
	const ctx = mountedFlowHarness({
		openSessionStore: async () => ({ loadDraft: async () => null }),
	});
	prepareSaveReview(ctx, {
		contextLowEnergy: true,
		contextHighEnergy: true,
		primaryLimiter: "legs",
		preferenceFeedback: "avoid",
	});
	const draft = ctx.inMemoryCompletionDraft;
	const calls = [];
	const contradiction = "cannot be true when low energy is also true";
	ctx.pushEvent = (name, payload, callback) => {
		calls.push({ name, payload });
		callback({
			status: "invalid",
			field_errors: { context_high_energy: [contradiction] },
			global_errors: [],
		});
	};

	assert.equal(submitCompletion(ctx), true);
	await flushHookPromises();

	assert.equal(calls.length, 1);
	assert.equal(calls[0].name, "save_session");
	assert.deepEqual(calls[0].payload.workout_session, ctx.completionPayload().workout_session);
	assert.equal(Object.hasOwn(calls[0].payload.workout_session, "context_high_energy"), false);
	assert.equal(ctx.el.querySelector("#session-save-errors").textContent, contradiction);
	assert.equal(ctx.el.querySelector("#session-save-errors").hidden, false);
	assert.equal(ctx.el.querySelector("#session-live-status").textContent, contradiction);
	assert.equal(ctx.inMemoryCompletionDraft, draft);
	assert.equal(ctx.el.querySelector("#session-save-btn").hasAttribute("disabled"), false);
	ctx.destroyed();
});

test("a delayed Save acknowledgement finalizes once and never navigates after destroy", async () => {
	let acknowledge;
	let resolveFinalization;
	let finalizationCalls = 0;
	const finalizationPending = new Promise((resolve) => {
		resolveFinalization = resolve;
	});
	const store = {
		loadDraft: async () => null,
		finalizeServerCompletion() {
			finalizationCalls += 1;
			return finalizationPending;
		},
	};
	const originalWindow = globalThis.window;
	const navigations = [];
	globalThis.window = {
		location: { assign: (path) => navigations.push(path) },
		dispatchEvent() {},
	};
	const ctx = mountedFlowHarness({ openSessionStore: async () => store });
	prepareSaveReview(ctx);
	ctx.pushEvent = (_name, _payload, callback) => {
		acknowledge = callback;
	};

	try {
		submitCompletion(ctx);
		assert.equal(ctx.flow.saveStatus, "saving");
		await flushHookPromises();
		assert.equal(finalizationCalls, 0);
		assert.deepEqual(navigations, []);

		acknowledge({ status: "ok", session_id: 41, redirect_to: "/stats" });
		await flushHookPromises();
		assert.equal(finalizationCalls, 1);
		assert.deepEqual(navigations, []);

		ctx.destroyed();
		resolveFinalization({ traceReady: false });
		await ctx.saveCleanup;
		assert.deepEqual(navigations, []);
	} finally {
		if (!ctx.lifecycleDestroyed) ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("acknowledged completion facts stay frozen and Retry finalization is local-only", async () => {
	let finalizationAttempts = 0;
	let draftWrites = 0;
	let serverCalls = 0;
	const store = {
		loadDraft: async () => null,
		async saveDraft() {
			draftWrites += 1;
		},
		async finalizeServerCompletion() {
			finalizationAttempts += 1;
			if (finalizationAttempts === 1) throw new Error("local commit failed");
			return { traceReady: false };
		},
	};
	const originalWindow = globalThis.window;
	const navigations = [];
	globalThis.window = {
		location: { assign: (path) => navigations.push(path) },
		dispatchEvent() {},
	};
	const ctx = mountedFlowHarness({ openSessionStore: async () => store });
	prepareSaveReview(ctx);
	const acknowledgedCompletion = structuredClone(ctx.flow.completion);
	ctx.renderer.renderCompletion(ctx.flow.completion);
	ctx.pushEvent = (_name, _payload, callback) => {
		serverCalls += 1;
		callback({ status: "ok", session_id: 41, redirect_to: "/stats" });
	};

	try {
		submitCompletion(ctx);
		await ctx.saveCleanup;
		assert.equal(ctx.flow.completionLocked, true);
		assert.equal(ctx.flow.saveStatus, "failed");
		assert.deepEqual(ctx.flow.completion, acknowledgedCompletion);
		assert.equal(
			ctx.el.querySelector("#session-save-btn").getAttribute("aria-label"),
			"Retry finalization",
		);
		assert.equal(
			ctx.el.querySelector("#session-save-btn").dataset.localOnly,
			"true",
		);

		for (const id of [
			"completion-reps-less",
			"completion-reps-more",
			"completion-reps-undo",
			"completion-note-input",
			"completion-context-low-energy",
			"completion-context-high-energy",
			"completion-context-heat-affected",
			"completion-primary-limiter",
			"completion-preference-feedback",
		]) {
			assert.equal(
				ctx.el.querySelector(`#${id}`).hasAttribute("disabled"),
				true,
				id,
			);
		}
		for (const button of ctx.el.querySelectorAll("[data-mood]")) {
			assert.equal(button.hasAttribute("disabled"), true);
		}

		click(ctx, "completion-reps-more");
		const note = ctx.el.querySelector("#completion-note-input");
		note.value = "not on server";
		ctx.el.dispatchEvent({ type: "input", target: note });
		ctx.el.dispatchEvent({
			type: "click",
			target: ctx.el.querySelectorAll("[data-mood]")[0],
			preventDefault() {},
		});
		await ctx.draftWrite;

		assert.deepEqual(ctx.flow.completion, acknowledgedCompletion);
		assert.equal(ctx.el.querySelector("#session-actual-reps").textContent, "4");
		assert.equal(
			ctx.el.querySelector("#completion-note-input").value,
			"Strong finish",
		);
		assert.equal(draftWrites, 0);

		submitCompletion(ctx);
		await ctx.saveCleanup;
		assert.equal(serverCalls, 1);
		assert.equal(finalizationAttempts, 2);
		assert.deepEqual(navigations, ["/stats"]);
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("the finish screen starts the pose upload once the workout's poses are stored", async () => {
	const originalWindow = globalThis.window;
	const readyEvents = [];
	globalThis.window = { dispatchEvent: (event) => readyEvents.push(event.type) };
	const ctx = buildHarness();
	let storeTrace;
	ctx.traceWrite = new Promise((resolve) => { storeTrace = resolve; });
	ctx.queueCompletionDraft = () => {};

	try {
		ctx.runFlowCommand({ type: "showCompletion" });
		await flushHookPromises();
		assert.deepEqual(readyEvents, []);

		storeTrace(true);
		await flushHookPromises();
		assert.deepEqual(readyEvents, ["burpee:trace-upload-ready"]);
	} finally {
		globalThis.window = originalWindow;
	}
});

test("successful Save commits local finalization before success state, upload dispatch, and navigation", async () => {
	const order = [];
	const store = {
		loadDraft: async () => null,
		finalizeServerCompletion: async (
			sessionId,
			contentHash,
			clientSessionId,
		) => {
			order.push(["finalize", sessionId, contentHash, clientSessionId]);
			return { traceReady: true };
		},
	};
	const originalWindow = globalThis.window;
	const navigations = [];
	const readyEvents = [];
	let ctx;
	globalThis.window = {
		location: {
			assign: (path) => {
				assert.equal(ctx.flow.mode, "persisted");
				navigations.push(path);
			},
		},
		dispatchEvent: (event) => readyEvents.push(event.type),
	};
	ctx = mountedFlowHarness({ openSessionStore: async () => store });
	prepareSaveReview(ctx);
	ctx.pushEvent = (name, payload, callback) => {
		assert.equal(name, "save_session");
		callback({ status: "ok", session_id: 41, redirect_to: "/stats" });
	};

	try {
		assert.equal(submitCompletion(ctx), true);
		await flushHookPromises();
		await flushHookPromises();

		assert.deepEqual(order, [["finalize", 41, "hash-1", "client-save"]]);
		assert.deepEqual(readyEvents, ["burpee:trace-upload-ready", LEAVING_SAVED]);
		assert.deepEqual(navigations, ["/stats"]);
		assert.equal(ctx.inMemoryCompletionDraft, null);
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("successful Save without trace chunks atomically deletes only the exact completion draft", async () => {
	const calls = [];
	const store = {
		loadDraft: async () => null,
		finalizeServerCompletion: async (
			sessionId,
			contentHash,
			clientSessionId,
		) => {
			calls.push(["finalize", sessionId, contentHash, clientSessionId]);
			return { traceReady: false };
		},
	};
	const originalWindow = globalThis.window;
	const navigations = [];
	const readyEvents = [];
	globalThis.window = {
		location: { assign: (path) => navigations.push(path) },
		dispatchEvent: (event) => readyEvents.push(event.type),
	};
	const ctx = mountedFlowHarness({ openSessionStore: async () => store });
	prepareSaveReview(ctx, {
		trackingTrust: "disabled",
		detectedReps: null,
		detectedDurationSec: null,
		cadenceMs: [],
	});
	ctx.flow.captureMode = "no_camera";
	ctx.pushEvent = (_name, _payload, callback) =>
		callback({ status: "ok", session_id: 41, redirect_to: "/stats" });

	try {
		submitCompletion(ctx);
		await flushHookPromises();
		await flushHookPromises();
		assert.deepEqual(calls, [["finalize", 41, "hash-1", "client-save"]]);
		assert.deepEqual(readyEvents, [LEAVING_SAVED]);
		assert.deepEqual(navigations, ["/stats"]);
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("disconnected Save disables completion controls while retaining the local draft", () => {
	const ctx = mountedFlowHarness({
		openSessionStore: async () => ({ loadDraft: async () => null }),
	});
	prepareSaveReview(ctx);
	let callback;
	ctx.pushEvent = (_name, _payload, reply) => {
		callback = reply;
	};

	submitCompletion(ctx);

	assert.equal(typeof callback, "function");
	assert.ok(ctx.inMemoryCompletionDraft);
	assert.equal(
		ctx.el.querySelector("#session-save-btn").hasAttribute("disabled"),
		true,
	);
	assert.equal(ctx.flow.mode, "completion_review");
	ctx.destroyed();
});

// LiveView sends nothing without a connection and answers nothing after one drops; a Save
// left waiting would keep its button disabled until a reload (formal/session_save).
test("a Save tapped without a connection is sent once the connection is back", () => {
	const ctx = mountedFlowHarness({
		openSessionStore: async () => ({ loadDraft: async () => null }),
	});
	prepareSaveReview(ctx);
	const pushes = [];
	ctx.pushEvent = (name, payload) => pushes.push([name, payload]);
	const saveButton = ctx.el.querySelector("#session-save-btn");

	ctx.disconnected();
	submitCompletion(ctx);

	assert.deepEqual(pushes, []);
	assert.equal(saveButton.hasAttribute("disabled"), false);

	ctx.reconnected();

	assert.deepEqual(pushes.map(([name]) => name), ["save_session"]);
	assert.equal(saveButton.hasAttribute("disabled"), true);
	ctx.destroyed();
});

test("a Save whose answer was lost with the connection is sent again", () => {
	const ctx = mountedFlowHarness({
		openSessionStore: async () => ({ loadDraft: async () => null }),
	});
	prepareSaveReview(ctx);
	const pushes = [];
	ctx.pushEvent = (name, payload) => pushes.push([name, payload]);
	const saveButton = ctx.el.querySelector("#session-save-btn");

	submitCompletion(ctx);
	ctx.disconnected();

	assert.equal(saveButton.hasAttribute("disabled"), false);

	ctx.reconnected();

	assert.equal(pushes.length, 2);
	assert.deepEqual(pushes[1], pushes[0]);
	ctx.destroyed();
});

test("a result changed while a Save waits for the connection is not sent unasked", () => {
	const ctx = mountedFlowHarness({
		openSessionStore: async () => ({ loadDraft: async () => null }),
	});
	prepareSaveReview(ctx);
	const pushes = [];
	ctx.pushEvent = (name, payload) => pushes.push([name, payload]);

	ctx.disconnected();
	submitCompletion(ctx);
	ctx.editCompletion({ burpeeCountActual: 3 });
	ctx.reconnected();

	assert.deepEqual(pushes, []);
	ctx.destroyed();
});

test("successful Save keeps the real completion panel accessible while every local finalization step is pending", async () => {
	for (const pendingStep of [
		"open",
		"trace-write",
		"draft-write",
		"finalize",
	]) {
		let settlePending;
		const pending = new Promise((resolve) => {
			settlePending = resolve;
		});
		const scheduled = [];
		const originalWindow = globalThis.window;
		const navigations = [];
		const readyEvents = [];
		const store = {
			loadDraft: async () => null,
			appendTraceChunk: () =>
				pendingStep === "trace-write" ? pending : Promise.resolve(),
			saveDraft: () =>
				pendingStep === "draft-write" ? pending : Promise.resolve(),
			finalizeServerCompletion: () =>
				pendingStep === "finalize"
					? pending
					: Promise.resolve({ traceReady: true }),
		};
		globalThis.window = {
			location: { assign: (path) => navigations.push(path) },
			dispatchEvent: (event) => readyEvents.push(event.type),
		};
		const ctx = mountedFlowHarness({
			openSessionStore: () =>
				pendingStep === "open"
					? pending.then(() => store)
					: Promise.resolve(store),
			setTimeout(callback) {
				scheduled.push(callback);
				return scheduled.length;
			},
		});
		prepareSaveReview(ctx);
		if (pendingStep === "trace-write") ctx.queueTraceChunk({ chunk_index: 0 });
		if (pendingStep === "draft-write") ctx.queueCompletionDraft();
		ctx.pushEvent = (_name, _payload, callback) =>
			callback({ status: "ok", session_id: 41, redirect_to: "/stats" });

		try {
			submitCompletion(ctx);
			await flushHookPromises();
			scheduled.forEach((callback) => callback());
			assert.deepEqual(
				navigations,
				[],
				`${pendingStep} navigated while pending`,
			);
			assert.deepEqual(
				readyEvents,
				[],
				`${pendingStep} dispatched before commit`,
			);
			assert.equal(ctx.flow.mode, "completion_review");
			assert.equal(
				ctx.el.querySelector("#session-completion-review").hidden,
				false,
			);
			const saveErrors = ctx.el.querySelector("#session-save-errors");
			const saveStatus = ctx.el.querySelector("#session-save-status");
			assert.equal(saveErrors.hidden, true);
			assert.equal(saveErrors.textContent, "");
			assert.equal(saveStatus.hidden, false);
			assert.match(saveStatus.textContent, /Session saved\. Finishing up/);

			settlePending(
				pendingStep === "finalize" ? { traceReady: true } : undefined,
			);
			await ctx.saveCleanup;
			assert.deepEqual(
				navigations,
				["/stats"],
				`${pendingStep} did not navigate`,
			);
		} finally {
			ctx.destroyed();
			globalThis.window = originalWindow;
		}
	}
});

test("successful Save keeps real completion evidence and errors visible when any local finalization step rejects", async () => {
	for (const rejectedStep of [
		"open",
		"trace-write",
		"draft-write",
		"finalize",
	]) {
		let rejectPending;
		const pending = new Promise((_resolve, reject) => {
			rejectPending = reject;
		});
		const originalWindow = globalThis.window;
		const navigations = [];
		const store = {
			loadDraft: async () => null,
			appendTraceChunk: () =>
				rejectedStep === "trace-write" ? pending : Promise.resolve(),
			saveDraft: () =>
				rejectedStep === "draft-write" ? pending : Promise.resolve(),
			finalizeServerCompletion: () =>
				rejectedStep === "finalize"
					? pending
					: Promise.resolve({ traceReady: true }),
		};
		globalThis.window = {
			location: { assign: (path) => navigations.push(path) },
			dispatchEvent() {},
		};
		const ctx = mountedFlowHarness({
			openSessionStore: () =>
				rejectedStep === "open" ? pending : Promise.resolve(store),
		});
		prepareSaveReview(ctx);
		if (rejectedStep === "trace-write") ctx.queueTraceChunk({ chunk_index: 0 });
		if (rejectedStep === "draft-write") ctx.queueCompletionDraft();
		ctx.pushEvent = (_name, _payload, callback) =>
			callback({ status: "ok", session_id: 41, redirect_to: "/stats" });

		try {
			submitCompletion(ctx);
			await flushHookPromises();
			assert.deepEqual(navigations, []);
			rejectPending(new Error(`${rejectedStep} failed`));
			await ctx.saveCleanup;

			const completionPanel = ctx.el.querySelector(
				"#session-completion-review",
			);
			const saveErrors = ctx.el.querySelector("#session-save-errors");
			assert.deepEqual(navigations, []);
			assert.equal(ctx.flow.mode, "completion_review");
			assert.equal(ctx.flow.saveStatus, "failed");
			assert.equal(completionPanel.hidden, false);
			assert.equal(completionPanel.hasAttribute("inert"), false);
			assert.equal(saveErrors.hidden, false);
			assert.equal(saveErrors.classList.contains("hidden"), false);
			assert.match(saveErrors.textContent, /local evidence is still pending/);
			assert.equal(ctx.el.querySelector("#session-save-status").hidden, true);
			assert.equal(ctx.traceRetentionAvailable, false);
			assert.ok(ctx.inMemoryCompletionDraft);
		} finally {
			ctx.destroyed();
			globalThis.window = originalWindow;
		}
	}
});

test("retry after server completion retries every failed local step without another server completion", async () => {
	for (const failedStep of ["open", "trace-write", "draft-write", "finalize"]) {
		let openAttempts = 0;
		let traceAttempts = 0;
		let draftAttempts = 0;
		let finalizationAttempts = 0;
		let serverCompletionCalls = 0;
		const store = {
			loadDraft: async () => null,
			async appendTraceChunk() {
				traceAttempts += 1;
				if (failedStep === "trace-write" && traceAttempts === 1) {
					throw new Error("trace write unavailable");
				}
			},
			async saveDraft() {
				draftAttempts += 1;
				if (failedStep === "draft-write" && draftAttempts === 1) {
					throw new Error("draft write unavailable");
				}
			},
			async finalizeServerCompletion() {
				finalizationAttempts += 1;
				if (failedStep === "finalize" && finalizationAttempts === 1) {
					throw new Error("finalization unavailable");
				}
				return { traceReady: false };
			},
		};
		const originalWindow = globalThis.window;
		const navigations = [];
		globalThis.window = {
			location: { assign: (path) => navigations.push(path) },
			dispatchEvent() {},
		};
		const ctx = mountedFlowHarness({
			openSessionStore: async () => {
				openAttempts += 1;
				if (failedStep === "open" && openAttempts === 1) {
					throw new Error("open unavailable");
				}
				return store;
			},
		});
		prepareSaveReview(ctx);
		if (failedStep === "trace-write") ctx.queueTraceChunk({ chunk_index: 0 });
		if (failedStep === "draft-write") ctx.queueCompletionDraft();
		ctx.pushEvent = (_name, _payload, callback) => {
			serverCompletionCalls += 1;
			callback({ status: "ok", session_id: 41, redirect_to: "/stats" });
		};

		try {
			submitCompletion(ctx);
			await ctx.saveCleanup;
			assert.equal(ctx.flow.mode, "completion_review");
			assert.equal(ctx.el.querySelector("#session-save-errors").hidden, false);

			submitCompletion(ctx);
			await ctx.saveCleanup;
			assert.equal(serverCompletionCalls, 1, failedStep);
			assert.deepEqual(navigations, ["/stats"], failedStep);
			if (failedStep === "open") assert.equal(openAttempts, 2);
			if (failedStep === "trace-write") assert.equal(traceAttempts, 2);
			if (failedStep === "draft-write") assert.equal(draftAttempts, 2);
			if (failedStep === "finalize") assert.equal(finalizationAttempts, 2);
		} finally {
			ctx.destroyed();
			globalThis.window = originalWindow;
		}
	}
});

test("a fake IndexedDB blocked open settles into actionable visible Save failure", async () => {
	const database = { close() {} };
	const indexedDB = {
		open() {
			const request = { result: database, error: null };
			queueMicrotask(() => request.onblocked?.());
			return request;
		},
	};
	const originalWindow = globalThis.window;
	const navigations = [];
	globalThis.window = {
		location: { assign: (path) => navigations.push(path) },
		dispatchEvent() {},
	};
	const ctx = mountedFlowHarness({
		openSessionStore: () => openSessionStore(indexedDB),
	});
	prepareSaveReview(ctx);
	ctx.pushEvent = (_name, _payload, callback) =>
		callback({ status: "ok", session_id: 41, redirect_to: "/stats" });

	try {
		submitCompletion(ctx);
		await flushHookPromises();
		await ctx.saveCleanup;

		const saveErrors = ctx.el.querySelector("#session-save-errors");
		assert.deepEqual(navigations, []);
		assert.equal(ctx.flow.mode, "completion_review");
		assert.equal(
			ctx.el.querySelector("#session-completion-review").hidden,
			false,
		);
		assert.equal(saveErrors.hidden, false);
		assert.match(
			saveErrors.textContent,
			/Close other Burpee Trainer tabs and retry/,
		);
		assert.ok(ctx.inMemoryCompletionDraft);
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("finishing untouched saves the counted reps and time with one tap", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();

	const payload = ctx.completionPayload().workout_session;
	assert.equal(payload.burpee_count_actual, 5);
	assert.equal(payload.duration_sec_actual, 10);
	ctx.destroyed();
});

async function finishedWith({ trackingTrust = "disabled", detectedReps = null } = {}) {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();
	if (trackingTrust !== "disabled") {
		const completion = {
			...ctx.flow.completion,
			trackingTrust,
			detectedReps,
			burpeeCountActual: detectedReps,
			burpeeCountProvenance: "camera_confirmed",
		};
		ctx.flow = { ...ctx.flow, completion };
		ctx.renderer.renderCompletion(completion);
	}
	return ctx;
}

function sourceLine(ctx) {
	return {
		text: ctx.el.querySelector("#session-count-source-text").textContent,
		undo: !ctx.el.querySelector("#completion-reps-undo").hidden,
	};
}

test("minus and plus correct the count by one, and it is saved", async () => {
	const ctx = await finishedWith();
	const planned = ctx.flow.completion.burpeeCountActual;
	assert.deepEqual(sourceLine(ctx), { text: "From your plan", undo: false });

	click(ctx, "completion-reps-more");
	click(ctx, "completion-reps-more");
	click(ctx, "completion-reps-less");
	assert.equal(ctx.flow.completion.burpeeCountActual, planned + 1);
	assert.equal(
		ctx.el.querySelector("#session-actual-reps").textContent,
		String(planned + 1),
	);
	assert.equal(
		ctx.completionPayload().workout_session.burpee_count_actual,
		planned + 1,
	);
	assert.deepEqual(sourceLine(ctx), {
		text: `From your plan: ${planned}`,
		undo: true,
	});
	ctx.destroyed();
});

test("a step is announced; a hold is announced once, when it ends", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const ctx = await finishedWith({ trackingTrust: "finished", detectedReps: 10 });
	const status = ctx.el.querySelector("#session-live-status");
	const more = ctx.el.querySelector("#completion-reps-more");

	click(ctx, "completion-reps-more");
	assert.equal(status.textContent, "11 reps");

	ctx.el.dispatchEvent({ type: "pointerdown", target: more, button: 0 });
	for (let elapsed = 0; elapsed < 1_000; elapsed += 10) t.mock.timers.tick(10);
	assert.equal(status.textContent, "11 reps");
	ctx.el.dispatchEvent({ type: "pointerup", target: more });
	assert.equal(
		status.textContent,
		`${ctx.flow.completion.burpeeCountActual} reps`,
	);

	click(ctx, "completion-reps-undo");
	assert.equal(status.textContent, "10 reps");
	ctx.destroyed();
});

test("holding minus stops at zero, and the next key press still counts", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const ctx = await finishedWith({ trackingTrust: "finished", detectedReps: 3 });
	const less = ctx.el.querySelector("#completion-reps-less");

	ctx.el.dispatchEvent({ type: "pointerdown", target: less, button: 0 });
	for (let elapsed = 0; elapsed < 3_000; elapsed += 10) t.mock.timers.tick(10);
	assert.equal(ctx.flow.completion.burpeeCountActual, 0);
	// The disabled button never sees the release or its click.
	assert.equal(ctx.repHold?.timer ?? null, null);

	click(ctx, "completion-reps-more");
	assert.equal(ctx.flow.completion.burpeeCountActual, 1);
	ctx.destroyed();
});

test("sliding off a held button stops it, and the next key press still counts", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const ctx = await finishedWith({ trackingTrust: "finished", detectedReps: 10 });
	const more = ctx.el.querySelector("#completion-reps-more");

	ctx.el.dispatchEvent({ type: "pointerdown", target: more, button: 0 });
	for (let elapsed = 0; elapsed < 1_000; elapsed += 10) t.mock.timers.tick(10);
	ctx.el.dispatchEvent({ type: "pointerout", target: more, relatedTarget: ctx.el });
	const held = ctx.flow.completion.burpeeCountActual;
	for (let elapsed = 0; elapsed < 1_000; elapsed += 10) t.mock.timers.tick(10);
	assert.equal(ctx.flow.completion.burpeeCountActual, held);

	click(ctx, "completion-reps-more");
	assert.equal(ctx.flow.completion.burpeeCountActual, held + 1);
	ctx.destroyed();
});

test("a hold stops while the result is being saved", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const ctx = await finishedWith({ trackingTrust: "finished", detectedReps: 10 });
	const more = ctx.el.querySelector("#completion-reps-more");

	ctx.el.dispatchEvent({ type: "pointerdown", target: more, button: 0 });
	ctx.dispatchFlow({ type: "SAVE_STARTED" });
	ctx.renderer.renderCompletionControls(ctx.flow);
	for (let elapsed = 0; elapsed < 1_000; elapsed += 10) t.mock.timers.tick(10);
	ctx.dispatchFlow({ type: "SAVE_FAILED" });
	ctx.renderer.renderCompletionControls(ctx.flow);
	for (let elapsed = 0; elapsed < 1_000; elapsed += 10) t.mock.timers.tick(10);
	assert.equal(ctx.flow.completion.burpeeCountActual, 10);
	ctx.destroyed();
});

test("the count never goes below zero", async () => {
	const ctx = await finishedWith();
	ctx.editCompletion({ burpeeCountActual: 0 });
	assert.equal(ctx.el.querySelector("#completion-reps-less").hasAttribute("disabled"), true);
	click(ctx, "completion-reps-less");
	assert.equal(ctx.flow.completion.burpeeCountActual, 0);
	ctx.destroyed();
});

test("a camera count says so, and a correction keeps it in view with undo", async () => {
	const ctx = await finishedWith({ trackingTrust: "finished", detectedReps: 42 });
	assert.deepEqual(sourceLine(ctx), { text: "Counted by camera", undo: false });

	click(ctx, "completion-reps-more");
	assert.deepEqual(sourceLine(ctx), { text: "Camera counted 42", undo: true });

	click(ctx, "completion-reps-undo");
	assert.equal(ctx.flow.completion.burpeeCountActual, 42);
	assert.equal(ctx.flow.completion.burpeeCountProvenance, "camera_confirmed");
	assert.deepEqual(sourceLine(ctx), { text: "Counted by camera", undo: false });
	ctx.destroyed();
});

test("holding plus keeps counting until it is let go", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const ctx = await finishedWith({ trackingTrust: "finished", detectedReps: 10 });
	const more = ctx.el.querySelector("#completion-reps-more");

	// Mocked timers don't run a timer set during the same tick, so time moves in steps.
	const wait = (ms) => {
		for (let elapsed = 0; elapsed < ms; elapsed += 10) t.mock.timers.tick(10);
	};
	ctx.el.dispatchEvent({ type: "pointerdown", target: more, button: 0 });
	wait(2_000);
	ctx.el.dispatchEvent({ type: "pointerup", target: more });
	const held = ctx.flow.completion.burpeeCountActual;
	assert.ok(held > 15, `held to ${held}`);

	// The click that ends a hold is not one more rep.
	click(ctx, "completion-reps-more");
	wait(2_000);
	assert.equal(ctx.flow.completion.burpeeCountActual, held);

	// A plain tap after that is.
	click(ctx, "completion-reps-more");
	assert.equal(ctx.flow.completion.burpeeCountActual, held + 1);
	ctx.destroyed();
});

test("a remembered camera on a device without one goes straight to the countdown", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		choices: { camera: true, warmup: false },
		mediaDevices: { enumerateDevices: async () => [{ kind: "audioinput" }] },
	});
	const starts = [];
	ctx.el
		.querySelector("#pose-tracker")
		.addEventListener("pose-tracker:start", () => starts.push(true));
	await ctx.started;

	assert.equal(ctx.flow.mode, "workout_running");
	assert.equal(ctx.flow.captureMode, "no_camera");
	assert.equal(ctx.countdownCount, 5);
	assert.deepEqual(starts, []);
	ctx.destroyed();
});

async function pausedWithAbortReply(reply, discarded = []) {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({
			loadDraft: async () => null,
			saveDraft: async () => {},
			discardSession: async (...args) => {
				discarded.push(args);
			},
		}),
	});
	ctx.pushEvent = (name, payload, callback) => {
		ctx.events.push({ name, payload });
		if (reply) callback(reply);
	};
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	// 3 s into a 10 s workout: still running.
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 3 });
	ctx.togglePause();
	assert.equal(ctx.flow.mode, "workout_running");
	assert.equal(ctx.isPaused(), true);
	ctx.events.length = 0;
	return ctx;
}

const abortPressed = (ctx) => ctx.el.querySelector("#session-abort-btn").getAttribute("aria-pressed");

test("paused, Abort arms on the first tap and deletes nothing; a tap elsewhere lets go", async () => {
	const ctx = await pausedWithAbortReply(null);
	click(ctx, "session-abort-btn");
	assert.equal(abortPressed(ctx), "true");
	assert.deepEqual(ctx.events, []);
	assert.equal(ctx.isPaused(), true);
	click(ctx, "session-pause-choices");
	assert.equal(abortPressed(ctx), "false");
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("an armed abort asks alone: Finish early steps aside, and a tap on the screen lets go without resuming", async () => {
	const ctx = await pausedWithAbortReply(null);
	const ring = new FakeElement("div");
	ring.id = "ring-container";
	ctx.el.append(ring);
	const finishEarly = ctx.el.querySelector("#finish-early-btn");
	click(ctx, "session-abort-btn");
	assert.equal(finishEarly.hasAttribute("inert"), true);
	click(ctx, "ring-container");
	assert.equal(abortPressed(ctx), "false");
	assert.equal(ctx.isPaused(), true);
	assert.equal(finishEarly.hasAttribute("inert"), false);
	click(ctx, "ring-container");
	assert.equal(ctx.isPaused(), false);
	ctx.destroyed();
});

test("Finish early asks first: the first tap arms it alone, the second finishes, a tap elsewhere lets go", async () => {
	const ctx = await pausedWithAbortReply(null);
	const ring = new FakeElement("div");
	ring.id = "ring-container";
	ctx.el.append(ring);
	const finish = ctx.el.querySelector("#finish-early-btn");
	const abort = ctx.el.querySelector("#session-abort-btn");
	click(ctx, "finish-early-btn");
	assert.equal(finish.getAttribute("aria-pressed"), "true");
	assert.equal(abort.hasAttribute("inert"), true);
	assert.notEqual(ctx.flow.mode, "completion_review");
	click(ctx, "ring-container");
	assert.equal(finish.getAttribute("aria-pressed"), "false");
	assert.equal(abort.hasAttribute("inert"), false);
	assert.equal(ctx.isPaused(), true);
	tapFinishEarly(ctx);
	assert.equal(ctx.flow.mode, "completion_review");
	ctx.destroyed();
});

test("Escape lets go of an armed abort", async () => {
	const ctx = await pausedWithAbortReply(null);
	click(ctx, "session-abort-btn");
	ctx.el.dispatchEvent({
		type: "keydown",
		key: "Escape",
		target: ctx.el.querySelector("#session-abort-btn"),
		preventDefault() {},
	});
	assert.equal(abortPressed(ctx), "false");
	ctx.destroyed();
});

test("a second tap on Abort deletes the session, clears the device copy, and goes Home", async () => {
	const originalWindow = globalThis.window;
	const navigations = [];
	globalThis.window = { location: { assign: (path) => navigations.push(path) }, dispatchEvent() {} };
	const discarded = [];
	const ctx = await pausedWithAbortReply({ status: "discarded" }, discarded);
	try {
		click(ctx, "session-abort-btn");
		click(ctx, "session-abort-btn");
		await ctx.discarding;

		assert.deepEqual(ctx.events, [{ name: "discard_session", payload: {} }]);
		assert.deepEqual(discarded, [[41, "hash-1"]]);
		assert.deepEqual(navigations, ["/"]);
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("a refused abort stays paused, lets go of Abort and says so", async () => {
	const originalWindow = globalThis.window;
	const navigations = [];
	globalThis.window = { location: { assign: (path) => navigations.push(path) }, dispatchEvent() {} };
	const ctx = await pausedWithAbortReply({ status: "error" });
	try {
		click(ctx, "session-abort-btn");
		click(ctx, "session-abort-btn");
		await ctx.discarding;

		assert.deepEqual(navigations, []);
		assert.equal(ctx.isPaused(), true);
		assert.equal(abortPressed(ctx), "false");
		const error = ctx.el.querySelector("#session-abort-error");
		assert.equal(error.hidden, false);
		assert.match(error.textContent, /Could not abort/);
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("an abort in flight keeps the workout paused", async () => {
	const ctx = await pausedWithAbortReply(null);
	click(ctx, "session-abort-btn");
	click(ctx, "session-abort-btn");
	assert.ok(ctx.discarding);
	assert.equal(ctx.canTogglePause(), false);
	assert.equal(ctx.el.querySelector("#session-abort-btn").hasAttribute("disabled"), true);
	ctx.destroyed();
});

test("resuming lets go of an armed abort", async () => {
	const ctx = await pausedWithAbortReply(null);
	click(ctx, "session-abort-btn");
	ctx.togglePause();
	assert.equal(ctx.isPaused(), false);
	assert.equal(abortPressed(ctx), "false");
	ctx.destroyed();
});

test("running, not paused, Abort does nothing", async () => {
	const ctx = await pausedWithAbortReply(null);
	ctx.togglePause();
	click(ctx, "session-abort-btn");
	assert.equal(abortPressed(ctx), "false");
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

async function finishedWithDiscardReply(reply, discarded = []) {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({
			loadDraft: async () => null,
			saveDraft: async () => {},
			discardSession: async (...args) => {
				discarded.push(args);
			},
		}),
	});
	ctx.pushEvent = (name, payload, callback) => {
		ctx.events.push({ name, payload });
		if (reply) callback(reply);
	};
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();
	return ctx;
}

const deletePressed = (ctx) => ctx.el.querySelector("#session-discard-btn").getAttribute("aria-pressed");
const finishArmed = (ctx) => ctx.el.querySelector("#session-completion-review").getAttribute("data-armed");

test("trash asks in place: the first tap arms it and deletes nothing, a tap elsewhere lets go", async () => {
	const ctx = await finishedWithDiscardReply(null);
	click(ctx, "session-discard-btn");
	assert.equal(deletePressed(ctx), "true");
	assert.equal(finishArmed(ctx), "delete");
	assert.deepEqual(ctx.events, []);

	// A tap on a mood while armed only lets go; it chooses nothing.
	const good = ctx.el.querySelectorAll("[data-mood]").find((b) => b.dataset.mood === "1");
	ctx.el.dispatchEvent({ type: "click", target: good, preventDefault() {} });
	assert.equal(deletePressed(ctx), "false");
	assert.equal(finishArmed(ctx), null);
	assert.equal(ctx.flow.completion.mood, null);
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("Escape lets go of an armed trash", async () => {
	const ctx = await finishedWithDiscardReply(null);
	click(ctx, "session-discard-btn");
	ctx.el.dispatchEvent({
		type: "keydown",
		key: "Escape",
		target: ctx.el.querySelector("#session-discard-btn"),
		preventDefault() {},
	});
	assert.equal(deletePressed(ctx), "false");
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("a confirmed discard deletes the session, clears the device copy, and goes Home", async () => {
	const originalWindow = globalThis.window;
	const navigations = [];
	globalThis.window = { location: { assign: (path) => navigations.push(path) }, dispatchEvent() {} };
	const discarded = [];
	const ctx = await finishedWithDiscardReply({ status: "discarded" }, discarded);
	try {
		click(ctx, "session-discard-btn");
		click(ctx, "session-discard-btn");
		await ctx.discarding;

		assert.deepEqual(ctx.events, [{ name: "discard_session", payload: {} }]);
		assert.deepEqual(discarded, [[41, "hash-1"]]);
		assert.deepEqual(navigations, ["/"]);
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("a refused discard keeps everything and says so", async () => {
	const originalWindow = globalThis.window;
	const navigations = [];
	globalThis.window = { location: { assign: (path) => navigations.push(path) }, dispatchEvent() {} };
	const discarded = [];
	const ctx = await finishedWithDiscardReply({ status: "error" }, discarded);
	try {
		click(ctx, "session-discard-btn");
		click(ctx, "session-discard-btn");
		await ctx.discarding;

		assert.deepEqual(discarded, []);
		assert.deepEqual(navigations, []);
		assert.equal(deletePressed(ctx), "false");
		assert.equal(ctx.el.querySelector("#session-save-errors").hidden, false);
		assert.equal(ctx.flow.mode, "completion_review");
	} finally {
		ctx.destroyed();
		globalThis.window = originalWindow;
	}
});

test("while a discard is in flight nothing else can change or save", async () => {
	const ctx = await finishedWithDiscardReply(null);
	click(ctx, "session-discard-btn");
	click(ctx, "session-discard-btn");
	assert.ok(ctx.discarding);
	const before = structuredClone(ctx.flow.completion);

	click(ctx, "completion-reps-more");
	const note = ctx.el.querySelector("#completion-note-input");
	note.value = "too late";
	ctx.el.dispatchEvent({ type: "input", target: note });
	ctx.saveCompletion();

	assert.deepEqual(ctx.flow.completion, before);
	assert.equal(ctx.flow.saveStatus, "idle");
	assert.equal(ctx.el.querySelector("#session-discard-btn").hasAttribute("disabled"), true);
	ctx.destroyed();
});

test("a discard with no answer gives up and says so", async (t) => {
	t.mock.timers.enable({ apis: ["setTimeout"] });
	const ctx = await finishedWithDiscardReply(null);
	click(ctx, "session-discard-btn");
	click(ctx, "session-discard-btn");
	t.mock.timers.tick(15_000);
	await ctx.discarding;

	assert.equal(ctx.discarding, null);
	assert.equal(ctx.el.querySelector("#session-save-errors").hidden, false);
	assert.equal(ctx.el.querySelector("#session-discard-btn").hasAttribute("disabled"), false);
	click(ctx, "completion-reps-more");
	assert.equal(ctx.flow.completion.burpeeCountProvenance, "manual");
	ctx.destroyed();
});

test("discard waits while a save is in flight", async () => {
	const ctx = await finishedWithDiscardReply({ status: "discarded" });
	ctx.dispatchFlow({ type: "SAVE_STARTED" });
	click(ctx, "session-discard-btn");
	click(ctx, "session-discard-btn");
	assert.deepEqual(ctx.events, []);
	ctx.destroyed();
});

test("an untouched mood is not saved, and tapping the chosen mood again clears it", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();

	assert.equal("mood" in ctx.completionPayload().workout_session, false);
	assert.equal(ctx.completionDraft().mood, null);

	const good = ctx.el.querySelectorAll("[data-mood]").find((b) => b.dataset.mood === "1");
	ctx.el.dispatchEvent({ type: "click", target: good, preventDefault() {} });
	assert.equal(ctx.completionPayload().workout_session.mood, 1);
	ctx.el.dispatchEvent({ type: "click", target: good, preventDefault() {} });
	assert.equal("mood" in ctx.completionPayload().workout_session, false);
	ctx.destroyed();
});

test("a restored draft keeps its early end and its missing mood", async () => {
	const ctx = mountedFlowHarness({
		poseTrackerReady: true,
		openSessionStore: async () => ({
			loadDraft: async () => completionDraft({ mood: null, ended_early: true }),
		}),
	});
	await ctx.started;
	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.mood, null);
	assert.equal(ctx.flow.completion.endedEarly, true);
	ctx.destroyed();
});

test("tags toggle with a tap and are saved with the note; none chosen sends none", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();

	assert.equal("tags" in ctx.completionPayload().workout_session, false);

	const tag = (name) =>
		ctx.el.querySelectorAll("[data-tag]").find((button) => button.dataset.tag === name);
	const tap = (target) => ctx.el.dispatchEvent({ type: "click", target, preventDefault() {} });
	tap(tag("tired"));
	tap(tag("hot"));
	tap(tag("travel"));
	tap(tag("travel"));
	assert.equal(ctx.completionPayload().workout_session.tags, "tired,hot");
	assert.equal(tag("tired").getAttribute("aria-pressed"), "true");
	assert.equal(tag("travel").getAttribute("aria-pressed"), "false");

	const note = ctx.el.querySelector("#completion-note-input");
	note.value = "Legs heavy";
	ctx.el.dispatchEvent({ type: "input", target: note });
	assert.equal(ctx.completionPayload().workout_session.note_post, "Legs heavy");
	assert.deepEqual(ctx.completionDraft().tags, ["tired", "hot"]);
	ctx.destroyed();
});

test("finishing early mid-workout says so on the finish screen", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 3 });
	// As in the browser: the count-in is over and the workout's clock is running.
	ctx.countdownCount = null;
	ctx.paused = true;

	tapFinishEarly(ctx);

	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.endedEarly, true);
	assert.equal(ctx.completionDraft().ended_early, true);
	ctx.destroyed();
});

test("a workout whose timer runs out is complete, not ended early", async () => {
	const ctx = mountedFlowHarness({ poseTrackerReady: true });
	await ctx.started;
	ctx.dispatchSegment({ type: "COUNTDOWN_DONE", now: 1 });
	ctx.startTime = 1;
	ctx.dispatchSegment({ type: "TICK", elapsedSec: 10 });
	ctx.completeWorkoutSegment();
	assert.equal(ctx.flow.mode, "completion_review");
	assert.equal(ctx.flow.completion.endedEarly, false);
	ctx.destroyed();
});
