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

Map_Zoom_Levels := [9]int{8, 12, 16, 24, 32, 48, 64, 96, 128}

map_view_default :: proc() -> Map_View {
	return Map_View{tile_size = 24, zoom_idx = 3, origin_x = 0, origin_y = 0}
}

map_view_center_on :: proc(v: ^Map_View, rect: Rect, cx, cy: f32) {
	v.origin_x = cx * f32(v.tile_size) - f32(rect.w) * 0.5 + f32(v.tile_size) * 0.5
	v.origin_y = cy * f32(v.tile_size) - f32(rect.h) * 0.5 + f32(v.tile_size) * 0.5
}

map_view_clamp :: proc(v: ^Map_View, rect: Rect, world_w, world_h: int) {
	max_x := f32(world_w * v.tile_size) - f32(rect.w)
	max_y := f32(world_h * v.tile_size) - f32(rect.h)
	if max_x < 0 { max_x = 0 }
	if max_y < 0 { max_y = 0 }
	// Allow a small margin so maps smaller than the viewport remain centered.
	if f32(world_w * v.tile_size) <= f32(rect.w) {
		v.origin_x = (f32(world_w * v.tile_size) - f32(rect.w)) * 0.5
	} else if v.origin_x < 0 { v.origin_x = 0 }
	else if v.origin_x > max_x { v.origin_x = max_x }
	if f32(world_h * v.tile_size) <= f32(rect.h) {
		v.origin_y = (f32(world_h * v.tile_size) - f32(rect.h)) * 0.5
	} else if v.origin_y < 0 { v.origin_y = 0 }
	else if v.origin_y > max_y { v.origin_y = max_y }
}

map_view_zoom :: proc(v: ^Map_View, rect: Rect, delta: int) {
	old := v.tile_size
	ni := clamp(v.zoom_idx + delta, 0, len(Map_Zoom_Levels) - 1)
	if ni == v.zoom_idx { return }
	// Preserve viewport center while zooming.
	cx := v.origin_x + f32(rect.w) * 0.5
	cy := v.origin_y + f32(rect.h) * 0.5
	v.zoom_idx = ni
	v.tile_size = Map_Zoom_Levels[ni]
	scale := f32(v.tile_size) / f32(old)
	v.origin_x = cx * scale - f32(rect.w) * 0.5
	v.origin_y = cy * scale - f32(rect.h) * 0.5
}

map_view_pan :: proc(v: ^Map_View, dx, dy: int) {
	v.origin_x += f32(dx)
	v.origin_y += f32(dy)
}

