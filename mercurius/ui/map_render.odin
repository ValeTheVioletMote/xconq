package ui

import "core:fmt"

import "mercurius:engine"

// CPU map renderer over M10 side projections + historical IMF/GIF assets.
// All visibility decisions come from Side_Projection / engine.ui helpers.

Map_Options :: struct {
	grid:               bool,
	coordinates:        bool,
	power:              bool,
	coverage:           bool,
	elevations:         bool,
	lighting:           bool,
	people:             bool,
	control:            bool,
	temperature:        bool,
	winds:              bool,
	clouds:             bool,
	unit_names:         bool,
	feature_names:      bool,
	feature_boundaries: bool,
	meridians:          bool,
	meridian_interval:  i32,
	contour_interval:   i32,
	ai_info:            bool,
	isometric:          bool,
}

Map_View :: struct {
	tile_size: int,
	zoom_idx:  int,
	origin_x:  f32, // world pixel coordinate at map rect origin
	origin_y:  f32,
}

// Historical overhead magnification steps (kernel hws powers 3..11).
// Default matches the classic Tk map power 8 (44x48 cells, 32px unit icons).
Map_Zoom_Levels := [9]int{8, 12, 18, 24, 34, 44, 64, 88, 128}
Map_Default_Zoom_Idx :: 5

map_unit_size :: proc(tile: int) -> int {
	// Historical uws mapping for the zoom levels above (roughly 3/4 tile).
	switch {
	case tile >= 128: return 96
	case tile >= 88: return 64
	case tile >= 64: return 48
	case tile >= 44: return 32
	case tile >= 34: return 24
	case tile >= 24: return 16
	case tile >= 18: return 12
	case tile >= 12: return 8
	case tile >= 8: return 6
	}
	return max(1, tile / 2)
}

map_view_default :: proc() -> Map_View {
	return Map_View{
		tile_size = Map_Zoom_Levels[Map_Default_Zoom_Idx],
		zoom_idx = Map_Default_Zoom_Idx,
		origin_x = 0, origin_y = 0,
	}
}

map_floor_i :: proc(f: f32) -> int {
	i := int(f)
	if f < 0 && f32(i) != f { i -= 1 }
	return i
}

map_ceil_i :: proc(f: f32) -> int {
	i := int(f)
	if f > 0 && f32(i) != f { i += 1 }
	return i
}

// Historical overhead hex proportions derived from the kernel cell tables.
map_hex_dims :: proc(tile: int) -> (hh, hch: int) {
	if tile <= 0 { return 1, 1 }
	hh = (tile * 13 + 6) / 12
	if hh < tile { hh = tile }
	hch = (hh * 3) / 4 + hh / 72 + hh / 144 + 1
	if hch >= hh { hch = max(1, hh - 1) }
	return
}

map_hex_total_height :: proc(world_h: int, tile: int) -> int {
	hh, hch := map_hex_dims(tile)
	if world_h <= 0 { return hh }
	return (world_h - 1) * hch + hh
}

map_view_center_on :: proc(v: ^Map_View, rect: Rect, cx, cy: f32, world_h: int) {
	hw := f32(v.tile_size)
	hh, hch := map_hex_dims(v.tile_size)
	sx := cx * hw + cy * (hw * 0.5) + hw * 0.5
	sy := (f32(world_h - 1) - cy) * f32(hch) + f32(hh) * 0.5
	v.origin_x = sx - f32(rect.w) * 0.5
	v.origin_y = sy - f32(rect.h) * 0.5
}

map_view_clamp :: proc(v: ^Map_View, rect: Rect, world_w, world_h: int, xwrap: bool) {
	hw := f32(v.tile_size)
	hh, hch := map_hex_dims(v.tile_size)
	// Overall horizontal extent includes the row-offset skew for both flat and
	// cylindrical worlds, so edge cells on far rows can be centered/panned into
	// view. Cylindrical copies still repeat with period world_w*hw in drawing.
	world_px_w := f32(world_w) * hw + f32(max(world_h - 1, 0)) * hw * 0.5
	world_px_h := f32(max(world_h - 1, 0)) * f32(hch) + f32(hh)
	if world_px_w <= f32(rect.w) {
		v.origin_x = (world_px_w - f32(rect.w)) * 0.5
	} else if v.origin_x < 0 {
		v.origin_x = 0
	} else if v.origin_x > world_px_w - f32(rect.w) {
		v.origin_x = world_px_w - f32(rect.w)
	}
	if world_px_h <= f32(rect.h) {
		v.origin_y = (world_px_h - f32(rect.h)) * 0.5
	} else if v.origin_y < 0 {
		v.origin_y = 0
	} else if v.origin_y > world_px_h - f32(rect.h) {
		v.origin_y = world_px_h - f32(rect.h)
	}
}

map_view_zoom :: proc(v: ^Map_View, rect: Rect, delta: int) {
	old := v.tile_size
	ni := clamp(v.zoom_idx + delta, 0, len(Map_Zoom_Levels) - 1)
	if ni == v.zoom_idx { return }
	old_hh, old_hch := map_hex_dims(old)
	// Preserve viewport center while zooming.
	cx := v.origin_x + f32(rect.w) * 0.5
	cy := v.origin_y + f32(rect.h) * 0.5
	v.zoom_idx = ni
	v.tile_size = Map_Zoom_Levels[ni]
	new_hh, new_hch := map_hex_dims(v.tile_size)
	scale_x := f32(v.tile_size) / f32(old)
	scale_y := f32(new_hch) / f32(max(old_hch, 1))
	_ = old_hh; _ = new_hh
	v.origin_x = cx * scale_x - f32(rect.w) * 0.5
	v.origin_y = cy * scale_y - f32(rect.h) * 0.5
}

map_view_pan :: proc(v: ^Map_View, dx, dy: int) {
	v.origin_x += f32(dx)
	v.origin_y += f32(dy)
}

map_hex_point_inside :: proc(dx, dy, hw, hh, hch: f32) -> bool {
	if dx < 0 || dx >= hw || dy < 0 || dy >= hh { return false }
	slant := f32(max(hh - f32(hch), 0))
	if slant <= 0 { return true }
	half := hw * 0.5
	halfw := half
	if dy < slant {
		halfw = half * (dy / slant)
	} else if dy > f32(hch) {
		halfw = half * ((hh - dy) / slant)
	}
	return dx >= half - halfw && dx < half + halfw
}

map_view_tile_at :: proc(
	v: ^Map_View,
	rect: Rect,
	px, py: int,
	world_w, world_h: int,
	xwrap: bool,
) -> (x, y: i32, ok: bool) {
	if !rect_contains(rect, px, py) || world_w <= 0 || world_h <= 0 { return 0, 0, false }
	wx := f32(px - rect.x) + v.origin_x
	wy := f32(py - rect.y) + v.origin_y
	hw := f32(v.tile_size)
	if hw <= 0 { return 0, 0, false }
	hh, hch_i := map_hex_dims(v.tile_size)
	hch := f32(hch_i)
	// y maps from row_from_top r = world_h-1-y
	approx_y := ((f32(world_h - 1) * hch + f32(hh) * 0.5) - wy) / hch
	yg := map_floor_i(approx_y + 0.5)
	approx_x := (wx - f32(yg) * hw * 0.5 - hw * 0.5) / hw
	xg := map_floor_i(approx_x + 0.5)
	best_dist: f32 = 1e30
	best_x := 0
	best_y := 0
	have_best := false
	for oy := -3; oy <= 3; oy += 1 {
		cy_i := yg + oy
		if cy_i < 0 || cy_i >= world_h { continue }
		for ox := -4; ox <= 4; ox += 1 {
			cx_i := xg + ox
			if !xwrap && (cx_i < 0 || cx_i >= world_w) { continue }
			sx := f32(cx_i) * hw + f32(cy_i) * hw * 0.5
			sy := f32(world_h - 1 - cy_i) * hch
			if map_hex_point_inside(wx - sx, wy - sy, hw, f32(hh), hch) {
				rx := cx_i
				if xwrap {
					rx = ((cx_i % world_w) + world_w) % world_w
				}
				return i32(rx), i32(cy_i), true
			}
			// Track nearest center for boundary/outside fallback.
			dx := wx - (sx + hw * 0.5)
			dy := wy - (sy + f32(hh) * 0.5)
			d2 := dx * dx + dy * dy
			if d2 < best_dist {
				best_dist = d2
				best_x = cx_i
				best_y = cy_i
				have_best = true
			}
		}
	}
	if have_best {
		rx := best_x
		if xwrap { rx = ((rx % world_w) + world_w) % world_w }
		if rx >= 0 && rx < world_w && best_y >= 0 && best_y < world_h {
			return i32(rx), i32(best_y), true
		}
	}
	return 0, 0, false
}

