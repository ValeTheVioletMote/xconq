package main

import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"

import "mercurius:ui"
import SDL "vendor:sdl3"

// Mercurius native UI shell. The CPU RGBA framebuffer is rendered entirely by
// mercurius:ui through headless engine/GDL APIs; SDL3 only presents frames and
// forwards keyboard/mouse/text/DPI events. Launching without --module opens the
// responsive classic new-game setup screen.

CANVAS_WIDTH  :: 1280
CANVAS_HEIGHT :: 800

sdl_error :: proc() -> string {
	err := SDL.GetError()
	if err == nil {
		return "unknown SDL error"
	}
	return string(err)
}

preview_arrow_hit :: proc(along, perp, extra: f32) -> bool {
	// Shaft from the tail (-10) to the head base; triangular head to +10.
	if along >= -10 - extra && along <= 2 && abs(perp) <= 2 + extra { return true }
	if along >= 1 - extra && along <= 10 + extra {
		half := (10 + extra - along) * (6 + extra) / (9 + extra)
		if abs(perp) <= half { return true }
	}
	return false
}

preview_make_pan_cursor :: proc(dx, dy: f32) -> ^SDL.Cursor {
	W :: 28
	H :: 28
	surf := SDL.CreateSurface(W, H, .RGBA32)
	if surf == nil { return nil }
	defer SDL.DestroySurface(surf)
	if !SDL.LockSurface(surf) { return nil }
	pix := ([^]u8)(surf.pixels)
	if pix == nil { SDL.UnlockSurface(surf); return nil }
	length := math.sqrt(dx * dx + dy * dy)
	if length <= 0 { length = 1 }
	nx := dx / length
	ny := dy / length
	for y := 0; y < H; y += 1 {
		for x := 0; x < W; x += 1 {
			i := y * int(surf.pitch) + x * 4
			fx := f32(x) - 13.5
			fy := f32(y) - 13.5
			along := fx * nx + fy * ny
			perp := -fx * ny + fy * nx
			pix[i + 0] = 0; pix[i + 1] = 0; pix[i + 2] = 0; pix[i + 3] = 0
			if preview_arrow_hit(along, perp, 1.5) {
				pix[i + 0] = 8; pix[i + 1] = 12; pix[i + 2] = 18; pix[i + 3] = 255
			}
			if preview_arrow_hit(along, perp, -0.5) {
				pix[i + 0] = 245; pix[i + 1] = 248; pix[i + 2] = 255; pix[i + 3] = 255
			}
			if preview_arrow_hit(along, perp, -2.0) {
				pix[i + 0] = 60; pix[i + 1] = 78; pix[i + 2] = 104; pix[i + 3] = 255
			}
		}
	}
	SDL.UnlockSurface(surf)
	return SDL.CreateColorCursor(surf, c.int(W / 2), c.int(H / 2))
}

cstring_to_string :: proc(p: cstring) -> string {
	if p == nil { return "" }
	n := 0
	ptr := ([^]u8)(p)
	for ptr[n] != 0 { n += 1 }
	return string(ptr[:n])
}

