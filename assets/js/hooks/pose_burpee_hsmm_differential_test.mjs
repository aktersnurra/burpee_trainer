import assert from "node:assert/strict";
import test from "node:test";

import {
	flushBurpeeHsmm,
	initialBurpeeHsmmState,
	segmentBurpeeHsmm,
	stepBurpeeHsmm,
} from "./pose_burpee_hsmm.mjs";
import { BURPEE_HSMM_MODEL } from "./pose_burpee_hsmm_model.mjs";
import {
	REFERENCE_PHASES,
	referenceDecode,
	referenceEvidence,
	referenceReps,
	referenceScore,
} from "./pose_burpee_hsmm_reference.mjs";

// The counter against a reference that tries every phase sequence (see the reference
// file). Recordings are random and short, since the reference is exponential; each case
// is reproducible from its seed, which a failure names.

const CASES = 1500;
const SCORE_TOLERANCE = 1e-7;
const FEATURES = [
	"worldBodyVerticalSpan",
	"worldHipVerticalSpan",
	"worldTorsoElevation",
	"worldWristVerticalSpan",
	"dWorldBodyVerticalSpan",
	"dWorldWristVerticalSpan",
];

function random(seed) {
	let state = seed >>> 0;
	const next = () => {
		state = (state + 0x6d2b79f5) >>> 0;
		let t = state;
		t = Math.imul(t ^ (t >>> 15), t | 1);
		t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
		return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
	};
	return {
		next,
		int: (low, high) => low + Math.floor(next() * (high - low + 1)),
		pick: (values) => values[Math.floor(next() * values.length)],
	};
}

// The fitted model, or one with the same emissions and random durations and exits, so
// short recordings reach every phase and every minimum.
function modelFor(rng) {
	if (rng.next() < 0.3) return BURPEE_HSMM_MODEL;
	const chance = () => 0.05 + 0.9 * rng.next();
	const toLowering = chance();
	return {
		...BURPEE_HSMM_MODEL,
		minTicks: Object.fromEntries(REFERENCE_PHASES.map((phase) => [phase, rng.int(1, 3)])),
		leave: Object.fromEntries(REFERENCE_PHASES.map((phase) => [phase, chance()])),
		branch: { standing: { lowering: toLowering, other: 1 - toLowering } },
	};
}

// A burpee-shaped walk through the phases, a few frames a tick, some of them unusable,
// with noise wide enough that the decoder has real choices to make.
function recordingFor(rng, model) {
	const order = { standing: ["lowering", "other"], lowering: ["pushup"], pushup: ["rising"], rising: ["standing"], other: ["standing"] };
	const ticks = rng.int(1, 11);
	const firstTick = rng.int(0, 50);
	const frames = [];
	let phase = "standing";
	for (let tick = 0; tick < ticks; tick++) {
		if (rng.next() < 0.45) phase = rng.pick(order[phase]);
		const count = rng.pick([0, 1, 1, 2, 3]);
		for (let frame = 0; frame < count; frame++) {
			const tMs = (firstTick + tick) * model.tickMs + rng.int(0, model.tickMs - 1);
			frames.push(frameFor(rng, model, rng.next() < 0.2 ? rng.pick(REFERENCE_PHASES) : phase, tMs));
		}
	}
	// The recording spans every tick up to the last one, seen or not.
	frames.push({ tMs: (firstTick + ticks - 1) * model.tickMs });
	return frames.sort((left, right) => left.tMs - right.tMs);
}

function frameFor(rng, model, phase, tMs) {
	const { mean, sd } = model.emissions[phase];
	const frame = {
		tMs,
		hasFullWorldLandmarkCoverage: true,
		poseConfidence: 0.9,
		macroLandmarkConfidence: 0.9,
		visibleFraction: 0.9,
	};
	FEATURES.forEach((name, index) => {
		frame[name] = mean[index] + sd[index] * 3 * (rng.next() + rng.next() - 1);
	});
	const defect = rng.next();
	if (defect < 0.05) frame.hasFullWorldLandmarkCoverage = false;
	else if (defect < 0.1) frame.poseConfidence = 0.3;
	else if (defect < 0.15) frame.visibleFraction = 0.2;
	else if (defect < 0.2) delete frame[rng.pick(FEATURES)];
	return frame;
}

function eachCase(check) {
	for (let seed = 1; seed <= CASES; seed++) {
		const rng = random(seed);
		const model = modelFor(rng);
		const frames = recordingFor(rng, model);
		try {
			check({ model, frames });
		} catch (error) {
			error.message = `seed ${seed}: ${error.message}`;
			throw error;
		}
	}
}

test("the phases the counter decodes are the most probable the model allows", () => {
	let nontrivial = 0;
	eachCase(({ model, frames }) => {
		const ticks = referenceEvidence(frames, model);
		const best = referenceDecode(ticks, model);
		const decoded = segmentBurpeeHsmm(frames, model).phases;

		assert.deepEqual(
			decoded.map(({ tMs, observed }) => [tMs, observed]),
			ticks.map(({ tick, evidence }) => [tick * model.tickMs, evidence !== null]),
		);
		const score = referenceScore(decoded.map(({ phase }) => phase), ticks, model);
		assert.ok(
			Math.abs(score - best.score) <= SCORE_TOLERANCE,
			`decoded ${decoded.map(({ phase }) => phase)} scores ${score}; best ${best.path} scores ${best.score}`,
		);
		if (new Set(best.path).size >= 3) nontrivial += 1;
	});
	// The recordings must make the decoder leave standing, or the test shows nothing.
	assert.ok(nontrivial >= CASES / 4, `only ${nontrivial} recordings left standing`);
});

test("the reps counted are the burpees in the decoded phases", () => {
	let counted = 0;
	eachCase(({ model, frames }) => {
		const { phases, reps } = segmentBurpeeHsmm(frames, model);
		assert.deepEqual(reps, referenceReps(phases, model));
		counted += reps.length;
	});
	assert.ok(counted >= CASES / 20, `only ${counted} reps in all recordings`);
});

test("counting live with a lag longer than the recording counts what counting afterwards does", () => {
	eachCase(({ model, frames }) => {
		const patient = { ...model, lagTicks: 1_000 };
		let state = initialBurpeeHsmmState(patient);
		const live = [];
		for (const frame of frames) {
			const stepped = stepBurpeeHsmm(state, frame);
			state = stepped.state;
			live.push(...stepped.reps);
		}
		live.push(...flushBurpeeHsmm(state).reps);

		assert.deepEqual(live, segmentBurpeeHsmm(frames, patient).reps);
	});
});