map_view_cell_screen :: proc(v: ^Map_View, rect: Rect, tx, ty, world_h: int) -> (int, int) {
	hw := f32(v.tile_size)
	hh, hch := map_hex_dims(v.tile_size)
	sx := f32(tx) * hw + f32(ty) * hw * 0.5 + hw * 0.5
	sy := f32(world_h - 1 - ty) * f32(hch) + f32(hh) * 0.5
	return rect.x + int(sx - v.origin_x), rect.y + int(sy - v.origin_y)
}

map_terrain_fallback_color :: proc(name: string) -> [3]u8 {
	h: u32 = 2166136261
	for i := 0; i < len(name); i += 1 {
		h ~= u32(name[i])
		h *= 16777619
	}
	return [3]u8{u8(48 + (h & 0x3f)), u8(64 + ((h >> 8) & 0x3f)), u8(48 + ((h >> 16) & 0x3f))}
}

map_side_color :: proc(side_id: i32) -> [3]u8 {
	PALETTE := [8][3]u8{
		{220, 48, 48}, {48, 120, 220}, {48, 180, 80}, {230, 190, 40},
		{180, 64, 200}, {40, 190, 200}, {230, 120, 40}, {240, 240, 240},
	}
	i := int(side_id) & 7
	if i < 0 { i += 8 }
	return PALETTE[i]
}

map_draw_arrow :: proc(c: ^Canvas, x0, y0, x1, y1, thick: int, col: [3]u8, alpha: u8) {
	dx := abs(x1 - x0)
	dy := abs(y1 - y0)
	steps := max(dx, dy)
	if steps <= 0 { return }
	for i := 0; i <= steps; i += 1 {
		x := x0 + ((x1 - x0) * i) / steps
		y := y0 + ((y1 - y0) * i) / steps
		canvas_fill_rect(c, x, y, thick, thick, col[0], col[1], col[2], alpha)
	}
}

map_draw_dashed_arrow :: proc(c: ^Canvas, x0, y0, x1, y1, thick: int, col: [3]u8, alpha: u8, phase: int) {
	dx := abs(x1 - x0)
	dy := abs(y1 - y0)
	steps := max(dx, dy)
	if steps <= 0 { return }
	for i := 0; i <= steps; i += 1 {
		if ((i + phase) % 8) >= 4 { continue }
		x := x0 + ((x1 - x0) * i) / steps
		y := y0 + ((y1 - y0) * i) / steps
		canvas_fill_rect(c, x, y, thick, thick, col[0], col[1], col[2], alpha)
	}
}

map_draw_marquee_hex :: proc(c: ^Canvas, sx, sy, hw, hh, hch: int, phase: int) {
	slant := hh - hch
	cx := sx + hw / 2
	// Black outline backdrop with white moving dashes (classic marching ants).
	canvas_stroke_hex(c, sx, sy, hw, hh, hch, 3, 0, 0, 0, 255)
	pts := [6][2]int{
		{cx, sy}, {sx + hw, sy + slant}, {sx + hw, sy + hch},
		{cx, sy + hh}, {sx, sy + hch}, {sx, sy + slant},
	}
	for i in 0 ..< 6 {
		a := pts[i]
		b := pts[(i + 1) % 6]
		map_draw_dashed_arrow(c, a[0], a[1], b[0], b[1], 2, {255, 255, 255}, 255, phase * 2)
	}
}

map_draw_marquee_rect :: proc(c: ^Canvas, r: Rect, phase: int) {
	canvas_stroke_rect(c, r.x, r.y, r.w, r.h, 3, 0, 0, 0, 255)
	map_draw_dashed_arrow(c, r.x, r.y, r.x + r.w - 1, r.y, 2, {255, 255, 255}, 255, phase * 2)
	map_draw_dashed_arrow(c, r.x + r.w - 1, r.y, r.x + r.w - 1, r.y + r.h - 1, 2, {255, 255, 255}, 255, phase * 2)
	map_draw_dashed_arrow(c, r.x + r.w - 1, r.y + r.h - 1, r.x, r.y + r.h - 1, 2, {255, 255, 255}, 255, phase * 2)
	map_draw_dashed_arrow(c, r.x, r.y + r.h - 1, r.x, r.y, 2, {255, 255, 255}, 255, phase * 2)
}

map_draw_health_bar :: proc(c: ^Canvas, x, y, w, h: int, hp, hp_max: i32) {
	if w <= 0 || h <= 0 { return }
	theme_fill(c, Rect{x = x, y = y, w = w, h = h}, Theme_Color{10, 12, 16, 255})
	if hp_max > 0 && hp > 0 {
		frac := clamp(f32(hp) / f32(hp_max), 0.0, 1.0)
		fw := max(1, int(f32(w - 2) * frac))
		col := Theme_Color{104, 214, 112, 255}
		if frac <= 0.30 { col = Theme_Color{224, 80, 80, 255} }
		else if frac <= 0.60 { col = Theme_Color{235, 200, 80, 255} }
		canvas_fill_rect(c, x + 1, y + 1, fw, max(1, h - 2), col[0], col[1], col[2], 255)
	}
	canvas_stroke_rect(c, x, y, w, h, 1, 220, 228, 238, 220)
}

// ---- Optional isometric billboard presentation (classic remains default) ----

map_iso_tile_height :: proc(tile: int) -> int {
	return max(tile / 2, 1)
}

map_iso_size :: proc(world_w, world_h, tile: int) -> (int, int) {
	th := map_iso_tile_height(tile)
	return (world_w + world_h) * tile, (world_w + world_h) * th
}

map_view_center_on_iso :: proc(v: ^Map_View, rect: Rect, cx, cy: f32, world_w, world_h: int) {
	tile := v.tile_size
	th := map_iso_tile_height(tile)
	sx := (cx - cy + f32(world_h)) * f32(tile)
	sy := (cx + cy) * f32(th)
	v.origin_x = sx - f32(rect.w) * 0.5
	v.origin_y = sy - f32(rect.h) * 0.5
	_ = world_w
}

map_view_clamp_iso :: proc(v: ^Map_View, rect: Rect, world_w, world_h: int) {
	pw, ph := map_iso_size(world_w, world_h, v.tile_size)
	max_x := f32(pw) - f32(rect.w)
	max_y := f32(ph) - f32(rect.h)
	if max_x < 0 { max_x = 0 }
	if max_y < 0 { max_y = 0 }
	if f32(pw) <= f32(rect.w) {
		v.origin_x = (f32(pw) - f32(rect.w)) * 0.5
	} else if v.origin_x < 0 { v.origin_x = 0 } else if v.origin_x > max_x { v.origin_x = max_x }
	if f32(ph) <= f32(rect.h) {
		v.origin_y = (f32(ph) - f32(rect.h)) * 0.5
	} else if v.origin_y < 0 { v.origin_y = 0 } else if v.origin_y > max_y { v.origin_y = max_y }
}

