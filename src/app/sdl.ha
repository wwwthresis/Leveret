// Platform layer: hand-written SDL3 and SDL3_ttf bindings + event decoder.

use strings;
use types::c;

// ---- constants ----

def SDL_INIT_VIDEO: u32 = 0x00000020;

// Window flags.
def SDL_WINDOW_RESIZABLE: u64 = 0x20;
def SDL_WINDOW_HIGH_PIXEL_DENSITY: u64 = 0x2000;
def SDL_WINDOW_TRANSPARENT: u64 = 0x40000000;

def SDL_BLENDMODE_BLEND: u32 = 0x00000001;

def SDL_EVENT_QUIT: u32 = 0x100;
def SDL_EVENT_KEY_DOWN: u32 = 0x300;
def SDL_EVENT_TEXT_INPUT: u32 = 0x303;
def SDL_EVENT_MOUSE_MOTION: u32 = 0x400;
def SDL_EVENT_MOUSE_DOWN: u32 = 0x401;
def SDL_EVENT_MOUSE_UP: u32 = 0x402;
def SDL_EVENT_MOUSE_WHEEL: u32 = 0x403;
def SDL_EVENT_DROP_FILE: u32 = 0x1000;

// SDL3 keys: ordinary ones are Unicode, special ones are scancode | (1 << 30).
def SDLK_BACKSPACE: u32 = 0x08;
def SDLK_TAB: u32 = 0x09;
def SDLK_SLASH: u32 = 0x2F;
def SDLK_BACKSLASH: u32 = 0x5C;
def SDLK_D: u32 = 0x64;
def SDLK_G: u32 = 0x67;
def SDLK_SPACE: u32 = 0x20;
def SDLK_H: u32 = 0x68;
def SDLK_R: u32 = 0x72;
def SDLK_EQUALS: u32 = 0x3D;
def SDLK_PLUS: u32 = 0x2B;
def SDLK_MINUS: u32 = 0x2D;
def SDLK_0: u32 = 0x30;
def SDLK_KP_PLUS: u32 = 0x40000057;
def SDLK_KP_MINUS: u32 = 0x40000056;
def SDLK_KP_0: u32 = 0x40000062;
def SDLK_RETURN: u32 = 0x0D;
def SDLK_GRAVE: u32 = 0x60;
def SDLK_INSERT: u32 = 0x40000049;
def SDLK_DELETE: u32 = 0x7F;
def SDLK_ESCAPE: u32 = 0x1B;
// Letters arrive in lowercase; with Shift/CapsLock uppercase is possible too (code - 0x20).
def SDLK_A: u32 = 0x61;
def SDLK_B: u32 = 0x62;
def SDLK_F: u32 = 0x66;
def SDLK_N: u32 = 0x6E;
def SDLK_T: u32 = 0x74;
def SDLK_W: u32 = 0x77;
def SDLK_O: u32 = 0x6F;
def SDLK_P: u32 = 0x70;
def SDLK_F1: u32 = 0x4000003A;
def SDLK_F2: u32 = 0x4000003B;
def SDLK_F6: u32 = 0x4000003F;
def SDLK_F3: u32 = 0x4000003C;
def SDLK_F7: u32 = 0x40000040;
def SDLK_F8: u32 = 0x40000041;
def SDLK_F12: u32 = 0x40000045;
def SDLK_C: u32 = 0x63;
def SDLK_3: u32 = 0x33;
def SDLK_2: u32 = 0x32;
def SDLK_1: u32 = 0x31;
def SDLK_L: u32 = 0x6c;
def SDLK_K: u32 = 0x6b;
def SDLK_S: u32 = 0x73;
def SDLK_V: u32 = 0x76;
def SDLK_X: u32 = 0x78;
def SDLK_Y: u32 = 0x79;
def SDLK_Z: u32 = 0x7A;
def SDLK_RIGHT: u32 = 0x4000004F;
def SDLK_LEFT: u32 = 0x40000050;
def SDLK_DOWN: u32 = 0x40000051;
def SDLK_UP: u32 = 0x40000052;
def SDLK_HOME: u32 = 0x4000004A;
def SDLK_PAGEUP: u32 = 0x4000004B;
def SDLK_END: u32 = 0x4000004D;
def SDLK_PAGEDOWN: u32 = 0x4000004E;

// Modifiers (SDL_Keymod): left/right Shift and Ctrl.
def KMOD_SHIFT: u16 = 0x0003;
def KMOD_CTRL: u16 = 0x00C0;
def KMOD_ALT: u16 = 0x0300;

// ---- types ----

type color = struct { r: u8, g: u8, b: u8, a: u8 };
type frect = struct { x: f32, y: f32, w: f32, h: f32 };
type irect = struct { x: int, y: int, w: int, h: int };

// SDL_Vertex: position, color (float 0..1, like SDL_FColor) and texture coordinates.
type vertex = struct {
	x: f32, y: f32,
	r: f32, g: f32, b: f32, a: f32,
	tu: f32, tv: f32,
};

// ---- SDL ----

