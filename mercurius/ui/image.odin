package ui

import "core:fmt"

// CPU RGBA image used by the asset pipeline and map renderer. All image data
// is owned by the decoder/library; callers copy pixels rather than retaining
// raw pointers into GIF/IMF source files.

Image :: struct {
	width:  int,
	height: int,
	pixels: []u8, // RGBA, width*height*4
}

image_destroy :: proc(img: ^Image) {
	delete(img.pixels)
	img^ = {}
}

image_create :: proc(width, height: int, r, g, b, a: u8) -> (img: Image, err: string) {
	if width <= 0 || height <= 0 {
		return {}, "image dimensions must be positive"
	}
	if width > 16384 || height > 16384 || i64(width) * i64(height) > 16 * 1024 * 1024 {
		return {}, "image dimensions exceed bounds"
	}
	px := make([]u8, width * height * 4)
	for i := 0; i < len(px); i += 4 {
		px[i + 0] = r
		px[i + 1] = g
		px[i + 2] = b
		px[i + 3] = a
	}
	return Image{width = width, height = height, pixels = px}, ""
}

image_pixel :: proc(img: ^Image, x, y: int) -> (r, g, b, a: u8, ok: bool) {
	if img == nil || x < 0 || y < 0 || x >= img.width || y >= img.height {
		return 0, 0, 0, 0, false
	}
	i := (y * img.width + x) * 4
	if i + 3 >= len(img.pixels) { return 0, 0, 0, 0, false }
	return img.pixels[i], img.pixels[i + 1], img.pixels[i + 2], img.pixels[i + 3], true
}

// Crop an image to a rectangle, out-of-bounds pixels become transparent.
image_crop :: proc(src: ^Image, x, y, width, height: int) -> (img: Image, err: string) {
	if width <= 0 || height <= 0 {
		return {}, "crop dimensions must be positive"
	}
	if width > 16384 || height > 16384 || i64(width) * i64(height) > 16 * 1024 * 1024 {
		return {}, "crop dimensions exceed bounds"
	}
	px := make([]u8, width * height * 4)
	if src != nil {
		for dy := 0; dy < height; dy += 1 {
			for dx := 0; dx < width; dx += 1 {
				sx := x + dx
				sy := y + dy
				if sx < 0 || sy < 0 || sx >= src.width || sy >= src.height { continue }
				si := (sy * src.width + sx) * 4
				di := (dy * width + dx) * 4
				if si + 3 < len(src.pixels) && di + 3 < len(px) {
					px[di + 0] = src.pixels[si + 0]
					px[di + 1] = src.pixels[si + 1]
					px[di + 2] = src.pixels[si + 2]
					px[di + 3] = src.pixels[si + 3]
				}
			}
		}
	}
	return Image{width = width, height = height, pixels = px}, ""
}

// Trim transparent padding from an image (used by setup flag icons).
image_trim_opaque :: proc(src: ^Image) -> (img: Image, trimmed: bool) {
	if src == nil || src.width <= 0 || src.height <= 0 { return {}, false }
	min_x := src.width; min_y := src.height; max_x := -1; max_y := -1
	for y := 0; y < src.height; y += 1 {
		for x := 0; x < src.width; x += 1 {
			i := (y * src.width + x) * 4
			if i + 3 < len(src.pixels) && src.pixels[i + 3] != 0 {
				if x < min_x { min_x = x }
				if y < min_y { min_y = y }
				if x > max_x { max_x = x }
				if y > max_y { max_y = y }
			}
		}
	}
	if max_x < min_x || max_y < min_y { return {}, false }
	if min_x == 0 && min_y == 0 && max_x == src.width - 1 && max_y == src.height - 1 {
		return {}, false
	}
	cropped, _ := image_crop(src, min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)
	return cropped, true
}

// Nearest-neighbour scaled blit onto a clipping canvas.
canvas_draw_image_scaled :: proc(c: ^Canvas, img: ^Image, dx, dy, dw, dh: int, flip_x := false) {
	if img == nil || img.width <= 0 || img.height <= 0 || dw <= 0 || dh <= 0 { return }
	// Clip destination rectangle against canvas clip; still compute source
	// coordinates for the visible sub-rectangle so scaling stays exact.
	x0 := max(dx, c.clip.x)
	y0 := max(dy, c.clip.y)
	x1 := min(dx + dw, c.clip.x + c.clip.w)
	y1 := min(dy + dh, c.clip.y + c.clip.h)
	if x0 >= x1 || y0 >= y1 { return }
	for oy := y0 - dy; oy < y1 - dy; oy += 1 {
		sy := (i64(oy) * i64(img.height)) / i64(dh)
		for ox := x0 - dx; ox < x1 - dx; ox += 1 {
			uox := ox
			if flip_x { uox = dw - 1 - ox }
			sx := (i64(uox) * i64(img.width)) / i64(dw)
			si := (int(sy) * img.width + int(sx)) * 4
			if si + 3 >= len(img.pixels) { continue }
			a := img.pixels[si + 3]
			if a == 0 { continue }
			canvas_blend_pixel(c, dx + ox, dy + oy, img.pixels[si], img.pixels[si + 1], img.pixels[si + 2], a)
		}
	}
}

canvas_draw_image_scaled_alpha :: proc(c: ^Canvas, img: ^Image, dx, dy, dw, dh: int, alpha_mul: u8 = 255) {
	if img == nil || img.width <= 0 || img.height <= 0 || dw <= 0 || dh <= 0 || alpha_mul == 0 { return }
	x0 := max(dx, c.clip.x)
	y0 := max(dy, c.clip.y)
	x1 := min(dx + dw, c.clip.x + c.clip.w)
	y1 := min(dy + dh, c.clip.y + c.clip.h)
	if x0 >= x1 || y0 >= y1 { return }
	for oy := y0 - dy; oy < y1 - dy; oy += 1 {
		sy := (i64(oy) * i64(img.height)) / i64(dh)
		for ox := x0 - dx; ox < x1 - dx; ox += 1 {
			sx := (i64(ox) * i64(img.width)) / i64(dw)
			si := (int(sy) * img.width + int(sx)) * 4
			if si + 3 >= len(img.pixels) { continue }
			a := u8((u16(img.pixels[si + 3]) * u16(alpha_mul)) / 255)
			if a == 0 { continue }
			canvas_blend_pixel(c, dx + ox, dy + oy,
				img.pixels[si], img.pixels[si + 1], img.pixels[si + 2], a)
		}
	}
}

image_format_summary :: proc(img: ^Image) -> string {
	return fmt.tprintf("image %dx%d rgba=%d", img.width, img.height, len(img.pixels))
}
