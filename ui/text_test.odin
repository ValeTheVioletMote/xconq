package ui

import "core:testing"

@(test)
draw_text_rasterizes_into_cpu_framebuffer :: proc(t: ^testing.T) {
	fb, err := framebuffer_create(200, 40)
	testing.expect_value(t, err, "")
	if err != "" {
		return
	}
	defer framebuffer_destroy(&fb)
	framebuffer_clear(&fb, 0, 0, 0, 255)
	draw_text(&fb, 8, 8, "M1", 255, 255, 255, 255, 2.0)
	lit := 0
	for i := 0; i < len(fb.pixels); i += 4 {
		if fb.pixels[i] > 0 || fb.pixels[i + 1] > 0 || fb.pixels[i + 2] > 0 {
			lit += 1
		}
	}
	testing.expect(t, lit > 0, "text should mark framebuffer pixels")
}
