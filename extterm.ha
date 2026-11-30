// Opens the user's own terminal emulator in a folder (for when the built-in panel isn't enough).

use fs;
use os;
use os::exec;

const EMULATORS: [_]str = [
	"kitty", "foot", "alacritty", "wezterm", "ghostty",
	"gnome-terminal", "konsole", "xfce4-terminal", "tilix", "xterm",
];

// $TERMINAL if it exists, else the first known emulator found on PATH.
fn find_emulator() (str | void) = {
	match (os::getenv("TERMINAL")) {
	case let t: str =>
		if (len(t) > 0 && exec::lookup(t) is str) {
			return t;
		};
	case void => void;
	};
	for (let i = 0z; i < len(EMULATORS); i += 1) {
		if (exec::lookup(EMULATORS[i]) is str) {
			return EMULATORS[i];
		};
	};
};

// Starts the emulator detached from Leveret, in dir. Returns its name, or void when none exists.
fn open_external_terminal(dir: str) (str | void) = {
	const name = match (find_emulator()) {
	case let n: str =>
		yield n;
	case void =>
		return;
	};
	// setsid -f lets it outlive us; the emulator starts in the working directory we give it
	const c = if (name == "wezterm") {
		yield exec::cmd("setsid", "-f", name, "start", "--cwd", dir);
	} else {
		yield exec::cmd("setsid", "-f", name);
	};
	let cmd = match (c) {
	case let c: exec::command =>
		yield c;
	case =>
		return;
	};
	defer exec::finish(&cmd);
	exec::chdir(&cmd, dir);
	match (exec::nullstd(&cmd)) {
	case => void;
	};
	match (exec::start(&cmd)) {
	case let p: exec::process =>
		match (exec::wait(&p)) {
		case => void;
		};
	case => return;
	};
	return name;
};
