// The coach in the bar is a plain link to a new chat. A tap shows what it asks while the chat
// opens. With two coaches a long press, or a right-click (or the menu key), opens the choice of
// coach instead (`data-open-menu`, a LiveView command) and the press opens no chat.
export const LONG_PRESS_MS = 500;
const ASKING_MS = 2200;

export function createCoachLink({ el, bar, win, openMenu }) {
	let press = null;
	let held = false;
	let asking = null;

	const letGo = () => {
		win.clearTimeout(press);
		press = null;
	};
	const onDown = (event) => {
		held = false;
		if (!openMenu || event.button) return;
		letGo();
		press = win.setTimeout(() => {
			held = true;
			openMenu();
		}, LONG_PRESS_MS);
	};
	const onMenu = (event) => {
		if (!openMenu) return;
		event.preventDefault();
		letGo();
		if (!held) openMenu();
		held = event.pointerType === "touch";
	};
	const onClick = (event) => {
		letGo();
		if (held) {
			held = false;
			event.preventDefault();
			event.stopPropagation();
			return;
		}
		win.clearTimeout(asking);
		bar.dataset.asking = "";
		asking = win.setTimeout(() => delete bar.dataset.asking, ASKING_MS);
	};

	const listeners = {
		pointerdown: onDown,
		pointerup: letGo,
		pointercancel: letGo,
		pointerleave: letGo,
		contextmenu: onMenu,
		click: onClick,
	};

	return {
		mount: () => Object.entries(listeners).forEach(([name, callback]) => el.addEventListener(name, callback)),
		destroy() {
			letGo();
			win.clearTimeout(asking);
			Object.entries(listeners).forEach(([name, callback]) => el.removeEventListener(name, callback));
		},
	};
}

export default {
	mounted() {
		this.link = createCoachLink({
			el: this.el,
			bar: this.el.closest("nav"),
			win: window,
			openMenu: this.el.dataset.openMenu && (() => this.js().exec(this.el.dataset.openMenu)),
		});
		this.link.mount();
	},
	destroyed() {
		this.link.destroy();
	},
};
