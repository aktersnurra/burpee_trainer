export function sessionProgressForElapsed(elapsedSec, totalDurationSec) {
	const elapsed = Number(elapsedSec);
	const total = Number(totalDurationSec);
	if (!Number.isFinite(elapsed) || !Number.isFinite(total) || total <= 0) {
		return 0;
	}
	return clamp(elapsed / total);
}

export function countdownDisplayModel({
	value,
	totalDone,
	totalTarget,
	timeLeftSec,
	sessionProgress = null,
}) {
	return {
		visual: { state: "count_in", progress: 0, pulse: null },
		primaryCount: value,
		countdownDots: null,
		setProgress: null,
		sessionProgress,
		totalDone,
		totalTarget,
		timeLeftSec,
	};
}

export function runningDisplayModel({
	timeline = [],
	frame,
	timeLeftSec,
	sessionProgress = null,
	repProgress = null,
	totalDone,
	totalTarget,
	countedAtSec,
	cameraTrusted = false,
}) {
	const event = frame?.event;
	const kind = eventKind(event);
	const isRest = kind === "rest";
	const isWork = kind === "work";
	const remainingSec = frame?.phase_remaining ?? timeLeftSec ?? 0;
	const beat = isWork
		? beatState({
				event,
				phaseElapsedSec: frame?.phase_elapsed || 0,
				countedAtSec,
				cameraTrusted,
				nextSet: nextSetAfter(timeline, frame),
			})
		: null;
	const visual = beat
		? {
				state: "work_active",
				progress: beat.fill,
				draining: beat.draining,
				pace: beat.pace,
				lead: beat.lead,
				restLeft: restLeftOf(frame),
				pulse: null,
			}
		: visualStateForFrame({ isRest, remainingSec });

	return {
		visual,
		beat,
		primaryCount:
			visual.state === "rest_count_in"
				? Math.max(Math.ceil(remainingSec), 1)
				: isRest
					? formatClock(remainingSec)
					: beat
						? beat.nextReps ?? Math.max((event?.reps || 0) - beat.done, 0)
						: 0,
		countdownDots: null,
		restTimeLeftSec: isRest ? remainingSec : null,
		...positionForFrame({
			shown: visual.state === "rest" || Boolean(beat?.longWait),
			timeline,
			frame,
			totalDone,
		}),
		sessionProgress,
		repProgress,
		totalDone,
		totalTarget,
		timeLeftSec,
	};
}

// The set that starts the moment this one's time ends, with no rest between them.
function nextSetAfter(timeline, frame) {
	const next = timeline[(frame?.index ?? -1) + 1];
	return Number.isInteger(frame?.index) && eventKind(next) === "work" ? next : null;
}

// A set that ran into its rest (runIntoRest): the share of that rest still left before the
// next set's count-in, 1 as the set's own time ends and 0 at the count-in. Otherwise null.
function restLeftOf(frame) {
	const overrun = frame?.event?.ran_late ? Number(frame.event.overrun_sec) : 0;
	if (!(overrun > 0) || frame.phase_remaining > overrun + EPS) return null;
	return clamp(frame.phase_remaining / overrun);
}

function visualStateForFrame({ isRest, remainingSec }) {
	// The timeline has ended, but the camera may still be settling its final rep.
	if (!isRest) {
		return { state: "work_active", progress: 1, pulse: null };
	}

	if (remainingSec > 3) {
		return { state: "rest", progress: 0, pulse: null };
	}

	return { state: "rest_count_in", progress: 0, pulse: null };
}

// Small enough to absorb float error at a beat or due time, never a real moment.
const EPS = 1e-9;