@symbol("SDL_SetHint") fn sdl_set_hint(name: *const c::char, value: *const c::char) bool;
@symbol("SDL_Init") fn sdl_init(flags: u32) bool;
@symbol("SDL_Quit") fn sdl_quit() void;
@symbol("SDL_CreateWindow") fn sdl_create_window(title: *const c::char, w: int, h: int, flags: u64) nullable *opaque;
@symbol("SDL_CreateRenderer") fn sdl_create_renderer(win: *opaque, name: nullable *const c::char) nullable *opaque;
@symbol("SDL_SetWindowTitle") fn sdl_set_window_title(win: *opaque, title: *const c::char) bool;
@symbol("SDL_SetWindowIcon") fn sdl_set_window_icon(win: *opaque, icon: *opaque) bool;
@symbol("SDL_CreateSystemCursor") fn sdl_create_system_cursor(id: u32) nullable *opaque;
@symbol("SDL_SetCursor") fn sdl_set_cursor(cursor: *opaque) bool;
@symbol("SDL_GetWindowSize") fn sdl_get_window_size(win: *opaque, w: *int, h: *int) bool;
@symbol("SDL_GetWindowDisplayScale") fn sdl_get_window_display_scale(win: *opaque) f32;
@symbol("SDL_StartTextInput") fn sdl_start_text_input(win: *opaque) bool;
@symbol("SDL_PollEvent") fn sdl_poll_event(ev: *[16]u64) bool;
@symbol("SDL_WaitEventTimeout") fn sdl_wait_event_timeout(ev: *[16]u64, timeout_ms: i32) bool;
@symbol("SDL_GetModState") fn sdl_get_mod_state() u16;
@symbol("SDL_GetTicks") fn sdl_get_ticks() u64;
@symbol("SDL_GetTicksNS") fn sdl_get_ticks_ns() u64;
@symbol("SDL_free") fn sdl_free(mem: *opaque) void;

// Clipboard. Set takes a NUL-terminated string. Get returns a new
// NUL-terminated string, which must be freed via sdl_free.
@symbol("SDL_SetClipboardText") fn sdl_set_clipboard_text(text: *const c::char) bool;
@symbol("SDL_GetClipboardText") fn sdl_get_clipboard_text() nullable *[*]u8;

@symbol("SDL_SetRenderVSync") fn sdl_set_render_vsync(ren: *opaque, vsync: int) bool;
@symbol("SDL_SetRenderDrawBlendMode") fn sdl_set_render_draw_blend_mode(ren: *opaque, mode: u32) bool;
@symbol("SDL_GetCurrentRenderOutputSize") fn sdl_get_current_render_output_size(ren: *opaque, w: *int, h: *int) bool;
@symbol("SDL_SetRenderDrawColor") fn sdl_set_render_draw_color(ren: *opaque, r: u8, g: u8, b: u8, a: u8) bool;
@symbol("SDL_RenderClear") fn sdl_render_clear(ren: *opaque) bool;
@symbol("SDL_RenderPresent") fn sdl_render_present(ren: *opaque) bool;
@symbol("SDL_RenderFillRect") fn sdl_render_fill_rect(ren: *opaque, rect: *const frect) bool;
@symbol("SDL_RenderTexture") fn sdl_render_texture(ren: *opaque, tex: *opaque, src: nullable *const frect, dst: *const frect) bool;
@symbol("SDL_RenderGeometry") fn sdl_render_geometry(ren: *opaque, tex: nullable *opaque, verts: *const vertex, nverts: int, indices: *const int, nidx: int) bool;
@symbol("SDL_SetRenderClipRect") fn sdl_set_render_clip_rect(ren: *opaque, rect: nullable *const irect) bool;

@symbol("SDL_LoadBMP") fn sdl_load_bmp(file: *const c::char) nullable *opaque;
@symbol("SDL_CreateTextureFromSurface") fn sdl_create_texture_from_surface(ren: *opaque, surf: *opaque) nullable *opaque;
@symbol("SDL_DestroyTexture") fn sdl_destroy_texture(tex: *opaque) void;
@symbol("SDL_DestroySurface") fn sdl_destroy_surface(surf: *opaque) void;
@symbol("SDL_CloseIO") fn sdl_close_io(io: *opaque) bool;
@symbol("SDL_GetTextureSize") fn sdl_get_texture_size(tex: *opaque, w: *f32, h: *f32) bool;
@symbol("SDL_SetTextureColorMod") fn sdl_set_texture_color_mod(tex: *opaque, r: u8, g: u8, b: u8) bool;
@symbol("SDL_SetTextureAlphaMod") fn sdl_set_texture_alpha_mod(tex: *opaque, alpha: u8) bool;

// ---- SDL3_ttf ----