map_sdl_key :: proc(key: SDL.Keycode) -> ui.Key_Code {
	switch key {
	case SDL.K_ESCAPE: return .Escape
	case SDL.K_RETURN, SDL.K_KP_ENTER: return .Enter
	case SDL.K_BACKSPACE: return .Backspace
	case SDL.K_DELETE: return .Delete
	case SDL.K_TAB: return .Tab
	case SDL.K_INSERT: return .Insert
	case SDL.K_HOME: return .Home
	case SDL.K_END: return .End
	case SDL.K_PAGEUP, SDL.K_PAGEDOWN: return .PageUp if key == SDL.K_PAGEUP else .PageDown
	case SDL.K_UP: return .Up
	case SDL.K_DOWN: return .Down
	case SDL.K_LEFT: return .Left
	case SDL.K_RIGHT: return .Right
	case SDL.K_F1: return .F1
	case SDL.K_F2: return .F2
	case SDL.K_F3: return .F3
	case SDL.K_F4: return .F4
	case SDL.K_F5: return .F5
	case SDL.K_F6: return .F6
	case SDL.K_F7: return .F7
	case SDL.K_F8: return .F8
	case SDL.K_F9: return .F9
	case SDL.K_F10: return .F10
	case SDL.K_F11: return .F11
	case SDL.K_F12: return .F12
	case SDL.K_PLUS: return .Plus
	case SDL.K_MINUS: return .Minus
	case SDL.K_EQUALS: return .Equal
	case SDL.K_COMMA: return .Comma
	case SDL.K_PERIOD: return .Period
	case SDL.K_SLASH: return .Slash
	case SDL.K_SEMICOLON: return .Semicolon
	case SDL.K_APOSTROPHE: return .Quote
	case SDL.K_LEFTBRACKET: return .LeftBracket
	case SDL.K_RIGHTBRACKET: return .RightBracket
	case SDL.K_0: return .Digit0
	case SDL.K_1: return .Digit1
	case SDL.K_2: return .Digit2
	case SDL.K_3: return .Digit3
	case SDL.K_4: return .Digit4
	case SDL.K_5: return .Digit5
	case SDL.K_6: return .Digit6
	case SDL.K_7: return .Digit7
	case SDL.K_8: return .Digit8
	case SDL.K_9: return .Digit9
	case SDL.K_A: return .A
	case SDL.K_B: return .B
	case SDL.K_C: return .C
	case SDL.K_D: return .D
	case SDL.K_E: return .E
	case SDL.K_F: return .F
	case SDL.K_G: return .G
	case SDL.K_H: return .H
	case SDL.K_I: return .I
	case SDL.K_J: return .J
	case SDL.K_K: return .K
	case SDL.K_L: return .L
	case SDL.K_M: return .M
	case SDL.K_N: return .N
	case SDL.K_O: return .O
	case SDL.K_P: return .P
	case SDL.K_Q: return .Q
	case SDL.K_R: return .R
	case SDL.K_S: return .S
	case SDL.K_T: return .T
	case SDL.K_U: return .U
	case SDL.K_V: return .V
	case SDL.K_W: return .W
	case SDL.K_X: return .X
	case SDL.K_Y: return .Y
	case SDL.K_Z: return .Z
	case SDL.K_SPACE: return .Space
	}
	return .Unknown
}

preview_usage :: proc() {
	fmt.println("Mercurius native UI")
	fmt.println("Usage: mercurius [--frames N] [--screenshot FILE.ppm] [--module NAME] [--load-save FILE] [--save-root DIR] [--version]")
}

// Convert window mouse coordinates (logical points) to framebuffer logical
// coordinates using pixel size / DPI scale and letterbox fit.
window_mouse_to_canvas :: proc(
	window: ^SDL.Window,
	fb_w, fb_h: int,
	x, y: f32,
) -> (cx, cy: int, ok: bool) {
	ww, wh: c.int = 0, 0
	pw, ph: c.int = 0, 0
	_ = SDL.GetWindowSize(window, &ww, &wh)
	_ = SDL.GetWindowSizeInPixels(window, &pw, &ph)
	if ww <= 0 || wh <= 0 || pw <= 0 || ph <= 0 {
		// Fallback: assume 1:1 pixels.
		return ui.ui_window_to_canvas(int(x), int(y), fb_w, fb_h, fb_w, fb_h)
	}
	px := int(x * f32(pw) / f32(ww))
	py := int(y * f32(ph) / f32(wh))
	return ui.ui_window_to_canvas(px, py, int(pw), int(ph), fb_w, fb_h)
}

preview_sounds_root :: proc(lib_root: string) -> string {
	env := os.get_env("XCONQSOUNDS", context.temp_allocator)
	if len(env) > 0 { return env }
	// Relative to the library directory when running from a staged layout.
	if len(lib_root) > 0 {
		parent := lib_root
		slash := strings.last_index_byte(parent, '/')
		if slash > 0 { parent = parent[:slash] }
		candidate := fmt.tprintf("%s/sounds", parent)
		if os.exists(candidate) { return candidate }
	}
	return "sounds"
}