map_view_tile_at :: proc(v: ^Map_View, rect: Rect, px, py: int) -> (x, y: i32, ok: bool) {
	if !rect_contains(rect, px, py) { return 0, 0, false }
	wx := f32(px - rect.x) + v.origin_x
	wy := f32(py - rect.y) + v.origin_y
	ts := f32(v.tile_size)
	if ts <= 0 { return 0, 0, false }
	x = i32(int(wx / ts) if wx >= 0 else int(wx / ts) - 1)
	y = i32(int(wy / ts) if wy >= 0 else int(wy / ts) - 1)
	return x, y, true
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


render_map_iso_to_canvas :: proc(app: ^UI_App, c: ^Canvas, map_rect: Rect) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	p := &g.proj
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
			if len(info.terrain_image) > 0 {
				img, _ = assets_get_image(&app.assets, info.terrain_image)
				terr = info.terrain_image
			}
			if img == nil && len(info.terrain_name) > 0 {
				img, _ = assets_get_image(&app.assets, info.terrain_name)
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
	defer delete(sprites)
	// Draw sorted by (x+y) back-to-front.
	for pass_sum := 0; pass_sum <= world_w + world_h; pass_sum += 1 {
		for &sp in sprites {
			if int(sp.x) < 0 || int(sp.y) < 0 || int(sp.x) >= world_w || int(sp.y) >= world_h { continue }
			if int(sp.x) + int(sp.y) != pass_sum { continue }
			sx, sy := map_iso_cell_center(map_rect, v, int(sp.x), int(sp.y), world_h)
			if sx + tile < map_rect.x || sx - tile > map_rect.x + map_rect.w ||
			   sy + tile < map_rect.y || sy - tile > map_rect.y + map_rect.h { continue }
			img: ^Image = nil
			if len(sp.image_name) > 0 { img, _ = assets_get_image(&app.assets, sp.image_name) }
			if img == nil && len(sp.utype_name) > 0 { img, _ = assets_get_image(&app.assets, sp.utype_name) }
			s := max(tile * 2, 16)
			bx := sx - s / 2
			by := sy - s + th / 2
			if img != nil {
				canvas_draw_image_scaled(c, img, bx, by, s, s)
			} else {
				col := map_side_color(sp.side_id)
				inset := max(s / 4, 1)
				canvas_fill_rect(c, bx + inset, by + inset, s - inset * 2, s - inset * 2, col[0], col[1], col[2], 255)
			}
			if sp.is_own && sp.uid == g.selected_unit {
				canvas_stroke_rect(c, bx, by, s, s, 2, 235, 205, 70, 255)
			}
			if opt.unit_names && len(sp.utype_name) > 0 {
				theme_text_clipped(c, map_rect, sx - 10, by - 10, sp.utype_name, Theme_Color{235, 240, 248, 230}, 1.0)
			}
		}
	}
	canvas_pop_clip(c, old_clip)
}

render_map_to_canvas :: proc(
	app: ^UI_App,
	c: ^Canvas,
	map_rect: Rect,
) {
	g := &app.game
	if !g.has_rt || !g.proj_valid { return }
	p := &g.proj
	st := &g.rt.st
	v := &g.mapview
	opt := &g.options
	if opt.isometric {
		render_map_iso_to_canvas(app, c, map_rect)
		return
	}
	tile := v.tile_size
	if tile <= 0 { return }
	world_w := int(p.geometry.width)
	world_h := int(p.geometry.height)

	old_clip := canvas_push_clip(c, map_rect)
	// Background.
	theme_fill(c, map_rect, Theme_Color{10, 14, 20, 255})

	// Determine visible cell range.
	x0 := max(0, int(v.origin_x / f32(tile)) - 1)
	y0 := max(0, int(v.origin_y / f32(tile)) - 1)
	x1 := min(world_w, int((v.origin_x + f32(map_rect.w)) / f32(tile)) + 2)
	y1 := min(world_h, int((v.origin_y + f32(map_rect.h)) / f32(tile)) + 2)

	features := engine.runtime_ui_feature_list(&g.rt)
	defer delete(features)

	for yy := y0; yy < y1; yy += 1 {
		for xx := x0; xx < x1; xx += 1 {
			tx := map_rect.x + int(f32(xx * tile) - v.origin_x)
			ty := map_rect.y + int(f32(yy * tile) - v.origin_y)
			info := engine.runtime_ui_cell_info(&g.rt, p, i32(xx), i32(yy))
			if !info.in_area {
				canvas_fill_rect(c, tx, ty, tile, tile, 10, 14, 20, 255)
				continue
			}
			if !info.visible {
				// Fog / unseen terrain.
				canvas_fill_rect(c, tx, ty, tile, tile, 17, 23, 34, 255)
				if tile >= 16 {
					canvas_fill_rect(c, tx + tile / 2, ty + tile / 2, 1, 1, 40, 52, 70, 255)
				}
				continue
			}
			// Terrain sprite from classic assets, fallback swatch if absent.
			img: ^Image = nil
			terr := ""
			if len(info.terrain_image) > 0 {
				img, _ = assets_get_image(&app.assets, info.terrain_image)
				terr = info.terrain_image
			}
			if img == nil && len(info.terrain_name) > 0 {
				img, _ = assets_get_image(&app.assets, info.terrain_name)
				terr = info.terrain_name
			}
			if img != nil {
				if img.width == 1 && img.height == 1 {
					r, gg, b, _, ok := image_pixel(img, 0, 0)
					if ok { canvas_fill_rect(c, tx, ty, tile, tile, r, gg, b, 255) }
				} else {
					canvas_draw_image_scaled(c, img, tx, ty, tile, tile)
				}
			} else {
				fb := map_terrain_fallback_color(terr)
				canvas_fill_rect(c, tx, ty, tile, tile, fb[0], fb[1], fb[2], 255)
			}
			// Overlays clipped to tile rect.
			old := canvas_push_clip(c, Rect{x = tx, y = ty, w = tile, h = tile})
			if opt.coverage {
				if info.covered { canvas_fill_rect(c, tx, ty, tile, tile, 90, 150, 235, 28) }
				else { canvas_fill_rect(c, tx, ty, tile, tile, 20, 30, 60, 60) }
			}
			if opt.elevations {
				el := max(info.elevation, 0)
				level := clamp(f32(el) / 3000.0, 0.0, 1.0)
				rr := u8(40 + int(160 * level))
				gg := u8(170 - int(60 * level))
				bb := u8(190 - int(110 * level))
				canvas_fill_rect(c, tx, ty, tile, tile, rr, gg, bb, 110)
				interval := max(opt.contour_interval, 1)
				if info.elevation > 0 && (info.elevation / interval) % 2 == 0 {
					canvas_fill_rect(c, tx, ty, tile, 1, 30, 30, 30, 100)
				}
			}
			if opt.lighting {
				// Sun-centered daylight/night approximation using projected geometry.
				dx := f32(xx) - f32(p.geometry.sunx)
				dy := f32(yy) - f32(p.geometry.suny)
				dist := abs(dx) + abs(dy)
				if dist > f32(max(p.geometry.halfwidth, p.geometry.halfheight)) {
					canvas_fill_rect(c, tx, ty, tile, tile, 10, 20, 64, 115)
				} else {
					canvas_fill_rect(c, tx, ty, tile, tile, 255, 240, 170, 18)
				}
			}
			if opt.people && info.has_people {
				canvas_fill_rect(c, tx, ty, tile, tile, 245, 220, 70, 75)
				if tile >= 8 {
					d := max(tile / 8, 1)
					canvas_fill_rect(c, tx + tile / 2 - d, ty + tile / 2 - d, d * 2, d * 2, 90, 50, 20, 210)
				}
			}
			if opt.control && info.has_control {
				cc := map_side_color(info.control_side)
				canvas_fill_rect(c, tx, ty, tile, tile, cc[0], cc[1], cc[2], 90)
			}
			if opt.temperature {
				t := clamp(f32(info.temperature) / 100.0 + 0.5, 0.0, 1.0)
				rr := u8(30 + int(210 * t))
				gg := u8(100 + int(80 * (1.0 - abs(t * 2.0 - 1.0))))
				bb := u8(220 - int(170 * t))
				canvas_fill_rect(c, tx, ty, tile, tile, rr, gg, bb, 85)
			}
			if opt.clouds && info.clouds > 0 {
				alpha := u8(min(60 + info.clouds * 12, 150))
				canvas_fill_rect(c, tx, ty, tile, tile, 242, 247, 255, alpha)
			}
			if opt.winds && info.wind != 0 && tile >= 8 {
				// Presentation arrow: direction derived from cell+wind sample;
				// wind strength modulates alpha/thickness.
				dir := ((xx + yy + int(info.wind)) % 6 + 6) % 6
				// 6 hex directions.
				dd := [6][2]int{{1, 0}, {1, 1}, {0, 1}, {-1, 0}, {-1, -1}, {0, -1}}
				m := max(tile / 5, 1)
				cx := tx + tile / 2
				cy := ty + tile / 2
				ex := cx + dd[dir][0] * m
				ey := cy + dd[dir][1] * m
				alpha := u8(clamp(100 + abs(info.wind) * 25, 100, 230))
				map_draw_arrow(c, cx, cy, ex, ey, max(tile / 14, 1), [3]u8{225, 240, 255}, alpha)
			}
			if opt.power {
				// Sum own unit HP in this cell from projection.
				hp_sum: i32 = 0
				for &ou in p.own_units {
					if ou.alive && ou.x == i32(xx) && ou.y == i32(yy) { hp_sum += ou.hp }
				}
				if hp_sum > 0 {
					a := u8(clamp(80 + hp_sum * 6, 80, 210))
					canvas_fill_rect(c, tx, ty, tile, tile, 255, 185, 35, a)
				}
			}
			canvas_pop_clip(c, old)

			if opt.grid {
				ol := [4]u8{190, 200, 214, 70}
				canvas_fill_rect(c, tx, ty, tile, 1, ol[0], ol[1], ol[2], ol[3])
				canvas_fill_rect(c, tx, ty, 1, tile, ol[0], ol[1], ol[2], ol[3])
			}
			if opt.coordinates && tile >= 16 && (tile >= 32 || (xx % 5 == 0 && yy % 5 == 0)) {
				label := fmt.tprintf("%d,%d", xx, yy)
				theme_text_clipped(c, Rect{x = tx, y = ty, w = tile, h = tile}, tx + 1, ty + 1, label, Theme_Color{230, 235, 240, 140}, 1.0)
			}
			if opt.meridians && opt.meridian_interval > 0 {
				interval := int(opt.meridian_interval)
				if interval < 1 { interval = 1 }
				if xx % interval == 0 {
					canvas_fill_rect(c, tx, ty, 1, tile, 240, 215, 120, 90)
				}
			}
		}
	}

	// Feature boundaries and names.
	if opt.feature_boundaries {
		for yy := y0; yy < y1; yy += 1 {
			for xx := x0; xx < x1; xx += 1 {
				info := engine.runtime_ui_cell_info(&g.rt, p, i32(xx), i32(yy))
				if !info.visible { continue }
				tx := map_rect.x + int(f32(xx * tile) - v.origin_x)
				ty := map_rect.y + int(f32(yy * tile) - v.origin_y)
				if xx + 1 < world_w {
					ri := engine.runtime_ui_cell_info(&g.rt, p, i32(xx + 1), i32(yy))
					if ri.visible && ri.terrain_type != info.terrain_type {
						canvas_fill_rect(c, tx + tile - 1, ty, 1, tile, 28, 18, 10, 220)
					}
				}
				if yy + 1 < world_h {
					bi := engine.runtime_ui_cell_info(&g.rt, p, i32(xx), i32(yy + 1))
					if bi.visible && bi.terrain_type != info.terrain_type {
						canvas_fill_rect(c, tx, ty + tile - 1, tile, 1, 28, 18, 10, 220)
					}
				}
			}
		}
	}
	if opt.feature_names {
		for &f in features {
			if f.x < 0 || f.y < 0 { continue }
			tx := map_rect.x + int(f32(int(f.x) * tile) - v.origin_x)
			ty := map_rect.y + int(f32(int(f.y) * tile) - v.origin_y)
			if rect_contains(map_rect, tx, ty) && len(f.name) > 0 {
				theme_text_clipped(c, map_rect, tx, ty + 1, f.name, Theme_Color{248, 232, 158, 210}, 1.0)
			}
		}
	}

	// Unit sprites.
	sprites := engine.runtime_ui_unit_sprites(&g.rt, p)
	defer delete(sprites)
	for &sp in sprites {
		if sp.x < 0 || sp.y < 0 || int(sp.x) >= world_w || int(sp.y) >= world_h { continue }
		if sp.x < i32(x0 - 1) || sp.x > i32(x1 + 1) || sp.y < i32(y0 - 1) || sp.y > i32(y1 + 1) { continue }
		tx := map_rect.x + int(f32(int(sp.x) * tile) - v.origin_x)
		ty := map_rect.y + int(f32(int(sp.y) * tile) - v.origin_y)
		img: ^Image = nil
		if len(sp.image_name) > 0 { img, _ = assets_get_image(&app.assets, sp.image_name) }
		if img == nil && len(sp.utype_name) > 0 { img, _ = assets_get_image(&app.assets, sp.utype_name) }
		if img != nil && tile >= 12 {
			canvas_draw_image_scaled(c, img, tx, ty, tile, tile)
		} else {
			// Small zoom / missing asset fallback: side-colored marker.
			col := map_side_color(sp.side_id)
			inset := max(tile / 4, 1)
			side := max(tile - inset * 2, 2)
			canvas_fill_rect(c, tx + inset, ty + inset, side, side, col[0], col[1], col[2], 255)
		}
		if sp.is_own && tile >= 16 {
			// Subtle green completion marker on own units.
			canvas_fill_rect(c, tx + 1, ty + tile - 2, tile - 2, 1, 108, 214, 142, 160)
		}
		if opt.ai_info {
			sidx := engine.init_side_index_by_id(st, sp.side_id)
			if sidx >= 0 && engine.sc_side_has_ai(st, sidx) {
				canvas_fill_rect(c, tx, ty, tile, 2, 255, 225, 40, 230)
			}
		}
		if opt.unit_names && tile >= 16 && len(sp.utype_name) > 0 {
			theme_text_clipped(c, map_rect, tx + 1, ty + tile - 9, sp.utype_name, Theme_Color{235, 240, 248, 230}, 1.0)
		}
		if sp.is_own && sp.uid == g.selected_unit {
			canvas_stroke_rect(c, tx, ty, tile, tile, 2, 235, 205, 70, 255)
		}
	}

	canvas_pop_clip(c, old_clip)
}