@symbol("TTF_Init") fn ttf_init() bool;
@symbol("TTF_Quit") fn ttf_quit() void;
@symbol("TTF_OpenFont") fn ttf_open_font(file: *const c::char, ptsize: f32) nullable *opaque;
@symbol("TTF_CloseFont") fn ttf_close_font(font: *opaque) void;
@symbol("TTF_AddFallbackFont") fn ttf_add_fallback_font(font: *opaque, fallback: *opaque) bool;
@symbol("TTF_ClearFallbackFonts") fn ttf_clear_fallback_fonts(font: *opaque) void;
@symbol("TTF_GetFontLineSkip") fn ttf_get_font_line_skip(font: *opaque) int;
@symbol("TTF_RenderText_Blended") fn ttf_render_text_blended(font: *opaque, text: *const c::char, length: size, fg: color) nullable *opaque;
@symbol("TTF_GetStringSize") fn ttf_get_string_size(font: *opaque, text: *const c::char, length: size, w: *int, h: *int) bool;

// ---- events ----

// Events without data.
type signal = enum u8 {
	// The queue is empty or the wait timed out.
	NONE,
	// Window close.
	QUIT,
	// An event the editor is not interested in (mouse, focus, etc.).
	OTHER,
};

// Entered text (UTF-8).
type text_event = struct { text: []u8 };

// Key press: SDL3 key code and modifier mask.
type key_event = struct { key: u32, mods: u16 };

// Mouse (touchpad) wheel: dy > 0 means away from you (content moves down).
type wheel_event = struct { dx: f32, dy: f32 };

// Mouse in window coordinates (not buffer pixels). kind: 0 means motion, 1 means press, 2 means
// release.
type mouse_event = struct { kind: u8, button: u8, clicks: u8, x: f32, y: f32 };

// A file or folder dropped on the window (the path is allocated, free it).
type drop_event = struct { path: str };

type event = (signal | text_event | key_event | wheel_event | mouse_event | drop_event);

// Buffer for a raw SDL_Event (in SDL3 this is a 128-byte union).
type queue = struct { raw: [16]u64 };

fn f32_from_bits(b: u32) f32 = {
	let v = b;
	return *(&v: *f32);
};

// Decodes an event from q.raw.
fn decode_event(q: *queue) event = {
	const kind = (q.raw[0] & 0xFFFFFFFF): u32;
	if (kind == SDL_EVENT_QUIT) {
		return signal::QUIT;
	};
	if (kind == SDL_EVENT_TEXT_INPUT) {
		const p = q.raw[3]: uintptr: *[*]u8;
		let n = 0z;
		for (p[n] != 0) {
			n += 1;
		};
		return text_event { text = p[0..n] };
	};
	if (kind == SDL_EVENT_KEY_DOWN) {
		const key = (q.raw[3] >> 32): u32;
		const mods = (q.raw[4] & 0xFFFF): u16;
		return key_event { key = key, mods = mods };
	};
	if (kind == SDL_EVENT_MOUSE_WHEEL) {
		const f = &q.raw[3]: *[2]f32;
		return wheel_event { dx = f[0], dy = f[1] };
	};
	if (kind == SDL_EVENT_MOUSE_MOTION) {
		// state is bytes 24..28, x is 28..32, y is 32..36
		const x = (q.raw[3] >> 32): u32;
		const y = (q.raw[4] & 0xFFFFFFFF): u32;
		return mouse_event { kind = 0, button = 0, clicks = 0, x = f32_from_bits(x), y = f32_from_bits(y) };
	};
	if (kind == SDL_EVENT_MOUSE_DOWN || kind == SDL_EVENT_MOUSE_UP) {
		// button is byte 24, x is 28..32, y is 32..36
		const x = (q.raw[3] >> 32): u32;
		const y = (q.raw[4] & 0xFFFFFFFF): u32;
		const button = (q.raw[3] & 0xFF): u8;
		let kind_out: u8 = 2;
		if (kind == SDL_EVENT_MOUSE_DOWN) {
			kind_out = 1;
		};
		const clicks = ((q.raw[3] >> 16) & 0xFF): u8;
		return mouse_event {
			kind = kind_out,
			button = button,
			clicks = clicks,
			x = f32_from_bits(x),
			y = f32_from_bits(y),
		};
	};
	if (kind == SDL_EVENT_DROP_FILE) {
		// the path pointer is only valid until the next poll, so copy it now
		const p = q.raw[5]: uintptr: *[*]u8;
		if (p == null: *[*]u8) {
			return signal::OTHER;
		};
		let n = 0z;
		for (p[n] != 0) {
			n += 1;
		};
		match (strings::fromutf8(p[0..n])) {
		case let s: str =>
			return drop_event { path = strings::dup(s)! };
		case =>
			return signal::OTHER;
		};
	};
	return signal::OTHER;
};

fn poll_event(q: *queue) event = {
	if (!sdl_poll_event(&q.raw)) {
		return signal::NONE;
	};
	return decode_event(q);
};

// Waits for an event for at most timeout_ms milliseconds (0 means do not wait).
fn wait_event(q: *queue, timeout_ms: i32) event = {
	if (!sdl_wait_event_timeout(&q.raw, timeout_ms)) {
		return signal::NONE;
	};
	return decode_event(q);
};

// System cursor shapes (SDL_SystemCursor).
def CURSOR_DEFAULT: u32 = 0;
def CURSOR_TEXT: u32 = 1;
def CURSOR_EW_RESIZE: u32 = 7;
def CURSOR_POINTER: u32 = 11;