// A set as a run of beats. Rep k (from 1) has its beat at (k-1)c and is due at (k-1)c + a.
// A rep is done when the camera counts it (countedAtSec, seconds from the set's start, in
// order) or, without the camera, at its due time. The fill rises from the beat to the due
// time and holds full until the rep is done. Then it is the wait for the next beat, 1 when
// the rep is done and 0 on the beat: a line that falls from the top, however early the rep
// came. The set's last rep has no gap, as a rest or the finish follows it; when another set
// follows at once (nextSet), its gap is the wait for that set's first beat, and nextReps is the
// count that set starts on.
export function beatState({
	event,
	phaseElapsedSec,
	countedAtSec,
	cameraTrusted = false,
	nextSet = null,
}) {
	const reps = event?.reps || 0;
	const c = Number(event?.sec_per_rep) || 0;
	const configured = Number(event?.sec_per_burpee);
	const a = configured > 0 ? Math.min(configured, c) : c;
	const t = Math.max(Number(phaseElapsedSec) || 0, 0);
	if (reps <= 0 || c <= 0) {
		return { repOn: 1, done: 0, fill: 1, draining: false, pace: "steady", lead: null };
	}

	const beatOf = (k) => (k - 1) * c;
	const dueOf = (k) => beatOf(k) + a;
	const doneAt = cameraTrusted
		? (countedAtSec || []).slice(0, reps)
		: Array.from({ length: reps }, (_, i) => dueOf(i + 1));
	const doneBy = (time) => doneAt.filter((at) => at <= time + EPS).length;

	const done = doneBy(t);
	if (done >= reps) {
		const end = Number.isFinite(event.duration_sec) ? event.duration_sec : reps * c;
		if (nextSet && t < end - EPS) {
			return {
				repOn: reps,
				done,
				...waitFor(end, doneAt[reps - 1]),
				pace: lastPace(),
				nextReps: nextSet.reps || 0,
			};
		}
		return { repOn: reps, done, fill: 0, draining: false, pace: lastPace(), lead: null };
	}

	const repOn = done + 1;
	const next = beatOf(repOn);
	const draining = done >= 1 && t < next - EPS;
	const { fill, lead, longWait = false } = draining
		? waitFor(next, doneAt[done - 1])
		: { fill: clamp((t - next) / a), lead: null };
	const pace = !cameraTrusted
		? "steady"
		: t > dueOf(repOn) + EPS
			? "behind"
			: lastPace();

	return { repOn, done, fill, draining, pace, lead, longWait };

	// The line from the rep done at `from` to the beat at `to`, and its 3, 2, 1.
	function waitFor(to, from) {
		const gap = to - from;
		const left = to - t;
		return {
			fill: clamp(left / gap),
			draining: true,
			longWait: gap > 3 + EPS,
			lead: gap > 3 + EPS && left <= 3 + EPS ? Math.ceil(left - EPS) : null,
		};
	}

	function lastPace() {
		if (!cameraTrusted || done < 1) return "steady";
		return dueOf(done) - doneAt[done - 1] >= 0.2 * a - EPS ? "ahead" : "steady";
	}
}

// Where the workout is, for a moment with time to read it: a rest, or a wait over three
// seconds between two reps. Sets and reps done of all, and the next set's reps in a rest (a
// wait already shows its count).
function positionForFrame({ shown, timeline, frame, totalDone }) {
	if (!shown) return { setProgress: null, repPosition: null, nextReps: null };
	const reps = timeline.reduce((total, event) => total + (event.reps || 0), 0);
	const next =
		eventKind(frame?.event) === "rest"
			? timeline.slice(frame.index + 1).find((event) => eventKind(event) === "work")
			: null;
	return {
		setProgress: setProgressForFrame(timeline, frame),
		repPosition: Number.isInteger(totalDone) ? `${totalDone}/${reps}` : null,
		nextReps: next?.reps ?? null,
	};
}

function setProgressForFrame(timeline, frame) {
	const total = timeline.filter((event) => eventKind(event) === "work").length;
	const completed = timeline
		.slice(0, frame?.index ?? 0)
		.filter((event) => eventKind(event) === "work").length;
	const position =
		eventKind(frame?.event) === "work" ? completed + 1 : completed;

	return total > 1 ? `${position}/${total}` : null;
}

function eventKind(event) {
	return event?.kind;
}

function clamp(value) {
	return Math.min(Math.max(value, 0), 1);
}

// Rest reads as a time, 0:23, so from across the room it is never taken for 23 reps.
export function formatClock(sec) {
	const total = Math.max(Math.ceil(sec || 0), 0);
	return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}
