// Progress's chart draws itself the first time it opens each day; after that it is just there.
const KEY = "burpee:chart-drawn";

export default {
	mounted() {
		const today = new Date().toDateString();
		try {
			if (localStorage.getItem(KEY) === today) return;
			localStorage.setItem(KEY, today);
		} catch {
			return; // Nowhere to remember it: never draw rather than draw every time.
		}
		this.el.dataset.draw = "";
	},
};