map_view_tile_at_iso :: proc(v: ^Map_View, rect: Rect, px, py, world_h: int) -> (x, y: i32, ok: bool) {
	if !rect_contains(rect, px, py) { return 0, 0, false }
	th := f32(map_iso_tile_height(v.tile_size))
	tile := f32(v.tile_size)
	if tile <= 0 || th <= 0 { return 0, 0, false }
	wx := f32(px - rect.x) + v.origin_x
	wy := f32(py - rect.y) + v.origin_y
	u := wx / tile
	vcoord := wy / th
	fx := (u + vcoord - f32(world_h)) * 0.5
	fy := (vcoord - u + f32(world_h)) * 0.5
	x = i32(int(fx + 0.5) if fx >= 0 else int(fx - 0.5))
	y = i32(int(fy + 0.5) if fy >= 0 else int(fy - 0.5))
	return x, y, true
}

map_iso_cell_center :: proc(rect: Rect, v: ^Map_View, tx, ty, world_h: int) -> (int, int) {
	tile := v.tile_size
	th := map_iso_tile_height(tile)
	sx := rect.x + int(f32((tx - ty + world_h) * tile) - v.origin_x)
	sy := rect.y + int(f32((tx + ty) * th) - v.origin_y)
	return sx, sy
}

canvas_fill_diamond :: proc(c: ^Canvas, cx, cy, half_w, half_h: int, r, g, b, a: u8) {
	for oy := -half_h; oy <= half_h; oy += 1 {
		for ox := -half_w; ox <= half_w; ox += 1 {
			// |ox|/half_w + |oy|/half_h <= 1
			if abs(ox) * half_h + abs(oy) * half_w <= half_w * half_h {
				if a == 255 {
					if rect_contains(c.clip, cx + ox, cy + oy) {
						framebuffer_set_pixel(c.fb, cx + ox, cy + oy, r, g, b, 255)
					}
				} else {
					canvas_blend_pixel(c, cx + ox, cy + oy, r, g, b, a)
				}
			}
		}
	}
}

canvas_hex_span :: proc(sx, sy, hw, hh, hch, oy: int) -> (x0, x1: int, ok: bool) {
	if oy < 0 || oy >= hh { return 0, 0, false }
	slant := hh - hch
	if slant <= 0 { return sx, sx + hw, true }
	ymid := f32(oy) + 0.5
	half := f32(hw) * 0.5
	halfw := half
	if ymid < f32(slant) {
		halfw = half * (ymid / f32(slant))
	} else if ymid > f32(hch) {
		halfw = half * ((f32(hh) - ymid) / f32(slant))
	}
	left := f32(sx) + half - halfw
	right := f32(sx) + half + halfw
	// Pixel centers inside [left,right).
	x0 = map_ceil_i(left - 0.5)
	x1 = map_ceil_i(right - 0.5)
	if x1 <= x0 { return 0, 0, false }
	return x0, x1, true
}

canvas_fill_hex :: proc(c: ^Canvas, sx, sy, hw, hh, hch: int, r, g, b, a: u8) {
	for oy := 0; oy < hh; oy += 1 {
		py := sy + oy
		if py < c.clip.y || py >= c.clip.y + c.clip.h { continue }
		x0, x1, ok := canvas_hex_span(sx, sy, hw, hh, hch, oy)
		if !ok { continue }
		if x0 < c.clip.x { x0 = c.clip.x }
		if x1 > c.clip.x + c.clip.w { x1 = c.clip.x + c.clip.w }
		for px := x0; px < x1; px += 1 {
			if a == 255 {
				framebuffer_set_pixel(c.fb, px, py, r, g, b, 255)
			} else {
				canvas_blend_pixel(c, px, py, r, g, b, a)
			}
		}
	}
}

canvas_draw_image_hex :: proc(c: ^Canvas, img: ^Image, sx, sy, hw, hh, hch: int) {
	if img == nil || img.width <= 0 || img.height <= 0 || hw <= 0 || hh <= 0 { return }
	for oy := 0; oy < hh; oy += 1 {
		py := sy + oy
		if py < c.clip.y || py >= c.clip.y + c.clip.h { continue }
		x0, x1, ok := canvas_hex_span(sx, sy, hw, hh, hch, oy)
		if !ok { continue }
		if x0 < c.clip.x { x0 = c.clip.x }
		if x1 > c.clip.x + c.clip.w { x1 = c.clip.x + c.clip.w }
		sy_img := (i64(oy) * i64(img.height)) / i64(hh)
		for px := x0; px < x1; px += 1 {
			u := px - sx
			sx_img := (i64(u) * i64(img.width)) / i64(hw)
			si := (int(sy_img) * img.width + int(sx_img)) * 4
			if si + 3 >= len(img.pixels) { continue }
			alpha := img.pixels[si + 3]
			if alpha == 0 { continue }
			canvas_blend_pixel(c, px, py, img.pixels[si], img.pixels[si + 1], img.pixels[si + 2], alpha)
		}
	}
}

canvas_stroke_hex :: proc(c: ^Canvas, sx, sy, hw, hh, hch: int, thick: int, r, g, b, a: u8) {
	slant := hh - hch
	cx := sx + hw / 2
	// Vertices: top, upper-right, lower-right, bottom, lower-left, upper-left.
	map_draw_arrow(c, cx, sy, sx + hw, sy + slant, thick, {r, g, b}, a)
	map_draw_arrow(c, sx + hw, sy + slant, sx + hw, sy + hch, max(thick, 1), {r, g, b}, a)
	map_draw_arrow(c, sx + hw, sy + hch, cx, sy + hh, thick, {r, g, b}, a)
	map_draw_arrow(c, cx, sy + hh, sx, sy + hch, thick, {r, g, b}, a)
	map_draw_arrow(c, sx, sy + hch, sx, sy + slant, max(thick, 1), {r, g, b}, a)
	map_draw_arrow(c, sx, sy + slant, cx, sy, thick, {r, g, b}, a)
}

canvas_draw_image_iso_tile :: proc(c: ^Canvas, img: ^Image, cx, cy, half_w, half_h: int) {
	if img == nil || img.width <= 0 || img.height <= 0 { return }
	dw := half_w * 2
	dh := half_h * 2
	for oy := -half_h; oy <= half_h; oy += 1 {
		for ox := -half_w; ox <= half_w; ox += 1 {
			if abs(ox) * half_h + abs(oy) * half_w > half_w * half_h { continue }
			dx := cx + ox
			dy := cy + oy
			if !rect_contains(c.clip, dx, dy) { continue }
			u := ox + half_w
			v := oy + half_h
			sx := (i64(u) * i64(img.width)) / i64(max(dw, 1))
			sy := (i64(v) * i64(img.height)) / i64(max(dh, 1))
			si := (int(sy) * img.width + int(sx)) * 4
			if si + 3 >= len(img.pixels) { continue }
			if img.pixels[si + 3] == 0 { continue }
			canvas_blend_pixel(c, dx, dy, img.pixels[si], img.pixels[si + 1], img.pixels[si + 2], img.pixels[si + 3])
		}
	}
}


// ---- Classic nested-unit sprite composition, completeness, and blasts ----

Map_Sprite_Tree :: struct {
	parent:      []int,
	head:        []int,
	next_sib:    []int,
	child_count: []int,
	stack_pos:   []int, // position among top-level units sharing a cell
	stack_count: []int, // total top-level units sharing a cell
}

