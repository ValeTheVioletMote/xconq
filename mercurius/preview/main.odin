package main

import "core:c"
import "core:fmt"
import "core:os"
import "core:strconv"

import "mercurius:engine"
import "mercurius:ui"
import SDL "vendor:sdl3"

// Mercurius progress preview. This is the launchable AppImage UI for the
// current milestone: a CPU-rendered software framebuffer presented through the
// cross-platform SDL3 platform layer. Game/map rendering and playable rules
// arrive with later milestones.

CANVAS_WIDTH  :: 960
CANVAS_HEIGHT :: 600

preview_state :: struct {
	details:         bool,
	dirty:           bool,
	keys:            int,
	clicks:          int,
	text_events:     int,
	rendered_frames: int,
	smoke_frames:    int,
	screenshot:      string,
}

sdl_error :: proc() -> string {
	err := SDL.GetError()
	if err == nil {
		return "unknown SDL error"
	}
	return string(err)
}

draw_panel :: proc(fb: ^ui.Framebuffer, x, y, w, h: int) {
	ui.framebuffer_fill_rect(fb, x, y, w, h, 145, 154, 170, 255)
	ui.framebuffer_fill_rect(fb, x + 2, y + 2, w - 4, h - 4, 24, 31, 44, 255)
}

draw_dashboard :: proc(fb: ^ui.Framebuffer, state: ^preview_state) {
	// Classic dark blue-grey palette, with warm amber/classic accents.
	ui.framebuffer_clear(fb, 18, 24, 36, 255)

	// Header.
	ui.framebuffer_fill_rect(fb, 0, 0, CANVAS_WIDTH, 92, 39, 52, 76, 255)
	ui.framebuffer_fill_rect(fb, 0, 90, CANVAS_WIDTH, 2, 220, 169, 74, 255)
	ui.draw_text(fb, 36, 19, "MERCURIUS", 236, 241, 248, 255, 5.0)
	ui.draw_text(fb, 300, 26, "ODIN MIGRATION PREVIEW", 220, 169, 74, 255, 2.0)
	ui.draw_text(fb, 300, 52, engine.version_string(), 160, 174, 194, 255, 1.5)
	ui.draw_text(fb, 780, 28, "F1 DETAILS", 180, 196, 218, 255, 1.5)

	if !state.details {
		draw_panel(fb, 36, 118, 888, 370)
		ui.draw_text(fb, 58, 132, "VERIFIED PROGRESS", 235, 193, 96, 255, 2.0)
		ui.draw_text(fb, 58, 144, "[DONE] M0  Oracle harness + 808-symbol inventory", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 158, "       deterministic .ftrace traces, canonical events/saves", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 173, "[DONE] M1  Pinned Odin toolchain + SDL3 platform", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 187, "       CPU RGBA framebuffer, software renderer, input hooks", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 202, "[DONE] M2  GDL lexer/parser/model + typed state", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 216, "       336 kernel properties, 321 tables, 174 lib files validated", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 231, "[DONE] M3  Historical initialization parity", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 245, "       Full layers + exact side views parity on 77 modules", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 260, "[DONE] M4  Command/action/task/plan framework", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 274, "       Typed codecs, rejection taxonomy, headless query API", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 289, "[DONE] M5  Movement, occupancy, transport, terrain, ZOC", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 303, "       Oracle-parity movement, hazards, tasks, transport, fog", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 318, "[DONE] M6  Combat and combat actions", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 332, "       Fire/detonate, capture, protection, model-1, combat tasks", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 347, "[DONE] M7  Economy, construction, research, supply", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 361, "       Model-0/1 distribution, consumption, starvation, parity", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 376, "[DONE] M8  Turn lifecycle, world simulation, unit fates", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 390, "       Environment, weather, people, fates, side addition, end", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 405, "[DONE] M9  Plans, doctrines, events, scorekeepers, victory", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 419, "       Standing orders, doctrines, notices, scorekeepers", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 434, "[DONE] M10 Per-side visibility, fog, view projection", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 448, "       See-chance/LOS/night/people/overwatch + fog canaries", 170, 184, 204, 255, 1.5)
		ui.draw_text(fb, 58, 463, "[DONE] M11 Historical AI/mplayer parity and controls", 108, 214, 142, 255, 2.0)
		ui.draw_text(fb, 58, 477, "       Seeded AI full-state parity, fog/controls/resign/budgets", 170, 184, 204, 255, 1.5)

		draw_panel(fb, 36, 496, 888, 60)
		ui.draw_text(fb, 58, 504, "CROSS-PLATFORM GUARDRAIL", 235, 193, 96, 255, 2.0)
		ui.draw_text(fb, 58, 522, "Core and UI use portable Odin core APIs + SDL3; no Linux-only APIs.", 200, 212, 228, 255, 1.5)
		ui.draw_text(fb, 58, 538, "Windows packaging is deferred, but the code keeps Windows as a target.", 200, 212, 228, 255, 1.5)
	} else {
		draw_panel(fb, 36, 118, 888, 420)
		ui.draw_text(fb, 58, 138, "VERIFICATION DETAILS", 235, 193, 96, 255, 2.0)
		lines := []string{
			"Oracle: untouched skelconq in out/mercurius/oracle/build",
			"Checks: init golden, duel/combat trace determinism, .xcq fields",
			"Inventory: 24 actions, 17 tasks, 6 plans, 321 tables, 336 props",
			"Toolchain: Odin dev-2026-12 pinned by SHA-256",
			"GDL: byte parser, nested comments, dice/fixed numbers, malformed diagnostics",
			"Model: 174 lib modules resolve/model cleanly; generated .def tables checked",
			"State/views: typed layers, ordered unit views, history, deterministic roundtrip",
			"M4: 104 commands / 24 actions / 17 tasks / 6 plans classified + codecs",
			"M5: oracle-parity movement, transport, ZOC, hazards, tasks, fog replay",
			"M6: combat, fire/detonation, protection, capture, model-1, tasks",
			"M7: economy/production/construction/research/supply, full-state parity",
			"M8: turn lifecycle, environment, people, fates, side addition",
			"M9: plans/standing orders, doctrines, notices, scorekeepers, setup",
			"Platform: SDL3 software renderer verified on dummy video + Xvfb X11",
			"UI: CPU RGBA framebuffer (960x600) letterboxed to resizable window",
			"Deferred: Windows package smoke, real-desktop IME/DPI sign-off",
			"M10: visibility matrix, LOS/night/people/overwatch, side projection",
			"Fog canaries: hidden enemy/world/material/weather/event isolation",
			"M11: mplayer AI parity, state serialization, fog/defense/resign controls",
			"AI budgets: bounded search, role failover reserve, turn/action caps",
			"Next: M12 persistence, replay, and historical save compatibility",
		}
		y := 156
		for line in lines {
			ui.draw_text(fb, 58, y, line, 208, 217, 230, 255, 1.5)
			y += 17
		}
		ui.draw_text(fb, 58, 508, "F1 / click: return to dashboard", 170, 184, 204, 255, 1.5)
	}

	// Footer.
	ui.framebuffer_fill_rect(fb, 0, 566, CANVAS_WIDTH, 34, 27, 35, 49, 255)
	ui.draw_text(fb, 36, 574, "Esc or close window: quit   |   F1: toggle details   |   M0-M11 preview build", 170, 184, 204, 255, 1.5)
}