preview_audio_samples :: proc(name: string, volume: int, out: ^[8192]i16) -> int {
	freq := f32(520)
	dur := f32(0.08)
	noise := false
	switch name {
	case "boom":
		freq = 70; dur = 0.30; noise = true
	case "laser":
		freq = 1100; dur = 0.16
	case "bonk-metallic":
		freq = 2400; dur = 0.09
	case "chirr":
		freq = 1350; dur = 0.12
	case "pop":
		freq = 620; dur = 0.055
	case "pop-2":
		freq = 460; dur = 0.06
	case:
		freq = 520; dur = 0.08
	}
	n := clamp(int(f32(22050) * dur), 64, len(out^))
	amp := f32(clamp(volume, 0, 100)) / 100.0 * 7000.0
	phase: f32 = 0
	for i := 0; i < n; i += 1 {
		frac := f32(i) / f32(n)
		env := (1.0 - frac) * (1.0 - frac)
		t := f32(i) / f32(22050)
		f := freq
		if name == "laser" { f = freq * (1.0 - frac * 0.82) }
		else if name == "chirr" { f = 900 + 500 * f32((i / 90) % 2) }
		phase += 2.0 * math.PI * f / f32(22050)
		v := math.sin(phase)
		if noise {
			h := u32(i * 1103515245 + 12345)
			v = (f32(h & 0xffff) / 32767.5 - 1.0) * 0.7 + math.sin(phase) * 0.3
		}
		out[i] = i16(clamp(v * env * amp, -32000.0, 32000.0))
	}
	return n
}