map_sprite_tree_build :: proc(sprites: []engine.UI_Unit_Sprite) -> Map_Sprite_Tree {
	n := len(sprites)
	tree := Map_Sprite_Tree{
		parent = make([]int, n),
		head = make([]int, n),
		next_sib = make([]int, n),
		child_count = make([]int, n),
		stack_pos = make([]int, n),
		stack_count = make([]int, n),
	}
	for i := 0; i < n; i += 1 {
		tree.parent[i] = -1
		tree.head[i] = -1
		tree.next_sib[i] = -1
		tree.stack_pos[i] = 0
		tree.stack_count[i] = 1
	}
	if n == 0 { return tree }
	index_of := make(map[i32]int)
	defer delete(index_of)
	for i := 0; i < n; i += 1 { index_of[sprites[i].uid] = i }
	tail := make([]int, n)
	defer delete(tail)
	for i := 0; i < n; i += 1 { tail[i] = -1 }
	for i := 0; i < n; i += 1 {
		sp := &sprites[i]
		if !sp.inside_transport || sp.transport_uid <= 0 { continue }
		p, ok := index_of[sp.transport_uid]
		if !ok || p == i || p < 0 { continue }
		tree.parent[i] = p
		tree.child_count[p] += 1
		if tree.head[p] < 0 {
			tree.head[p] = i
		} else if tail[p] >= 0 {
			tree.next_sib[tail[p]] = i
		}
		tail[p] = i
	}
	// Top-level units sharing a cell (non-transport stacks) are laid out in a
	// classic shrinking grid rather than painted on top of each other.
	for i := 0; i < n; i += 1 {
		if tree.parent[i] >= 0 { continue }
		count := 0
		pos := 0
		for j := 0; j < n; j += 1 {
			if tree.parent[j] >= 0 { continue }
			if sprites[j].x != sprites[i].x || sprites[j].y != sprites[i].y { continue }
			if j == i { pos = count }
			count += 1
		}
		tree.stack_pos[i] = pos
		tree.stack_count[i] = max(count, 1)
	}
	return tree
}

map_sprite_tree_destroy :: proc(tree: ^Map_Sprite_Tree) {
	delete(tree.parent)
	delete(tree.head)
	delete(tree.next_sib)
	delete(tree.child_count)
	delete(tree.stack_pos)
	delete(tree.stack_count)
	tree^ = {}
}

// Historical xform_unit_view/uview_width_in_rect grid sizing for top-level
// unit stacks: 2-4 units use 1/2 unit size, 5-16 use 1/4, 17-64 use 1/8, etc.
map_stack_unit_width :: proc(unit_size: int, count: int) -> int {
	if unit_size <= 0 { return 1 }
	if count <= 1 { return unit_size }
	vpower := 1
	vbracket := 1
	for vpower < 13 {
		if count >= vbracket + 1 && count <= vbracket * 4 { break }
		vbracket *= 4
		vpower += 1
	}
	return max(1, unit_size >> uint(vpower))
}

map_top_level_unit_box :: proc(
	hw, hh, unit_size, stack_pos, stack_count: int,
) -> Rect {
	if stack_count <= 1 {
		return Rect{x = (hw - unit_size) / 2, y = (hh - unit_size) / 2,
			w = unit_size, h = unit_size}
	}
	side := map_stack_unit_width(unit_size, stack_count)
	rows := max(1, unit_size / max(side, 1))
	x := (hw - unit_size) / 2 + (stack_pos / rows) * side
	y := (hh - unit_size) / 2 + (stack_pos % rows) * side
	return Rect{x = x, y = y, w = side, h = side}
}

map_rgb_or :: proc(a: ^Asset_Library, name: string, fallback: [3]u8) -> [3]u8 {
	if len(name) > 0 {
		if rgb, ok := assets_color(a, name); ok { return rgb }
	}
	return fallback
}

map_draw_incomplete_box :: proc(c: ^Canvas, app: ^UI_App, sp: ^engine.UI_Unit_Sprite, box: Rect) {
	if sp.complete || sp.cp_max <= 0 || box.w <= 0 || box.h <= 0 { return }
	st := &app.game.rt.st
	border_name := engine.i_u_prop_str(st, int(sp.utype), "construction-border-color")
	if len(border_name) == 0 { border_name = "sandy-brown" }
	fill_name := engine.i_u_prop_str(st, int(sp.utype), "construction-fill-color")
	if len(fill_name) == 0 { fill_name = "brown" }
	bc := map_rgb_or(&app.assets, border_name, [3]u8{244, 164, 96})
	fc := map_rgb_or(&app.assets, fill_name, [3]u8{165, 42, 42})
	canvas_stroke_rect(c, box.x, box.y, box.w, box.h, 1, bc[0], bc[1], bc[2], 255)
	if sp.is_own && sp.cp >= 0 && box.w > 2 && box.h > 2 {
		cp := clamp(sp.cp, 0, sp.cp_max)
		alpha := 255 - (cp * 255) / sp.cp_max
		if alpha > 0 {
			canvas_fill_rect(c, box.x + 1, box.y + 1, box.w - 2, box.h - 2,
				fc[0], fc[1], fc[2], u8(clamp(alpha, 0, 255)))
		}
	}
}

map_draw_incomplete_dither :: proc(c: ^Canvas, sp: ^engine.UI_Unit_Sprite, box: Rect) {
	if sp.complete || box.w < 6 || box.h < 6 { return }
	inset := 2 if box.w >= 16 else 1
	x0 := box.x + inset
	y0 := box.y + inset
	x1 := box.x + box.w - inset
	y1 := box.y + box.h - inset
	if x1 <= x0 || y1 <= y0 { return }
	for py := y0; py < y1; py += 1 {
		for px := x0; px < x1; px += 1 {
			if ((px + py + int(sp.uid)) & 1) == 0 {
				canvas_blend_pixel(c, px, py, 24, 18, 14, 150)
			}
		}
	}
}

map_draw_sprite_image :: proc(c: ^Canvas, app: ^UI_App, sp: ^engine.UI_Unit_Sprite, box: Rect, suppress_emblem: bool) {
	if box.w <= 0 || box.h <= 0 { return }
	img: ^Image = nil
	meta: Asset_Image_Meta
	have_meta := false
	if len(sp.image_name) > 0 {
		img, meta, _ = asset_lookup_image_fit_full(&app.assets, sp.image_name, box.w, box.h)
		have_meta = img != nil
	}
	if img == nil && len(sp.utype_name) > 0 {
		img, meta, _ = asset_lookup_image_fit_full(&app.assets, sp.utype_name, box.w, box.h)
		have_meta = img != nil
	}
	if img != nil {
		if img.width == 1 && img.height == 1 {
			rp, gp, bp, _, okp := image_pixel(img, 0, 0)
			if okp { canvas_fill_rect(c, box.x, box.y, box.w, box.h, rp, gp, bp, 255) }
		} else {
			canvas_draw_image_scaled(c, img, box.x, box.y, box.w, box.h)
		}
		if !suppress_emblem && box.w >= 8 && box.h >= 8 {
			emblem := engine.runtime_ui_side_emblem(&app.game.rt, sp.side_id)
			if len(emblem) > 0 && emblem != "none" {
				if meta.embed_name == emblem {
					// already embedded in the sprite
				} else {
					eimg, _ := assets_get_image(&app.assets, emblem)
					if eimg == nil {
						alt := fmt.tprintf("s%d", sp.side_id)
						eimg, _ = assets_get_image(&app.assets, alt)
					}
					if eimg != nil && img.width > 0 && img.height > 0 {
						ew: int
						eh: int
						if have_meta && meta.has_embed_size {
							ew = max(1, (meta.embed_w * box.w) / img.width)
							eh = max(1, (meta.embed_h * box.h) / img.height)
						} else if eimg.width == 1 && eimg.height == 1 {
							ew = min(box.w, max(8, box.w / 4))
							eh = min(box.h, max(6, box.h / 5))
						} else {
							ew = min(box.w, max(6, box.w / 4))
							eh = max(1, (ew * eimg.height) / max(eimg.width, 1))
							if eh > box.h { eh = box.h; ew = max(1, (eh * eimg.width) / max(eimg.height, 1)) }
						}
						ex := box.x + box.w - ew
						ey := box.y
						if have_meta && meta.has_embed_at {
							ex = box.x + (meta.embed_x * box.w) / img.width
							ey = box.y + (meta.embed_y * box.h) / img.height
						}
						if ex + ew > box.x + box.w { ex = box.x + box.w - ew }
						if ey + eh > box.y + box.h { ey = box.y + box.h - eh }
						if ex < box.x { ex = box.x }
						if ey < box.y { ey = box.y }
						if eimg.width == 1 && eimg.height == 1 {
							rp, gp, bp, _, okp := image_pixel(eimg, 0, 0)
							if okp { canvas_fill_rect(c, ex, ey, ew, eh, rp, gp, bp, 255) }
						} else {
							canvas_draw_image_scaled(c, eimg, ex, ey, ew, eh)
						}
					}
				}
			}
		}
	} else {
		col := map_side_color(sp.side_id)
		inset := max(box.w / 4, 1)
		side := max(min(box.w - inset * 2, box.h - inset * 2), 1)
		canvas_fill_rect(c, box.x + inset, box.y + inset, side, side, col[0], col[1], col[2], 255)
	}
}