fit_destination :: proc(fb: ^ui.Framebuffer, window_w, window_h: c.int) -> SDL.FRect {
	if window_w <= 0 || window_h <= 0 {
		return SDL.FRect{x = 0, y = 0, w = f32(fb.width), h = f32(fb.height)}
	}
	scale_x := f32(window_w) / f32(fb.width)
	scale_y := f32(window_h) / f32(fb.height)
	scale := min(scale_x, scale_y)
	w := f32(fb.width) * scale
	h := f32(fb.height) * scale
	return SDL.FRect{
		x = (f32(window_w) - w) * 0.5,
		y = (f32(window_h) - h) * 0.5,
		w = w,
		h = h,
	}
}

usage :: proc() {
	fmt.println("Mercurius progress preview")
	fmt.println("Usage: mercurius [--frames N] [--screenshot FILE.ppm] [--version]")
}

main :: proc() {
	state := preview_state{dirty = true}

	for i := 1; i < len(os.args); i += 1 {
		arg := os.args[i]
		switch arg {
		case "--frames":
			if i + 1 >= len(os.args) {
				fmt.eprintln("missing value for --frames")
				os.exit(2)
			}
			i += 1
			value, ok := strconv.parse_int(os.args[i])
			if !ok || value < 1 {
				fmt.eprintf("bad --frames value: %s\n", os.args[i])
				os.exit(2)
			}
			state.smoke_frames = value
		case "--screenshot":
			if i + 1 >= len(os.args) {
				fmt.eprintln("missing value for --screenshot")
				os.exit(2)
			}
			i += 1
			state.screenshot = os.args[i]
		case "--version":
			fmt.println(engine.version_string())
			os.exit(0)
		case "--help", "-h":
			usage()
			os.exit(0)
		case:
			fmt.eprintf("unknown option: %s\n", arg)
			usage()
			os.exit(2)
		}
	}

	if !SDL.Init(SDL.INIT_VIDEO) {
		fmt.eprintf("SDL_Init failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.Quit()

	window := SDL.CreateWindow(
		cstring("Mercurius - M11 preview"),
		CANVAS_WIDTH,
		CANVAS_HEIGHT,
		SDL.WINDOW_RESIZABLE,
	)
	if window == nil {
		fmt.eprintf("SDL_CreateWindow failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.DestroyWindow(window)

	renderer := SDL.CreateRenderer(window, cstring(SDL.SOFTWARE_RENDERER))
	if renderer == nil {
		fmt.eprintf("SDL_CreateRenderer(software) failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.DestroyRenderer(renderer)

	texture := SDL.CreateTexture(
		renderer,
		.RGBA32,
		.STREAMING,
		CANVAS_WIDTH,
		CANVAS_HEIGHT,
	)
	if texture == nil {
		fmt.eprintf("SDL_CreateTexture failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.DestroyTexture(texture)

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
	for !quit {
		event: SDL.Event
		for SDL.PollEvent(&event) {
			#partial switch event.type {
			case .QUIT:
				quit = true
			case .KEY_DOWN:
				state.keys += 1
				if event.key.key == SDL.K_ESCAPE {
					quit = true
				} else if event.key.key == SDL.K_F1 {
					state.details = !state.details
					state.dirty = true
				}
			case .MOUSE_BUTTON_DOWN:
				state.clicks += 1
				state.details = !state.details
				state.dirty = true
			case .WINDOW_PIXEL_SIZE_CHANGED, .WINDOW_RESIZED:
				state.dirty = true
			case .TEXT_INPUT:
				state.text_events += 1
			}
		}

		if state.dirty || state.smoke_frames > 0 {
			draw_dashboard(&fb, &state)
			if state.screenshot != "" && state.rendered_frames == 0 {
				if serr := ui.framebuffer_write_ppm(&fb, state.screenshot); serr != "" {
					fmt.eprintf("screenshot failed: %s\n", serr)
					state.screenshot = ""
				}
			}
			if !SDL.UpdateTexture(
				texture,
				nil,
				raw_data(fb.pixels),
				c.int(fb.width * 4),
			) {
				fmt.eprintf("SDL_UpdateTexture failed: %s\n", sdl_error())
				failed = true
				break
			}
			_ = SDL.SetRenderDrawColor(renderer, 8, 10, 14, 255)
			_ = SDL.RenderClear(renderer)
			w, h: c.int
			_ = SDL.GetWindowSizeInPixels(window, &w, &h)
			dst := fit_destination(&fb, w, h)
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
			state.rendered_frames += 1
			state.dirty = false
			if state.smoke_frames > 0 && state.rendered_frames >= state.smoke_frames {
				quit = true
			}
		}
		SDL.Delay(16)
	}

	if failed {
		os.exit(1)
	}
	w, h: c.int
	_ = SDL.GetWindowSizeInPixels(window, &w, &h)
	fmt.printf(
		"Mercurius preview OK frames=%d window=%dx%d details=%v keys=%d clicks=%d text_events=%d\n",
		state.rendered_frames, w, h, state.details, state.keys, state.clicks, state.text_events,
	)
}
