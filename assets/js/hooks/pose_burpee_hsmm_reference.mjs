// A reference for the burpee rep counter, for tests only: slow, and written from the
// model's definition rather than from the decoder. It tries every phase sequence the
// model allows and scores each one segment by segment, where the decoder runs Viterbi
// over a chain of sub-states. See pose_burpee_hsmm_differential_test.mjs.

const PHASES = ["standing", "lowering", "pushup", "rising", "other"];
const FOLLOWS = {
	standing: ["lowering", "other"],
	lowering: ["pushup"],
	pushup: ["rising"],
	rising: ["standing"],
	other: ["standing"],
};
const FEATURES = [
	"worldBodyVerticalSpan",
	"worldHipVerticalSpan",
	"worldTorsoElevation",
	"worldWristVerticalSpan",
	"dWorldBodyVerticalSpan",
	"dWorldWristVerticalSpan",
];
const REP_PHASES = ["lowering", "pushup", "rising"];

// One entry per 100 ms tick from the first frame to the last: the mean log-likelihood
// of each phase over the tick's usable frames, or null when it has none.
export function referenceEvidence(frames, model) {
	const timed = frames.filter((frame) => Number.isFinite(frame?.tMs));
	if (timed.length === 0) return [];
	const tickOf = (frame) => Math.floor(frame.tMs / model.tickMs);
	const first = tickOf(timed[0]);
	const last = Math.max(...timed.map(tickOf));
	const ticks = [];
	for (let tick = first; tick <= last; tick++) {
		const usable = timed.filter((frame) => tickOf(frame) === tick && usableFrame(frame));
		const evidence =
			usable.length === 0
				? null
				: PHASES.map(
						(phase) =>
							usable.reduce((sum, frame) => sum + logLikelihood(model, phase, frame), 0) /
							usable.length,
					);
		ticks.push({ tick, evidence });
	}
	return ticks;
}

function usableFrame(frame) {
	const confidence = Number.isFinite(frame.poseConfidence) ? frame.poseConfidence : frame.confidence;
	return (
		frame.hasFullWorldLandmarkCoverage === true &&
		confidence >= 0.5 &&
		frame.macroLandmarkConfidence >= 0.5 &&
		frame.visibleFraction >= 0.35 &&
		FEATURES.every((name) => Number.isFinite(frame[name]))
	);
}

// A frame is the phase's Gaussian with probability 1 - outlierWeight, else an outlier.
function logLikelihood(model, phase, frame) {
	const { mean, sd } = model.emissions[phase];
	let density = 1;
	FEATURES.forEach((name, index) => {
		const z = (frame[name] - mean[index]) / sd[index];
		density *= Math.exp(-0.5 * z * z) / (sd[index] * Math.sqrt(2 * Math.PI));
	});
	return Math.log(
		(1 - model.outlierWeight) * density + model.outlierWeight * Math.exp(model.outlierLogDensity),
	);
}

// The log-probability of one phase sequence with its evidence, or -Infinity when the
// model does not allow it. The athlete is standing, free to leave, before the first tick.
export function referenceScore(path, ticks, model) {
	let score = 0;
	path.forEach((phase, index) => {
		const evidence = ticks[index].evidence;
		if (evidence) score += evidence[PHASES.indexOf(phase)];
	});

	const segments = [];
	for (const phase of path) {
		const lastSegment = segments[segments.length - 1];
		if (lastSegment && lastSegment.phase === phase) lastSegment.ticks += 1;
		else segments.push({ phase, ticks: 1 });
	}

	// The standing before the first tick has served its minimum already.
	let previous = { phase: "standing", ticks: 0, served: true };
	for (const [index, segment] of segments.entries()) {
		const final = index === segments.length - 1;
		if (index === 0 && segment.phase === "standing") {
			score += segment.ticks * Math.log(1 - model.leave.standing);
			previous = { ...segment, served: true };
			continue;
		}
		if (!FOLLOWS[previous.phase].includes(segment.phase)) return -Infinity;
		const branch = model.branch[previous.phase]?.[segment.phase] ?? 1;
		score += Math.log(model.leave[previous.phase] * branch);

		const minimum = model.minTicks[segment.phase];
		if (segment.ticks < minimum && !final) return -Infinity;
		score += Math.max(0, segment.ticks - minimum) * Math.log(1 - model.leave[segment.phase]);
		previous = segment;
	}
	return score;
}

// Every sequence that moves only along FOLLOWS, scored; the best one wins.
export function referenceDecode(ticks, model) {
	let best = { path: [], score: ticks.length === 0 ? 0 : -Infinity };
	const path = [];
	const extend = (previous) => {
		if (path.length === ticks.length) {
			const score = referenceScore(path, ticks, model);
			if (score > best.score) best = { path: [...path], score };
			return;
		}
		for (const phase of [previous, ...FOLLOWS[previous]]) {
			path.push(phase);
			extend(phase);
			path.pop();
		}
	};
	extend("standing");
	return best;
}

// The reps a phase sequence counts. A burpee is a run of lowering, pushup and rising that
// ends in standing: counted when the standing is seen, if the run rose and was seen in at
// least two of its three phases. It is dated at the first standing tick after the run. A
// run that ends in "other", or goes down again before a standing tick is seen, is no rep.
export function referenceReps(phases, model) {
	const reps = [];
	let index = 0;
	while (index < phases.length) {
		if (!REP_PHASES.includes(phases[index].phase)) {
			index += 1;
			continue;
		}
		const run = [];
		while (index < phases.length && REP_PHASES.includes(phases[index].phase)) {
			run.push(phases[index]);
			index += 1;
		}
		const returned = index;
		let seenStanding = null;
		while (index < phases.length && phases[index].phase === "standing") {
			if (phases[index].observed) {
				seenStanding = index;
				break;
			}
			index += 1;
		}
		if (seenStanding === null) continue;

		const rose = run.some((tick) => tick.phase === "rising");
		const seenPhases = new Set(run.filter((tick) => tick.observed).map((tick) => tick.phase));
		if (rose && seenPhases.size >= 2) reps.push(phases[returned].tMs);
		index = seenStanding + 1;
	}
	return reps;
}

export { PHASES as REFERENCE_PHASES };