map_draw_sprite_overlays :: proc(app: ^UI_App, c: ^Canvas, sp: ^engine.UI_Unit_Sprite, box: Rect) {
	g := &app.game
	if sp.is_own && sp.uid == g.selected_unit && box.w > 0 && box.h > 0 {
		map_draw_marquee_rect(c, Rect{x = box.x - 2, y = box.y - 2, w = box.w + 4, h = box.h + 4}, app.marquee_phase)
		if sp.hp_max > 0 {
			bar_w := clamp(box.w, 12, 24)
			map_draw_health_bar(c, box.x + (box.w - bar_w) / 2, box.y + box.h + 1, bar_w, 4, sp.hp, sp.hp_max)
		}
	}
}

map_draw_sprite_node :: proc(
	c: ^Canvas,
	app: ^UI_App,
	sprites: []engine.UI_Unit_Sprite,
	tree: ^Map_Sprite_Tree,
	idx: int,
	box: Rect,
	map_rect: Rect,
) {
	if idx < 0 || idx >= len(sprites) { return }
	sp := &sprites[idx]
	has_children := tree.head[idx] >= 0
	if has_children && box.w >= 16 && box.h >= 16 {
		// Grouping box: border fill then interior fill, matching draw_uimg_gbox.
		border_name := engine.init_globals_get_str(&app.game.rt.st, "unit-gbox-border-color")
		fill_name := engine.init_globals_get_str(&app.game.rt.st, "unit-gbox-fill-color")
		bc := map_rgb_or(&app.assets, border_name, [3]u8{0, 0, 0})
		fc := map_rgb_or(&app.assets, fill_name, [3]u8{255, 255, 255})
		canvas_fill_rect(c, box.x, box.y, box.w, box.h, bc[0], bc[1], bc[2], 255)
		if box.w > 2 && box.h > 2 {
			canvas_fill_rect(c, box.x + 1, box.y + 1, box.w - 2, box.h - 2, fc[0], fc[1], fc[2], 255)
		}
		tbox := Rect{x = box.x, y = box.y, w = max(1, box.w / 2), h = max(1, box.h / 2)}
		map_draw_incomplete_box(c, app, sp, tbox)
		map_draw_sprite_image(c, app, sp, tbox, false)
		map_draw_incomplete_dither(c, sp, tbox)
		map_draw_sprite_overlays(app, c, sp, tbox)
		count := tree.child_count[idx]
		nmx := 2 if count <= 2 else (4 if count <= 8 else (8 if count <= 128 else 16))
		nmy := max(1, nmx / 2)
		cw := max(1, box.w / nmx)
		ch := max(1, (box.h / 2) / nmy)
		n := 0
		child := tree.head[idx]
		for child >= 0 {
			cx := box.x + cw * (n / nmy) + 1
			cy := box.y + box.h / 2 + ch * (n % nmy)
			if cx + cw > box.x + box.w { cx = box.x + box.w - cw }
			if cy + ch > box.y + box.h { cy = box.y + box.h - ch }
			if cx < box.x { cx = box.x }
			if cy < box.y { cy = box.y }
			cbox := Rect{x = cx, y = cy, w = max(1, cw), h = max(1, ch)}
			map_draw_sprite_node(c, app, sprites, tree, child, cbox, map_rect)
			n += 1
			child = tree.next_sib[child]
		}
		return
	}
	map_draw_incomplete_box(c, app, sp, box)
	suppress_emblem := false
	if sp.inside_transport {
		// Same-side occupants inherit the transport's visible emblem.
		for i := 0; i < len(sprites); i += 1 {
			if sprites[i].uid == sp.transport_uid {
				suppress_emblem = sprites[i].side_id == sp.side_id
				break
			}
		}
	}
	map_draw_sprite_image(c, app, sp, box, suppress_emblem)
	map_draw_incomplete_dither(c, sp, box)
	map_draw_sprite_overlays(app, c, sp, box)
}

// Classic map unit-name plate: opaque near-white glyphs with a 1px black halo
// on all eight sides, matching draw_unit_name's black shadow treatment so
// names remain legible over bright terrain and unit sprites.
map_draw_unit_label :: proc(c: ^Canvas, clip_rect: Rect, x, y: int, text: string) {
	if len(text) == 0 { return }
	shadow := Theme_Color{0, 0, 0, 255}
	offsets := [8][2]int{{-1, 0}, {1, 0}, {0, -1}, {0, 1},
		{-1, -1}, {1, -1}, {-1, 1}, {1, 1}}
	for off in offsets {
		theme_text_clipped(c, clip_rect, x + off[0], y + off[1], text, shadow, 1.0)
	}
	theme_text_clipped(c, clip_rect, x, y, text, Theme_Color{255, 255, 255, 255}, 1.0)
}

map_draw_blasts :: proc(app: ^UI_App, c: ^Canvas, map_rect: Rect) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	blasts := engine.runtime_ui_blasts(&g.rt)
	if len(blasts) == 0 { return }
	p := app_display_projection(app)
	world_w := int(p.geometry.width)
	world_h := int(p.geometry.height)
	tile := g.mapview.tile_size
	for bi in 0 ..< min(len(blasts), 1) {
		b := blasts[bi]
		info := engine.runtime_ui_cell_info(&g.rt, p, b.x, b.y)
		if !info.visible { continue }
		cx: int
		cy: int
		usize := max(map_unit_size(tile), 8)
		if g.options.isometric {
			cx, cy = map_iso_cell_center(map_rect, &g.mapview, int(b.x), int(b.y), world_h)
			// Match the upright billboard unit box, which sits above cell center.
			cy += map_iso_tile_height(tile) / 2 - usize / 2
		} else {
			cx, cy = map_view_cell_screen(&g.mapview, map_rect, int(b.x), int(b.y), world_h)
		}
		if cx < map_rect.x - 64 || cx > map_rect.x + map_rect.w + 64 ||
			cy < map_rect.y - 64 || cy > map_rect.y + map_rect.h + 64 { continue }
		// Blast art is bounded to the unit's own map box: partial hits scale up
		// toward that box, and maximum damage fills exactly the unit space.
		size := usize
		name := "hit"
		#partial switch b.kind {
		case .Miss:
			name = "miss"
			size = max(8, usize * 3 / 5)
		case .Hit:
			name = "hit"
			sev := clamp(int(b.hit), 0, 8)
			size = clamp(usize / 2 + (usize * sev) / 16, max(8, usize / 2), usize)
		case .Kill:
			name = "kill"
			size = usize
		case .Nuke:
			elapsed := b.max_ttl - b.ttl
			name = "nuke1" if elapsed < 14 else ("nuke2" if elapsed < 28 else "nuke3")
			size = usize
		}
		alpha := u8(clamp((i64(b.ttl) * 255) / i64(max(b.max_ttl, 1)), 96, 255))
		img, _ := assets_get_image_fit(&app.assets, name, max(size, 16), max(size, 16))
		if img != nil {
			canvas_draw_image_scaled_alpha(c, img, cx - size / 2, cy - size / 2, size, size, alpha)
		} else {
			// Scaled blood-spatter fallback if a blast asset cannot load.
			seed := u32(b.x + 17) * 73856093 ~ u32(b.y + 31) * 19349663 ~ u32(len(name))
			if seed == 0 { seed = 12345 }
			dots := 10 + int(max(i32(0), b.hit))
			if b.kind == .Nuke { dots = 22 }
			for k := 0; k < dots; k += 1 {
				seed = seed * 1664525 + 1013904223
				dx := int(seed % u32(max(size, 1))) - size / 2
				dy := int((seed >> 8) % u32(max(size, 1))) - size / 2
				rr := max(1, (size / 6) - (k % 3)) if b.kind != .Miss else max(1, size / 12)
				col_r := u8(190) if b.kind != .Miss else u8(150)
				canvas_fill_rect(c, cx + dx, cy + dy, rr, max(1, rr * 2 / 3), col_r, 28, 22, alpha)
			}
		}
	}
	_ = world_w
}


