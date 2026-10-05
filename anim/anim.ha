// anim: animation math.

// ---- basic functions ----

export fn absf(x: f32) f32 = {
	if (x < 0.0) {
		return -x;
	};
	return x;
};

export fn clamp01(x: f32) f32 = {
	if (x < 0.0) {
		return 0.0;
	};
	if (x > 1.0) {
		return 1.0;
	};
	return x;
};

export fn smooth(t: f32) f32 = {
	const c = clamp01(t);
	return c * c * (3.0f32 - 2.0f32 * c);
};

export fn ease_out(t: f32) f32 = {
	const c = 1.0f32 - clamp01(t);
	return 1.0f32 - c * c * c;
};

// ---- approaching a target ----

// The fraction of the remaining distance a value covers in time dt at speed rate (1/s).
export fn decay_factor(rate: f32, dt: f32) f32 = {
	const x = rate * dt;
	if (x <= 0.0) {
		return 0.0;
	};
	const denom = 1.0f32 + x + x * x / 2.0f32 + x * x * x / 6.0f32;
	return 1.0f32 - 1.0f32 / denom;
};

// One step of exponential approach cur → target.
export fn approach(cur: f32, target: f32, rate: f32, dt: f32, eps: f32) f32 = {
	const next = cur + (target - cur) * decay_factor(rate, dt);
	if (absf(target - next) < eps) {
		return target;
	};
	return next;
};

// ---- cursor blink ----
// 1000 ms cycle: 450 lit, 150 fading out, 250 off, 150 fading back in.

def BLINK_CYCLE: u64 = 1000;
def BLINK_ON: u64 = 450;
def BLINK_FADE: u64 = 150;
def BLINK_OFF: u64 = 250;

export type blink = struct {
	// Cursor opacity 0..1.
	alpha: f32,
	// How many milliseconds until it changes. 0 means it changes every frame.
	wait_ms: u32,
};

// Blink state idle_ms milliseconds after the last input.