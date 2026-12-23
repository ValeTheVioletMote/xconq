package ui

import "core:os"
import "core:testing"

@(test)
framebuffer_bounds_and_ppm :: proc(t: ^testing.T) {
	fb, err := framebuffer_create(4, 3)
	testing.expect_value(t, err, "")
	if err != "" {
		return
	}
	defer framebuffer_destroy(&fb)

	framebuffer_clear(&fb, 10, 20, 30, 255)
	testing.expect(t, framebuffer_set_pixel(&fb, 2, 1, 200, 100, 50, 255))
	testing.expect(t, !framebuffer_set_pixel(&fb, -1, 0, 255, 0, 0, 255))
	testing.expect(t, !framebuffer_set_pixel(&fb, 4, 0, 255, 0, 0, 255))
	testing.expect_value(t, len(fb.pixels), 4 * 3 * 4)
	testing.expect_value(t, fb.pixels[(1 * 4 + 2) * 4], u8(200))

	path := "out/mercurius/tmp/framebuffer_test.ppm"
	_ = os.make_directory_all("out/mercurius/tmp")
	terr := framebuffer_write_ppm(&fb, path)
	testing.expect_value(t, terr, "")
	data, rerr := os.read_entire_file(path, context.allocator)
	defer delete(data)
	testing.expect(t, rerr == nil, "ppm should be readable")
	testing.expect(t, len(data) > 10)
	testing.expect(t, data[0] == 'P' && data[1] == '6')
}