render_map_iso_to_canvas :: proc(app: ^UI_App, c: ^Canvas, map_rect: Rect) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	p := app_display_projection(app)
	st := &g.rt.st
	v := &g.mapview
	opt := &g.options
	tile := v.tile_size
	th := map_iso_tile_height(tile)
	world_w := int(p.geometry.width)
	world_h := int(p.geometry.height)
	old_clip := canvas_push_clip(c, map_rect)
	theme_fill(c, map_rect, Theme_Color{10, 14, 20, 255})

	// Viewport cell range estimated from map corners; expand for diamond bounds.
	xmin := world_w; xmax := -1; ymin := world_h; ymax := -1
	corners := [4][2]int{{map_rect.x, map_rect.y}, {map_rect.x + map_rect.w, map_rect.y},
		{map_rect.x, map_rect.y + map_rect.h}, {map_rect.x + map_rect.w, map_rect.y + map_rect.h}}
	for corner in corners {
		px, py := corner[0], corner[1]
		// Allow inverse on boundaries just outside rect by clamping.
		if px < map_rect.x { px = map_rect.x }
		if px > map_rect.x + map_rect.w - 1 { px = map_rect.x + map_rect.w - 1 }
		if py < map_rect.y { py = map_rect.y }
		if py > map_rect.y + map_rect.h - 1 { py = map_rect.y + map_rect.h - 1 }
		tx, ty, ok := map_view_tile_at_iso(v, Rect{x = map_rect.x, y = map_rect.y, w = map_rect.w, h = map_rect.h}, px, py, world_h)
		if !ok { continue }
		if int(tx) < xmin { xmin = int(tx) }
		if int(tx) > xmax { xmax = int(tx) }
		if int(ty) < ymin { ymin = int(ty) }
		if int(ty) > ymax { ymax = int(ty) }
	}
	if xmax < xmin || ymax < ymin { canvas_pop_clip(c, old_clip); return }
	xmin = max(0, xmin - 2); ymin = max(0, ymin - 2)
	xmax = min(world_w - 1, xmax + 2); ymax = min(world_h - 1, ymax + 2)

	features := engine.runtime_ui_feature_list(&g.rt)
	defer delete(features)

	// Painter's order: back-to-front by (x+y), then x.
	for sum := xmin + ymin; sum <= xmax + ymax; sum += 1 {
		x0 := max(xmin, sum - ymax)
		x1 := min(xmax, sum - ymin)
		for xx := x0; xx <= x1; xx += 1 {
			yy := sum - xx
			sx, sy := map_iso_cell_center(map_rect, v, xx, yy, world_h)
			if sx + tile < map_rect.x || sx - tile > map_rect.x + map_rect.w ||
			   sy + th < map_rect.y || sy - th > map_rect.y + map_rect.h { continue }
			info := engine.runtime_ui_cell_info(&g.rt, p, i32(xx), i32(yy))
			if !info.visible {
				canvas_fill_diamond(c, sx, sy, tile, th, 17, 23, 34, 255)
				continue
			}
			img: ^Image = nil
			terr := ""
			iso_dw := tile * 2
			iso_dh := th * 2
			if len(info.terrain_image) > 0 {
				img, _ = assets_get_image_fit(&app.assets, info.terrain_image, iso_dw, iso_dh)
				terr = info.terrain_image
			}
			if img == nil && len(info.terrain_name) > 0 {
				img, _ = assets_get_image_fit(&app.assets, info.terrain_name, iso_dw, iso_dh)
				terr = info.terrain_name
			}
			if img != nil {
				if img.width == 1 && img.height == 1 {
					r, gg, b, _, ok := image_pixel(img, 0, 0)
					if ok { canvas_fill_diamond(c, sx, sy, tile, th, r, gg, b, 255) }
				} else {
					canvas_draw_image_iso_tile(c, img, sx, sy, tile, th)
				}
			} else {
				fb := map_terrain_fallback_color(terr)
				canvas_fill_diamond(c, sx, sy, tile, th, fb[0], fb[1], fb[2], 255)
			}
			if g.target_kind >= 0 {
				for &t in g.targets {
					if t.x == i32(xx) && t.y == i32(yy) {
						canvas_fill_diamond(c, sx, sy, tile, th, 90, 220, 140, 64)
						break
					}
				}
			}
			if opt.coverage {
				if info.covered { canvas_fill_diamond(c, sx, sy, tile, th, 90, 150, 235, 28) }
				else { canvas_fill_diamond(c, sx, sy, tile, th, 20, 30, 60, 60) }
			}
			if opt.elevations {
				el := max(info.elevation, 0)
				level := clamp(f32(el) / 3000.0, 0.0, 1.0)
				rr := u8(40 + int(160 * level))
				gg := u8(170 - int(60 * level))
				bb := u8(190 - int(110 * level))
				canvas_fill_diamond(c, sx, sy, tile, th, rr, gg, bb, 110)
			}
			if opt.people && info.has_people {
				canvas_fill_diamond(c, sx, sy, tile, th, 245, 220, 70, 75)
			}
			if opt.control && info.has_control {
				cc := map_side_color(info.control_side)
				canvas_fill_diamond(c, sx, sy, tile, th, cc[0], cc[1], cc[2], 90)
			}
			if opt.temperature {
				t := clamp(f32(info.temperature) / 100.0 + 0.5, 0.0, 1.0)
				canvas_fill_diamond(c, sx, sy, tile, th, u8(30 + int(210 * t)), u8(100 + int(80 * (1.0 - abs(t * 2.0 - 1.0)))), u8(220 - int(170 * t)), 85)
			}
			if opt.clouds && info.clouds > 0 {
				alpha := u8(min(60 + info.clouds * 12, 150))
				canvas_fill_diamond(c, sx, sy, tile, th, 242, 247, 255, alpha)
			}
			if opt.power {
				hp_sum: i32 = 0
				for &ou in p.own_units {
					if ou.alive && ou.x == i32(xx) && ou.y == i32(yy) { hp_sum += ou.hp }
				}
				if hp_sum > 0 {
					canvas_fill_diamond(c, sx, sy, tile, th, 255, 185, 35, u8(clamp(80 + hp_sum * 6, 80, 210)))
				}
			}
			if opt.grid {
				ol := [4]u8{190, 200, 214, 70}
				// Diamond outline.
				map_draw_arrow(c, sx - tile, sy, sx, sy - th, 1, {ol[0], ol[1], ol[2]}, ol[3])
				map_draw_arrow(c, sx, sy - th, sx + tile, sy, 1, {ol[0], ol[1], ol[2]}, ol[3])
				map_draw_arrow(c, sx + tile, sy, sx, sy + th, 1, {ol[0], ol[1], ol[2]}, ol[3])
				map_draw_arrow(c, sx, sy + th, sx - tile, sy, 1, {ol[0], ol[1], ol[2]}, ol[3])
			}
			if opt.coordinates && tile >= 16 && (tile >= 32 || (xx % 5 == 0 && yy % 5 == 0)) {
				label := fmt.tprintf("%d,%d", xx, yy)
				theme_text_clipped(c, map_rect, sx - 10, sy - 3, label, Theme_Color{230, 235, 240, 170}, 1.0)
			}
		}
	}

	if opt.feature_names {
		for &f in features {
			if len(f.name) == 0 { continue }
			sx, sy := map_iso_cell_center(map_rect, v, int(f.x), int(f.y), world_h)
			if rect_contains(map_rect, sx, sy) {
				theme_text_clipped(c, map_rect, sx, sy, f.name, Theme_Color{248, 232, 158, 210}, 1.0)
			}
		}
	}

	// Upright billboard unit sprites (never skewed/tilted toward camera).
	sprites := engine.runtime_ui_unit_sprites(&g.rt, p)
	defer engine.runtime_ui_unit_sprites_destroy(sprites)
	tree := map_sprite_tree_build(sprites)
	defer map_sprite_tree_destroy(&tree)
	// Draw sorted by (x+y) back-to-front.
	for pass_sum := 0; pass_sum <= world_w + world_h; pass_sum += 1 {
		for i := 0; i < len(sprites); i += 1 {
			if tree.parent[i] >= 0 { continue }
			sp := &sprites[i]
			if int(sp.x) < 0 || int(sp.y) < 0 || int(sp.x) >= world_w || int(sp.y) >= world_h { continue }
			if int(sp.x) + int(sp.y) != pass_sum { continue }
			sx, sy := map_iso_cell_center(map_rect, v, int(sp.x), int(sp.y), world_h)
			if sx + tile < map_rect.x || sx - tile > map_rect.x + map_rect.w ||
			   sy + tile < map_rect.y || sy - tile > map_rect.y + map_rect.h { continue }
			s := max(map_unit_size(tile), 8)
			bx := sx - s / 2
			by := sy - s + th / 2
			box := Rect{x = bx, y = by, w = s, h = s}
			if tree.stack_count[i] > 1 {
				side := map_stack_unit_width(s, tree.stack_count[i])
				rows := max(1, s / max(side, 1))
				box = Rect{
					x = bx + (tree.stack_pos[i] / rows) * side,
					y = by + (tree.stack_pos[i] % rows) * side,
					w = side, h = side,
				}
			}
			map_draw_sprite_node(c, app, sprites, &tree, i, box, map_rect)
			if opt.unit_names && len(sp.name) > 0 {
				map_draw_unit_label(c, map_rect, box.x + box.w + 2, box.y + 1, sp.name)
			}
		}
	}
	map_draw_blasts(app, c, map_rect)
	canvas_pop_clip(c, old_clip)
}