main :: proc() {
	lib_root := os.get_env("XCONQLIB", context.temp_allocator)
	if len(lib_root) == 0 { lib_root = "lib" }
	app, aerr := ui.ui_app_new(lib_root, ".")
	if aerr != "" {
		fmt.eprintf("UI init failed: %s\n", aerr)
		os.exit(1)
	}
	defer ui.ui_app_destroy(&app)

	smoke_frames := 0
	screenshot := ""
	module := ""
	load_save := ""
	save_root_set := false

	for i := 1; i < len(os.args); i += 1 {
		arg := os.args[i]
		switch arg {
		case "--frames":
			if i + 1 >= len(os.args) { fmt.eprintln("missing --frames value"); os.exit(2) }
			i += 1
			value, ok := strconv.parse_int(os.args[i])
			if !ok || value < 1 { fmt.eprintf("bad --frames value: %s\n", os.args[i]); os.exit(2) }
			smoke_frames = value
		case "--screenshot":
			if i + 1 >= len(os.args) { fmt.eprintln("missing --screenshot value"); os.exit(2) }
			i += 1
			screenshot = os.args[i]
		case "--module":
			if i + 1 >= len(os.args) { fmt.eprintln("missing --module value"); os.exit(2) }
			i += 1
			module = os.args[i]
		case "--load-save":
			if i + 1 >= len(os.args) { fmt.eprintln("missing --load-save value"); os.exit(2) }
			i += 1
			load_save = os.args[i]
		case "--save-root":
			if i + 1 >= len(os.args) { fmt.eprintln("missing --save-root value"); os.exit(2) }
			i += 1
			if len(app.save_root) > 0 { delete(app.save_root) }
			app.save_root = strings.clone(os.args[i])
			save_root_set = true
		case "--version":
			fmt.println("Mercurius native UI")
			os.exit(0)
		case "--help", "-h":
			preview_usage()
			os.exit(0)
		case:
			fmt.eprintf("unknown option: %s\n", arg)
			preview_usage()
			os.exit(2)
		}
	}
	_ = save_root_set
	if smoke_frames == 0 {
		ui.app_set_incremental_turns(&app, true)
		app.net.poll_enabled = true
	}
	if len(module) > 0 {
		err := ui.setup_select(&app.setup, module)
		if err == "" {
			ui.app_reload_preview(&app)
			_ = ui.app_start_game(&app, 12345)
		} else {
			fmt.eprintf("module select failed: %s\n", err)
		}
	}
	if len(load_save) > 0 {
		_ = ui.app_load_game_file(&app, load_save)
	}

	if !SDL.Init(SDL.INIT_VIDEO) {
		fmt.eprintf("SDL_Init failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.Quit()
	audio_stream: ^SDL.AudioStream = nil
	audio_seq: u64 = 0
	last_cursor_kind: ui.UI_Cursor_Kind = .Default
	cursors: [14]^SDL.Cursor
	pan_dirs := [8][2]f32{{0, -1}, {1, -1}, {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}, {-1, -1}}
	for i in 0 ..< len(cursors) {
		if i >= 6 {
			cur := preview_make_pan_cursor(pan_dirs[i - 6][0], pan_dirs[i - 6][1])
			if cur != nil {
				cursors[i] = cur
			} else {
				fallback: SDL.SystemCursor = .MOVE
				switch i {
				case 6, 10: fallback = .NS_RESIZE
				case 7, 11: fallback = .NWSE_RESIZE
				case 8, 12: fallback = .EW_RESIZE
				case 9, 13: fallback = .NESW_RESIZE
				}
				cursors[i] = SDL.CreateSystemCursor(fallback)
			}
			continue
		}
		sys: SDL.SystemCursor = .DEFAULT
		switch i {
		case 1: sys = .TEXT
		case 2: sys = .MOVE
		case 3: sys = .CROSSHAIR
		case 4: sys = .POINTER
		case 5: sys = .WAIT
		}
		cursors[i] = SDL.CreateSystemCursor(sys)
	}
	defer {
		for cur in cursors { if cur != nil { SDL.DestroyCursor(cur) } }
	}
	if smoke_frames == 0 && app.pref_audio_enabled {
		if SDL.InitSubSystem(SDL.INIT_AUDIO) {
			spec := SDL.AudioSpec{format = .S16, channels = 1, freq = 22050}
			audio_stream = SDL.OpenAudioDeviceStream(SDL.AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, nil, nil)
			if audio_stream != nil { _ = SDL.ResumeAudioStreamDevice(audio_stream) }
		}
	}
	defer { if audio_stream != nil { SDL.DestroyAudioStream(audio_stream) } }

	scale := clamp(app.pref_window_scale, 100, 200)
	win_w := CANVAS_WIDTH * scale / 100
	win_h := CANVAS_HEIGHT * scale / 100
	window := SDL.CreateWindow(
		cstring("Mercurius - Xconq"),
		c.int(win_w),
		c.int(win_h),
		SDL.WINDOW_RESIZABLE | SDL.WINDOW_HIGH_PIXEL_DENSITY,
	)
	if window == nil {
		fmt.eprintf("SDL_CreateWindow failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.DestroyWindow(window)

	// Let SDL choose an available renderer: GPU/OpenGL on Wayland (which has
	// no native software window framebuffer), software on dummy/X11 fallback.
	renderer := SDL.CreateRenderer(window, nil)
	if renderer == nil {
		renderer = SDL.CreateRenderer(window, cstring(SDL.SOFTWARE_RENDERER))
	}
	if renderer == nil {
		fmt.eprintf("SDL_CreateRenderer failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.DestroyRenderer(renderer)

	texture := SDL.CreateTexture(renderer, .RGBA32, .STREAMING, CANVAS_WIDTH, CANVAS_HEIGHT)
	if texture == nil {
		fmt.eprintf("SDL_CreateTexture failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.DestroyTexture(texture)
	// Keep the classic CPU framebuffer crisp when DPI/window scaling is
	// fractional. PIXELART uses linear filtering internally on some SDL
	// backends, which smears the original palette colors; force strict
	// nearest-neighbour sampling so map tiles and bitmap text stay sharp.
	_ = SDL.SetTextureScaleMode(texture, .NEAREST)

	fb, ferr := ui.framebuffer_create(CANVAS_WIDTH, CANVAS_HEIGHT)
	if ferr != "" {
		fmt.eprintf("framebuffer_create failed: %s\n", ferr)
		os.exit(1)
	}
	defer ui.framebuffer_destroy(&fb)

	_ = SDL.StartTextInput(window)
	defer { _ = SDL.StopTextInput(window) }

	quit := false
	failed := false
	clicks := 0
	preview_keys := 0
	preview_texts := 0
	screenshot_written := false
	last_clipboard_seq: u64 = 0
	anim_tick := 0
	for !quit {
		ui.app_tick_turn(&app)
		if app.clipboard_seq != last_clipboard_seq {
			last_clipboard_seq = app.clipboard_seq
			if len(app.clipboard_text) > 0 {
				buf := make([]u8, len(app.clipboard_text) + 1)
				defer delete(buf)
				for i := 0; i < len(app.clipboard_text); i += 1 { buf[i] = app.clipboard_text[i] }
				buf[len(app.clipboard_text)] = 0
				_ = SDL.SetClipboardText(cstring(raw_data(buf)))
			}
		}
		if app.screen == .Game && app.game.selected_unit > 0 {
			anim_tick += 1
			if anim_tick >= 6 {
				anim_tick = 0
				app.marquee_phase += 1
				app.dirty = true
			}
		} else {
			anim_tick = 0
		}
		ck := ui.ui_app_cursor_kind(&app)
		if ck != last_cursor_kind {
			last_cursor_kind = ck
			idx := int(ck)
			if idx >= 0 && idx < len(cursors) && cursors[idx] != nil {
				_ = SDL.SetCursor(cursors[idx])
			}
		}
		if audio_stream != nil && app.audio_cue_seq != audio_seq {
			audio_seq = app.audio_cue_seq
			if app.pref_audio_enabled && app.pref_volume > 0 && len(app.audio_cue) > 0 {
				sounds_root := preview_sounds_root(lib_root)
				if clip, ok := ui.audio_load_cue(sounds_root, app.audio_cue, app.pref_volume); ok {
					defer delete(clip)
					if len(clip) > 0 {
						_ = SDL.PutAudioStreamData(audio_stream, &clip[0], c.int(len(clip) * 2))
					}
				} else {
					samples: [8192]i16
					n := preview_audio_samples(app.audio_cue, app.pref_volume, &samples)
					_ = SDL.PutAudioStreamData(audio_stream, &samples[0], c.int(n * 2))
				}
			}
		}
		event: SDL.Event
		for SDL.PollEvent(&event) {
			#partial switch event.type {
			case .QUIT:
				quit = true
			case .KEY_DOWN:
				preview_keys += 1
				key := map_sdl_key(event.key.key)
				mod := transmute(u16)event.key.mod
				ctrl := (mod & transmute(u16)SDL.KMOD_CTRL) != 0
				shift := (mod & transmute(u16)SDL.KMOD_SHIFT) != 0
				alt := (mod & transmute(u16)SDL.KMOD_ALT) != 0
				if ctrl && event.key.key == SDL.K_V {
					ptr := SDL.GetClipboardText()
					if ptr != nil {
						clip := cstring_to_string(cstring(ptr))
						SDL.free(rawptr(ptr))
						_ = ui.app_handle_event(&app, ui.ui_event_text(clip))
						preview_texts += 1
					}
					continue
				}
				ev := ui.ui_event_key_down(key, ctrl, shift, alt)
				ev.repeat = event.key.repeat
				_ = ui.app_handle_event(&app, ev)
				if app.quit_requested { quit = true }
			case .MOUSE_MOTION:
				cx, cy, ok := window_mouse_to_canvas(window, fb.width, fb.height, event.motion.x, event.motion.y)
				if ok {
					_ = ui.app_handle_event(&app, ui.Event{kind = .Mouse_Move, x = cx, y = cy})
				} else {
					_ = ui.app_handle_event(&app, ui.Event{kind = .Mouse_Leave, x = -10000, y = -10000})
				}
			case .MOUSE_BUTTON_DOWN:
				clicks += 1
				cx, cy, ok := window_mouse_to_canvas(window, fb.width, fb.height, event.button.x, event.button.y)
				if ok {
					_ = ui.app_handle_event(&app, ui.Event{kind = .Mouse_Down, x = cx, y = cy,
						button = u8(event.button.button), clicks = u8(event.button.clicks)})
				}
				if app.quit_requested { quit = true }
			case .MOUSE_BUTTON_UP:
				cx, cy, ok := window_mouse_to_canvas(window, fb.width, fb.height, event.button.x, event.button.y)
				if ok {
					_ = ui.app_handle_event(&app, ui.Event{kind = .Mouse_Up, x = cx, y = cy, button = u8(event.button.button)})
				} else {
					_ = ui.app_handle_event(&app, ui.Event{kind = .Mouse_Up, x = -10000, y = -10000})
				}
			case .MOUSE_WHEEL:
				// Use accumulated integer wheel ticks when available; fallback to sign.
				ticks := int(event.wheel.integer_y)
				if ticks == 0 {
					if event.wheel.y > 0 { ticks = 1 } else if event.wheel.y < 0 { ticks = -1 }
				}
				cx, cy, ok := window_mouse_to_canvas(window, fb.width, fb.height, event.wheel.mouse_x, event.wheel.mouse_y)
				if !ok { cx = fb.width / 2; cy = fb.height / 2 }
				_ = ui.app_handle_event(&app, ui.ui_event_wheel(cx, cy, ticks))
			case .WINDOW_PIXEL_SIZE_CHANGED, .WINDOW_RESIZED,
			     .WINDOW_DISPLAY_SCALE_CHANGED, .WINDOW_DISPLAY_CHANGED:
				_ = ui.app_handle_event(&app, ui.Event{kind = .Dpi_Changed})
			case .WINDOW_FOCUS_GAINED, .WINDOW_FOCUS_LOST:
				_ = ui.app_handle_event(&app, ui.Event{kind = .Focus})
			case .WINDOW_MOUSE_LEAVE:
				_ = ui.app_handle_event(&app, ui.Event{kind = .Mouse_Leave, x = -10000, y = -10000})
			case .TEXT_INPUT:
				txt := cstring_to_string(event.text.text)
				preview_texts += 1
				if len(txt) > 0 {
					_ = ui.app_handle_event(&app, ui.ui_event_text(txt))
				}
			case .TEXT_EDITING:
				// Composition text is committed by SDL via TEXT_INPUT; retain a
				// deterministic event counter so IME paths are smoke-testable.
				preview_texts += 1
			case .TEXT_EDITING_CANDIDATES:
				// IME candidate updates are handled by the platform input method.
			}
		}

		if app.dirty || smoke_frames > 0 {
			ui.ui_app_draw(&app, &fb)
			if screenshot != "" && !screenshot_written {
				if serr := ui.framebuffer_write_ppm(&fb, screenshot); serr != "" {
					fmt.eprintf("screenshot failed: %s\n", serr)
					screenshot = ""
				}
				screenshot_written = true
			}
			if !SDL.UpdateTexture(texture, nil, raw_data(fb.pixels), c.int(fb.width * 4)) {
				fmt.eprintf("SDL_UpdateTexture failed: %s\n", sdl_error())
				failed = true
				break
			}
			_ = SDL.SetRenderDrawColor(renderer, 8, 10, 14, 255)
			_ = SDL.RenderClear(renderer)
			pw, ph: c.int = 0, 0
			_ = SDL.GetWindowSizeInPixels(window, &pw, &ph)
			fit := ui.ui_fit_rect(int(pw), int(ph), fb.width, fb.height)
			dst := SDL.FRect{x = f32(fit.x), y = f32(fit.y), w = f32(fit.w), h = f32(fit.h)}
			if !SDL.RenderTexture(renderer, texture, nil, &dst) {
				fmt.eprintf("SDL_RenderTexture failed: %s\n", sdl_error())
				failed = true
				break
			}
			if !SDL.RenderPresent(renderer) {
				fmt.eprintf("SDL_RenderPresent failed: %s\n", sdl_error())
				failed = true
				break
			}
			if smoke_frames > 0 && app.render_frames >= smoke_frames {
				quit = true
			}
		}
		if app.quit_requested { quit = true }
		SDL.Delay(16)
	}

	if failed { os.exit(1) }
	ww, wh: c.int = 0, 0
	_ = SDL.GetWindowSizeInPixels(window, &ww, &wh)
	fmt.printf(
		"Mercurius preview OK frames=%d window=%dx%d details=%v keys=%d clicks=%d text_events=%d screen=%s\n",
		app.render_frames, ww, wh, app.dialog != .None, preview_keys, clicks, preview_texts,
		app.screen == .Game ? "game" : "setup",
	)
}
