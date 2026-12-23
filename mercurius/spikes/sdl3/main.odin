package main

import "core:c"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "mercurius:ui"
import SDL "vendor:sdl3"

// M1 platform spike: prove the pinned Odin/SDL3 toolchain, software renderer,
// CPU framebuffer upload, window/input events, clipboard, text-input hook, and
// clean teardown. This is intentionally not the game UI; it de-risks the
// platform layer before engine rules depend on it.

sdl_error :: proc() -> string {
	err := SDL.GetError()
	if err == nil {
		return "unknown SDL error"
	}
	return string(err)
}

main :: proc() {
	frames := 2
	for i := 1; i < len(os.args); i += 1 {
		if os.args[i] == "--frames" && i + 1 < len(os.args) {
			value, ok := strconv.parse_int(os.args[i + 1])
			if !ok || value < 1 {
				fmt.eprintf("bad --frames value: %s\n", os.args[i + 1])
				os.exit(2)
			}
			frames = value
			i += 1
		} else {
			fmt.eprintf("unknown option: %s\n", os.args[i])
			os.exit(2)
		}
	}

	if !SDL.Init(SDL.INIT_VIDEO) {
		fmt.eprintf("SDL_Init failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.Quit()

	window := SDL.CreateWindow(cstring("Mercurius SDL3 spike"), 320, 240, SDL.WINDOW_RESIZABLE)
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

	width: c.int = 320
	height: c.int = 240
	texture := SDL.CreateTexture(renderer, .RGBA32, .STREAMING, width, height)
	if texture == nil {
		fmt.eprintf("SDL_CreateTexture failed: %s\n", sdl_error())
		os.exit(1)
	}
	defer SDL.DestroyTexture(texture)

	fb, ferr := ui.framebuffer_create(int(width), int(height))
	if ferr != "" {
		fmt.eprintf("framebuffer_create failed: %s\n", ferr)
		os.exit(1)
	}
	defer ui.framebuffer_destroy(&fb)

	text_input := SDL.StartTextInput(window)
	clipboard_ok := SDL.SetClipboardText(cstring("mercurius-clipboard-spike"))
	clipboard_text := ""
	if clipboard_ok {
		ptr := SDL.GetClipboardText()
		if ptr != nil {
			n := 0
			for ptr[n] != 0 {
				n += 1
			}
			clipboard_text = strings.clone(string(ptr[:n]))
			SDL.free(rawptr(ptr))
		}
	}

	keys := 0
	clicks := 0
	text_events := 0
	quit := false
	present_failed := false

	for frame := 0; frame < frames && !quit; frame += 1 {
		// Simple moving pattern proves the CPU framebuffer reaches the window.
		ui.framebuffer_clear(&fb, 16, 24, 32, 255)
		ui.framebuffer_fill_rect(&fb, 20 + frame * 8, 40, 64, 64, 220, 120, 40, 255)
		ui.framebuffer_fill_rect(&fb, 100, 100 + frame * 4, 80, 40, 60, 180, 220, 255)

		if !SDL.UpdateTexture(
			texture,
			nil,
			raw_data(fb.pixels),
			c.int(fb.width * 4),
		) {
			fmt.eprintf("SDL_UpdateTexture failed: %s\n", sdl_error())
			present_failed = true
			break
		}
		_ = SDL.SetRenderDrawColor(renderer, 0, 0, 0, 255)
		_ = SDL.RenderClear(renderer)
		if !SDL.RenderTexture(renderer, texture, nil, nil) {
			fmt.eprintf("SDL_RenderTexture failed: %s\n", sdl_error())
			present_failed = true
			break
		}
		if !SDL.RenderPresent(renderer) {
			fmt.eprintf("SDL_RenderPresent failed: %s\n", sdl_error())
			present_failed = true
			break
		}

		event: SDL.Event
		for SDL.PollEvent(&event) {
			#partial switch event.type {
			case .QUIT:
				quit = true
			case .KEY_DOWN:
				keys += 1
			case .MOUSE_BUTTON_DOWN:
				clicks += 1
			case .TEXT_INPUT:
				text_events += 1
			case:
				// Other SDL events are intentionally ignored in the spike.
			}
		}
		SDL.Delay(16)
	}

	_ = SDL.StopTextInput(window)

	w, h: c.int
	size_ok := SDL.GetWindowSizeInPixels(window, &w, &h)
	if present_failed {
		os.exit(1)
	}
	_ = text_input
	fmt.printf(
		"SDL3 spike OK frames=%d renderer=software window=%dx%d size_ok=%v keys=%d clicks=%d text_events=%d clipboard_ok=%v clipboard=%s\n",
		frames, w, h, size_ok, keys, clicks, text_events, clipboard_ok, clipboard_text,
	)
	delete(clipboard_text)
}