render_map_to_canvas :: proc(
	app: ^UI_App,
	c: ^Canvas,
	map_rect: Rect,
) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	p := app_display_projection(app)
	st := &g.rt.st
	v := &g.mapview
	opt := &g.options
	if opt.isometric {
		render_map_iso_to_canvas(app, c, map_rect)
		return
	}
	hw := v.tile_size
	if hw <= 0 { return }
	hh, hch := map_hex_dims(hw)
	world_w := int(p.geometry.width)
	world_h := int(p.geometry.height)
	if world_w <= 0 || world_h <= 0 { return }
	xwrap := st.area.xwrap

	old_clip := canvas_push_clip(c, map_rect)
	theme_fill(c, map_rect, Theme_Color{10, 14, 20, 255})

	features := engine.runtime_ui_feature_list(&g.rt)
	defer delete(features)

	// Visible row range (y increases upward historically, r from top).
	r0 := map_floor_i((v.origin_y - f32(hh)) / f32(hch)) - 1
	r1 := map_ceil_i((v.origin_y + f32(map_rect.h)) / f32(hch)) + 1
	if r0 < 0 { r0 = 0 }
	if r1 > world_h - 1 { r1 = world_h - 1 }

	draw_cell_overlays :: proc(
		c: ^Canvas, app: ^UI_App, p: ^engine.Side_Projection, opt: ^Map_Options,
		tx, ty, sx, sy, hw, hh, hch: int, info: engine.UI_Cell_Info, xx, yy: int,
	) {
		_ = tx; _ = ty
		if opt.coverage {
			if info.covered { canvas_fill_hex(c, sx, sy, hw, hh, hch, 90, 150, 235, 28) }
			else { canvas_fill_hex(c, sx, sy, hw, hh, hch, 20, 30, 60, 60) }
		}
		if opt.elevations {
			el := max(info.elevation, 0)
			level := clamp(f32(el) / 3000.0, 0.0, 1.0)
			rr := u8(40 + int(160 * level))
			gg := u8(170 - int(60 * level))
			bb := u8(190 - int(110 * level))
			canvas_fill_hex(c, sx, sy, hw, hh, hch, rr, gg, bb, 110)
		}
		if opt.lighting {
			dx := f32(xx) - f32(p.geometry.sunx)
			dy := f32(yy) - f32(p.geometry.suny)
			dist := abs(dx) + abs(dy)
			if dist > f32(max(p.geometry.halfwidth, p.geometry.halfheight)) {
				canvas_fill_hex(c, sx, sy, hw, hh, hch, 10, 20, 64, 115)
			} else {
				canvas_fill_hex(c, sx, sy, hw, hh, hch, 255, 240, 170, 18)
			}
		}
		if opt.people && info.has_people {
			canvas_fill_hex(c, sx, sy, hw, hh, hch, 245, 220, 70, 75)
			if hw >= 8 {
				d := max(hw / 8, 1)
				canvas_fill_rect(c, sx + hw / 2 - d, sy + hh / 2 - d, d * 2, d * 2, 90, 50, 20, 210)
			}
		}
		if opt.control && info.has_control {
			cc := map_side_color(info.control_side)
			canvas_fill_hex(c, sx, sy, hw, hh, hch, cc[0], cc[1], cc[2], 90)
		}
		if opt.temperature {
			t := clamp(f32(info.temperature) / 100.0 + 0.5, 0.0, 1.0)
			rr := u8(30 + int(210 * t))
			gg := u8(100 + int(80 * (1.0 - abs(t * 2.0 - 1.0))))
			bb := u8(220 - int(170 * t))
			canvas_fill_hex(c, sx, sy, hw, hh, hch, rr, gg, bb, 85)
		}
		if opt.clouds && info.clouds > 0 {
			alpha := u8(min(60 + info.clouds * 12, 150))
			canvas_fill_hex(c, sx, sy, hw, hh, hch, 242, 247, 255, alpha)
		}
		if opt.winds && info.wind != 0 && hw >= 8 {
			dir := ((xx + yy + int(info.wind)) % 6 + 6) % 6
			dd := [6][2]int{{1, 0}, {1, 1}, {0, 1}, {-1, 0}, {-1, -1}, {0, -1}}
			m := max(hw / 5, 1)
			cx := sx + hw / 2
			cy := sy + hh / 2
			ex := cx + dd[dir][0] * m
			ey := cy + dd[dir][1] * m
			alpha := u8(clamp(100 + abs(info.wind) * 25, 100, 230))
			map_draw_arrow(c, cx, cy, ex, ey, max(hw / 14, 1), [3]u8{225, 240, 255}, alpha)
		}
		if opt.power {
			hp_sum: i32 = 0
			for &ou in p.own_units {
				if ou.alive && ou.x == i32(xx) && ou.y == i32(yy) { hp_sum += ou.hp }
			}
			if hp_sum > 0 {
				a := u8(clamp(80 + hp_sum * 6, 80, 210))
				canvas_fill_hex(c, sx, sy, hw, hh, hch, 255, 185, 35, a)
			}
		}
	}

	for r := r0; r <= r1; r += 1 {
		yy := world_h - 1 - r
		sy := map_rect.y + int(f32(r * hch) - v.origin_y)
		if sy >= map_rect.y + map_rect.h || sy + hh <= map_rect.y { continue }
		x_lo := map_floor_i((v.origin_x - f32(yy) * f32(hw) * 0.5) / f32(hw)) - 2
		x_hi := map_ceil_i((v.origin_x + f32(map_rect.w) - f32(yy) * f32(hw) * 0.5) / f32(hw)) + 2
		if !xwrap {
			if x_lo < 0 { x_lo = 0 }
			if x_hi > world_w - 1 { x_hi = world_w - 1 }
		}
		if x_lo > x_hi { continue }
		for xx_raw := x_lo; xx_raw <= x_hi; xx_raw += 1 {
			xx := xx_raw
			if xwrap { xx = ((xx_raw % world_w) + world_w) % world_w }
			if xx < 0 || xx >= world_w { continue }
			sx := map_rect.x + int(f32(xx_raw * hw) + f32(yy) * f32(hw) * 0.5 - v.origin_x)
			if sx >= map_rect.x + map_rect.w || sx + hw <= map_rect.x { continue }
			info := engine.runtime_ui_cell_info(&g.rt, p, i32(xx), i32(yy))
			if !info.in_area {
				canvas_fill_hex(c, sx, sy, hw, hh, hch, 10, 14, 20, 255)
				continue
			}
			if !info.visible {
				canvas_fill_hex(c, sx, sy, hw, hh, hch, 17, 23, 34, 255)
				if hw >= 16 {
					canvas_fill_rect(c, sx + hw / 2, sy + hh / 2, 1, 1, 40, 52, 70, 255)
				}
				continue
			}
			// Terrain sprite from classic assets, fallback swatch if absent.
			img: ^Image = nil
			terr := ""
			if len(info.terrain_image) > 0 {
				img, _ = assets_get_image_fit(&app.assets, info.terrain_image, hw, hh)
				terr = info.terrain_image
			}
			if img == nil && len(info.terrain_name) > 0 {
				img, _ = assets_get_image_fit(&app.assets, info.terrain_name, hw, hh)
				terr = info.terrain_name
			}
			if img != nil {
				if img.width == 1 && img.height == 1 {
					rr, gg, bb, _, okp := image_pixel(img, 0, 0)
					if okp { canvas_fill_hex(c, sx, sy, hw, hh, hch, rr, gg, bb, 255) }
				} else {
					canvas_draw_image_hex(c, img, sx, sy, hw, hh, hch)
				}
			} else {
				fb := map_terrain_fallback_color(terr)
				canvas_fill_hex(c, sx, sy, hw, hh, hch, fb[0], fb[1], fb[2], 255)
			}
			draw_cell_overlays(c, app, p, opt, xx, yy, sx, sy, hw, hh, hch, info, xx, yy)
			if g.target_kind >= 0 {
				for &t in g.targets {
					if t.x == i32(xx) && t.y == i32(yy) {
						canvas_fill_hex(c, sx, sy, hw, hh, hch, 90, 220, 140, 64)
						canvas_stroke_hex(c, sx, sy, hw, hh, hch, 1, 130, 230, 160, 210)
						break
					}
				}
			}

			if opt.grid {
				canvas_stroke_hex(c, sx, sy, hw, hh, hch, 1, 190, 200, 214, 70)
			}
			if opt.coordinates && hw >= 16 && (hw >= 32 || (xx % 5 == 0 && yy % 5 == 0)) {
				label := fmt.tprintf("%d,%d", xx, yy)
				theme_text_clipped(c, Rect{x = sx, y = sy + hh / 2 - 4, w = hw, h = 12}, sx + 3, sy + hh / 2 - 4,
					label, Theme_Color{230, 235, 240, 140}, 1.0)
			}
			if opt.meridians && opt.meridian_interval > 0 {
				interval := max(int(opt.meridian_interval), 1)
				if xx % interval == 0 {
					map_draw_arrow(c, sx + hw / 2, sy + 2, sx + hw / 2, sy + hh - 2, 1, {240, 215, 120}, 90)
				}
			}
			if opt.feature_boundaries {
				// Compare against three forward neighbors sharing the right,
				// upper-right, and lower-right hex edges.
				nx := xx + 1
				if xwrap { nx = ((nx % world_w) + world_w) % world_w }
				ri := engine.runtime_ui_cell_info(&g.rt, p, i32(nx), i32(yy))
				if ri.in_area && ri.visible && ri.terrain_type != info.terrain_type {
					// shared right vertical edge (p1-p2)
					map_draw_arrow(c, sx + hw, sy + hh - hch, sx + hw, sy + hch, 1, {28, 18, 10}, 220)
				}
				if yy + 1 < world_h {
					ui := engine.runtime_ui_cell_info(&g.rt, p, i32(xx), i32(yy + 1))
					if ui.in_area && ui.visible && ui.terrain_type != info.terrain_type {
						// shared upper-right slanted edge (p0-p1)
						map_draw_arrow(c, sx + hw / 2, sy, sx + hw, sy + hh - hch, 1, {28, 18, 10}, 220)
					}
				}
				if yy - 1 >= 0 {
					nx2 := xx + 1
					if xwrap { nx2 = ((nx2 % world_w) + world_w) % world_w }
					di := engine.runtime_ui_cell_info(&g.rt, p, i32(nx2), i32(yy - 1))
					if di.in_area && di.visible && di.terrain_type != info.terrain_type {
						// shared lower-right slanted edge (p2-p3)
						map_draw_arrow(c, sx + hw, sy + hch, sx + hw / 2, sy + hh, 1, {28, 18, 10}, 220)
					}
				}
			}
		}
	}

	if opt.feature_names {
		for &f in features {
			if f.x < 0 || f.y < 0 { continue }
			sxw := f32(f.x) * f32(hw) + f32(f.y) * f32(hw) * 0.5
			syw := f32(world_h - 1 - int(f.y)) * f32(hch)
			tx := map_rect.x + int(sxw - v.origin_x)
			ty := map_rect.y + int(syw - v.origin_y)
			if rect_contains(map_rect, tx, ty) && len(f.name) > 0 {
				theme_text_clipped(c, map_rect, tx, ty + 1, f.name, Theme_Color{248, 232, 158, 210}, 1.0)
			}
		}
	}

	// Unit sprites with classic grouping boxes, nested occupants, emblems,
	// completeness/fadeout visuals, and transient combat blasts.
	sprites := engine.runtime_ui_unit_sprites(&g.rt, p)
	defer engine.runtime_ui_unit_sprites_destroy(sprites)
	tree := map_sprite_tree_build(sprites)
	defer map_sprite_tree_destroy(&tree)
	period := f32(world_w * hw)
	for i := 0; i < len(sprites); i += 1 {
		if tree.parent[i] >= 0 { continue }
		sp := &sprites[i]
		if sp.x < 0 || sp.y < 0 || int(sp.x) >= world_w || int(sp.y) >= world_h { continue }
		base_sx := f32(int(sp.x) * hw) + f32(int(sp.y)) * f32(hw) * 0.5
		k_lo := 0
		k_hi := 0
		if xwrap {
			k_lo = map_floor_i((v.origin_x - f32(hw) - base_sx) / period)
			k_hi = map_ceil_i((v.origin_x + f32(map_rect.w) + f32(hw) - base_sx) / period)
		} else {
			screen_x := base_sx
			if screen_x + f32(hw) < v.origin_x || screen_x > v.origin_x + f32(map_rect.w) { continue }
		}
		for kk := k_lo; kk <= k_hi; kk += 1 {
			copy_sx := base_sx + f32(kk) * period
			sx := map_rect.x + int(copy_sx - v.origin_x)
			sy := map_rect.y + int(f32(world_h - 1 - int(sp.y)) * f32(hch) - v.origin_y)
			if sx >= map_rect.x + map_rect.w || sx + hw <= map_rect.x ||
			   sy >= map_rect.y + map_rect.h || sy + hh <= map_rect.y { continue }
			usize := map_unit_size(hw)
			ubox := map_top_level_unit_box(hw, hh, usize, tree.stack_pos[i], tree.stack_count[i])
			map_draw_sprite_node(c, app, sprites, &tree, i,
				Rect{x = sx + ubox.x, y = sy + ubox.y, w = ubox.w, h = ubox.h}, map_rect)
			if opt.ai_info {
				sidx := engine.init_side_index_by_id(st, sp.side_id)
				if sidx >= 0 && engine.sc_side_has_ai(st, sidx) {
					canvas_fill_rect(c, sx, sy, hw, max(hh / 12, 2), 255, 225, 40, 230)
				}
			}
			if opt.unit_names && hw >= 16 && len(sp.name) > 0 {
				// Classic draw_unit_name places the unit proper name just to the
				// right of the cell, vertically centered.
				map_draw_unit_label(c, map_rect, sx + hw + 1, sy + hh / 2, sp.name)
			}
		}
	}
	map_draw_blasts(app, c, map_rect)
	canvas_pop_clip(c, old_clip)
}
