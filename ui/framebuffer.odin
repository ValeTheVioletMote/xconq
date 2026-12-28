package ui

import "core:fmt"
import "core:os"

// CPU-side RGBA framebuffer. The map and chrome are rendered here first so
// headless tests and weak machines do not need a GPU/OpenGL stack. A platform
// backend only presents this buffer and forwards input events.
Framebuffer :: struct {
	width:  int,
	height: int,
	pixels: []u8,
}

framebuffer_create :: proc(width, height: int) -> (fb: Framebuffer, err: string) {
	if width <= 0 || height <= 0 {
		return {}, "framebuffer dimensions must be positive"
	}
	if width > 16384 || height > 16384 {
		return {}, "framebuffer dimensions exceed 16384"
	}
	pixels := make([]u8, width * height * 4)
	return Framebuffer{width = width, height = height, pixels = pixels}, ""
}

framebuffer_destroy :: proc(fb: ^Framebuffer) {
	delete(fb.pixels)
	fb.pixels = nil
	fb.width = 0
	fb.height = 0
}

framebuffer_clear :: proc(fb: ^Framebuffer, r, g, b, a: u8) {
	for i := 0; i < len(fb.pixels); i += 4 {
		fb.pixels[i + 0] = r
		fb.pixels[i + 1] = g
		fb.pixels[i + 2] = b
		fb.pixels[i + 3] = a
	}
}

framebuffer_set_pixel :: proc(fb: ^Framebuffer, x, y: int, r, g, b, a: u8) -> bool {
	if x < 0 || y < 0 || x >= fb.width || y >= fb.height {
		return false
	}
	i := (y * fb.width + x) * 4
	fb.pixels[i + 0] = r
	fb.pixels[i + 1] = g
	fb.pixels[i + 2] = b
	fb.pixels[i + 3] = a
	return true
}

framebuffer_fill_rect :: proc(fb: ^Framebuffer, x, y, w, h: int, r, g, b, a: u8) {
	x0 := max(x, 0)
	y0 := max(y, 0)
	x1 := min(x + w, fb.width)
	y1 := min(y + h, fb.height)
	for yy := y0; yy < y1; yy += 1 {
		for xx := x0; xx < x1; xx += 1 {
			framebuffer_set_pixel(fb, xx, yy, r, g, b, a)
		}
	}
}

// PPM output is a dependency-free headless golden-image format for early UI
// tests. PNG/GIF asset output will use the proper image pipeline in M15.
framebuffer_write_ppm :: proc(fb: ^Framebuffer, path: string) -> string {
	if fb.width <= 0 || fb.height <= 0 {
		return "invalid framebuffer"
	}
	header := fmt.tprintf("P6\n%d %d\n255\n", fb.width, fb.height)
	total := len(header) + fb.width * fb.height * 3
	out := make([]u8, total)
	copy(out, transmute([]u8)header)
	dst := len(header)
	for i := 0; i < len(fb.pixels); i += 4 {
		out[dst + 0] = fb.pixels[i + 0]
		out[dst + 1] = fb.pixels[i + 1]
		out[dst + 2] = fb.pixels[i + 2]
		dst += 3
	}
	err := os.write_entire_file(path, out)
	delete(out)
	if err != nil {
		return fmt.tprintf("cannot write %s: %s", path, os.error_string(err))
	}
	return ""
}
