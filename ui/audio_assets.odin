package ui

// Classic AIFF/AIFC sound-asset decoding for optional audio playback.
// Supports the historical uncompressed 8-bit AIFF/PCM assets and the AIFC
// MACE 3:1 ("MAC3") codec used by the classic sounds/*.aif set. Decoded output
// is resampled to the preview's mono S16 playback rate and scaled by the
// persisted volume preference; headless paths never load audio.
//
// MACE 3:1 tables/algorithm follow the classic Macintosh audio codec
// description (as implemented by FFmpeg's mace.c, LGPL-2.1+).

import "core:math"
import "core:os"
import "core:strings"

AUDIO_PLAYBACK_RATE :: 22050

@(rodata)
AUDIO_MACE_TAB1 := [8]i16{
	-13, 8, 76, 222, 222, 76, 8, -13,
}

@(rodata)
AUDIO_MACE_TAB3 := [4]i16{
	-18, 140, 140, -18,
}

@(rodata)
AUDIO_MACE_TAB2 := [512]i16{
	37, 116, 206, 330, 39, 121, 216, 346, 41, 127, 225, 361,
	42, 132, 235, 377, 44, 137, 245, 392, 46, 144, 256, 410,
	48, 150, 267, 428, 51, 157, 280, 449, 53, 165, 293, 470,
	55, 172, 306, 490, 58, 179, 319, 511, 60, 187, 333, 534,
	63, 195, 348, 557, 66, 205, 364, 583, 69, 214, 380, 609,
	72, 223, 396, 635, 75, 233, 414, 663, 79, 244, 433, 694,
	82, 254, 453, 725, 86, 265, 472, 756, 90, 278, 495, 792,
	94, 290, 516, 826, 98, 303, 538, 862, 102, 316, 562, 901,
	107, 331, 588, 942, 112, 345, 614, 983, 117, 361, 641, 1027,
	122, 377, 670, 1074, 127, 394, 701, 1123, 133, 411, 732, 1172,
	139, 430, 764, 1224, 145, 449, 799, 1280, 152, 469, 835, 1337,
	159, 490, 872, 1397, 166, 512, 911, 1459, 173, 535, 951, 1523,
	181, 558, 993, 1590, 189, 584, 1038, 1663, 197, 610, 1085, 1738,
	206, 637, 1133, 1815, 215, 665, 1183, 1895, 225, 695, 1237, 1980,
	235, 726, 1291, 2068, 246, 759, 1349, 2161, 257, 792, 1409, 2257,
	268, 828, 1472, 2357, 280, 865, 1538, 2463, 293, 903, 1606, 2572,
	306, 944, 1678, 2688, 319, 986, 1753, 2807, 334, 1030, 1832, 2933,
	349, 1076, 1914, 3065, 364, 1124, 1999, 3202, 380, 1174, 2088, 3344,
	398, 1227, 2182, 3494, 415, 1281, 2278, 3649, 434, 1339, 2380, 3811,
	453, 1398, 2486, 3982, 473, 1461, 2598, 4160, 495, 1526, 2714, 4346,
	517, 1594, 2835, 4540, 540, 1665, 2961, 4741, 564, 1740, 3093, 4953,
	589, 1818, 3232, 5175, 615, 1898, 3375, 5405, 643, 1984, 3527, 5647,
	671, 2072, 3683, 5898, 701, 2164, 3848, 6161, 733, 2261, 4020, 6438,
	766, 2362, 4199, 6724, 800, 2467, 4386, 7024, 836, 2578, 4583, 7339,
	873, 2692, 4786, 7664, 912, 2813, 5001, 8008, 952, 2938, 5223, 8364,
	995, 3070, 5457, 8739, 1039, 3207, 5701, 9129, 1086, 3350, 5956, 9537,
	1134, 3499, 6220, 9960, 1185, 3655, 6497, 10404, 1238, 3818, 6788, 10869,
	1293, 3989, 7091, 11355, 1351, 4166, 7407, 11861, 1411, 4352, 7738, 12390,
	1474, 4547, 8084, 12946, 1540, 4750, 8444, 13522, 1609, 4962, 8821, 14126,
	1680, 5183, 9215, 14756, 1756, 5415, 9626, 15415, 1834, 5657, 10057, 16104,
	1916, 5909, 10505, 16822, 2001, 6173, 10975, 17574, 2091, 6448, 11463, 18356,
	2184, 6736, 11974, 19175, 2282, 7037, 12510, 20032, 2383, 7351, 13068, 20926,
	2490, 7679, 13652, 21861, 2601, 8021, 14260, 22834, 2717, 8380, 14897, 23854,
	2838, 8753, 15561, 24918, 2965, 9144, 16256, 26031, 3097, 9553, 16982, 27193,
	3236, 9979, 17740, 28407, 3380, 10424, 18532, 29675, 3531, 10890, 19359, 31000,
	3688, 11375, 20222, 32382, 3853, 11883, 21125, 32767, 4025, 12414, 22069, 32767,
	4205, 12967, 23053, 32767, 4392, 13546, 24082, 32767, 4589, 14151, 25157, 32767,
	4793, 14783, 26280, 32767, 5007, 15442, 27452, 32767, 5231, 16132, 28678, 32767,
	5464, 16851, 29957, 32767, 5708, 17603, 31294, 32767, 5963, 18389, 32691, 32767,
	6229, 19210, 32767, 32767, 6507, 20067, 32767, 32767, 6797, 20963, 32767, 32767,
	7101, 21899, 32767, 32767, 7418, 22876, 32767, 32767, 7749, 23897, 32767, 32767,
	8095, 24964, 32767, 32767, 8456, 26078, 32767, 32767, 8833, 27242, 32767, 32767,
	9228, 28457, 32767, 32767, 9639, 29727, 32767, 32767,
}

@(rodata)
AUDIO_MACE_TAB4 := [256]i16{
	64, 216, 67, 226, 70, 236, 74, 246, 77, 257, 80, 268,
	84, 280, 88, 294, 92, 307, 96, 321, 100, 334, 104, 350,
	109, 365, 114, 382, 119, 399, 124, 416, 130, 434, 136, 454,
	142, 475, 148, 495, 155, 519, 162, 541, 169, 564, 176, 590,
	185, 617, 193, 644, 201, 673, 210, 703, 220, 735, 230, 767,
	240, 801, 251, 838, 262, 876, 274, 914, 286, 955, 299, 997,
	312, 1041, 326, 1089, 341, 1138, 356, 1188, 372, 1241, 388, 1297,
	406, 1354, 424, 1415, 443, 1478, 462, 1544, 483, 1613, 505, 1684,
	527, 1760, 551, 1838, 576, 1921, 601, 2007, 628, 2097, 656, 2190,
	686, 2288, 716, 2389, 748, 2496, 781, 2607, 816, 2724, 853, 2846,
	891, 2973, 930, 3104, 972, 3243, 1016, 3389, 1061, 3539, 1108, 3698,
	1158, 3862, 1209, 4035, 1264, 4216, 1320, 4403, 1379, 4599, 1441, 4806,
	1505, 5019, 1572, 5244, 1642, 5477, 1715, 5722, 1792, 5978, 1872, 6245,
	1955, 6522, 2043, 6813, 2134, 7118, 2229, 7436, 2329, 7767, 2432, 8114,
	2541, 8477, 2655, 8854, 2773, 9250, 2897, 9663, 3026, 10094, 3162, 10546,
	3303, 11016, 3450, 11508, 3604, 12020, 3765, 12556, 3933, 13118, 4108, 13703,
	4292, 14315, 4483, 14953, 4683, 15621, 4892, 16318, 5111, 17046, 5339, 17807,
	5577, 18602, 5826, 19433, 6086, 20300, 6358, 21205, 6642, 22152, 6938, 23141,
	7248, 24173, 7571, 25252, 7909, 26380, 8262, 27557, 8631, 28786, 9016, 30072,
	9419, 31413, 9839, 32767, 10278, 32767, 10737, 32767, 11216, 32767, 11717, 32767,
	12240, 32767, 12786, 32767, 13356, 32767, 13953, 32767, 14576, 32767, 15226, 32767,
	15906, 32767, 16615, 32767,
}


Audio_Mace_State :: struct {
	idx:   i32,
	level: i32,
}

audio_mace_clip :: proc(n: i32) -> i32 {
	if n > 32767 { return 32767 }
	if n < -32768 { return -32767 }
	return n
}

audio_mace_table :: proc(tab_idx: int, index: int) -> (tab1: i32, tab2_off: int, stride: int, ok: bool) {
	switch tab_idx {
	case 0, 2:
		if index < 0 || index >= len(AUDIO_MACE_TAB1) { return 0, 0, 0, false }
		tab1 = i32(AUDIO_MACE_TAB1[index])
		return tab1, 0, 4, true
	case 1:
		if index < 0 || index >= len(AUDIO_MACE_TAB3) { return 0, 0, 0, false }
		tab1 = i32(AUDIO_MACE_TAB3[index])
		return tab1, 0, 2, true
	}
	return 0, 0, 0, false
}

audio_mace_tab2_value :: proc(tab_idx: int, flat_idx: int) -> i32 {
	switch tab_idx {
	case 1:
		if flat_idx < 0 || flat_idx >= len(AUDIO_MACE_TAB4) { return 0 }
		return i32(AUDIO_MACE_TAB4[flat_idx])
	case 0, 2:
		if flat_idx < 0 || flat_idx >= len(AUDIO_MACE_TAB2) { return 0 }
		return i32(AUDIO_MACE_TAB2[flat_idx])
	}
	return 0
}

audio_mace_read_table :: proc(st: ^Audio_Mace_State, val: u8, tab_idx: int) -> i32 {
	stride := 4 if tab_idx != 1 else 2
	base := ((st.idx & 0x7f0) >> 4) * i32(stride)
	current: i32
	if int(val) < stride {
		current = audio_mace_tab2_value(tab_idx, int(base + i32(val)))
	} else {
		current = -1 - audio_mace_tab2_value(tab_idx, int(base + i32(2 * stride - int(val) - 1)))
	}
	tab1, _, _, ok := audio_mace_table(tab_idx, int(val))
	if !ok { return 0 }
	st.idx = st.idx + tab1 - (st.idx >> 5)
	if st.idx < 0 { st.idx = 0 }
	return current
}

audio_mace_chomp3 :: proc(st: ^Audio_Mace_State, val: u8, tab_idx: int) -> i16 {
	current := audio_mace_read_table(st, val, tab_idx)
	current = audio_mace_clip(current + st.level)
	st.level = current - (current >> 3)
	// QT_8S_2_16S: replicate the signed 8-bit sample into both halves.
	out := (current & 0xFF00) | ((current >> 8) & 0xFF)
	return i16(out)
}

audio_decode_mace3 :: proc(data: []u8) -> []i16 {
	if len(data) < 2 { return nil }
	// Each pair of compressed bytes expands to six 16-bit samples.
	pairs := len(data) / 2
	out := make([]i16, pairs * 6)
	st := Audio_Mace_State{}
	oi := 0
	for p in 0 ..< pairs {
		for k in 0 ..< 2 {
			pkt := data[p * 2 + k]
			vals := [3]u8{pkt & 7, (pkt >> 3) & 3, pkt >> 5}
			for l in 0 ..< 3 {
				out[oi] = audio_mace_chomp3(&st, vals[l], l)
				oi += 1
			}
		}
	}
	return out
}

audio_be16 :: proc(data: []u8, off: int) -> u16 {
	if off + 2 > len(data) { return 0 }
	return (u16(data[off]) << 8) | u16(data[off + 1])
}

audio_be32 :: proc(data: []u8, off: int) -> u32 {
	if off + 4 > len(data) { return 0 }
	return (u32(data[off]) << 24) | (u32(data[off + 1]) << 16) |
		(u32(data[off + 2]) << 8) | u32(data[off + 3])
}

audio_parse_extended_f80 :: proc(b: []u8) -> f32 {
	if len(b) < 10 { return 0 }
	exp := (u16(b[0] & 0x7f) << 8) | u16(b[1])
	sign := (b[0] & 0x80) != 0
	mant := u64(b[2]) << 56 | u64(b[3]) << 48 | u64(b[4]) << 40 | u64(b[5]) << 32 |
		u64(b[6]) << 24 | u64(b[7]) << 16 | u64(b[8]) << 8 | u64(b[9])
	if exp == 0 && mant == 0 { return 0 }
	v := math.ldexp(f64(mant), int(exp) - 16383 - 63)
	if sign { v = -v }
	return f32(v)
}

// Decode a single-channel classic AIFF/AIFC PCM or MAC3 buffer. Returns owned
// S16 samples at the file's native sample rate.
audio_decode_aiff :: proc(data: []u8) -> (samples: []i16, rate: f32, ok: bool) {
	if len(data) < 12 { return nil, 0, false }
	if string(data[0:4]) != "FORM" { return nil, 0, false }
	form := string(data[8:12])
	if form != "AIFF" && form != "AIFC" { return nil, 0, false }
	channels := 0
	bits := 0
	compression := "NONE"
	comm_found := false
	ssnd_off := -1
	ssnd_len := 0
	pos := 12
	for pos + 8 <= len(data) {
		cid := string(data[pos:pos + 4])
		sz := int(audio_be32(data, pos + 4))
		payload := pos + 8
		if payload + sz > len(data) { sz = len(data) - payload }
		if cid == "COMM" && sz >= 18 {
			channels = int(audio_be16(data, payload))
			bits = int(audio_be16(data, payload + 6))
			rate = audio_parse_extended_f80(data[payload + 8:payload + 18])
			if form == "AIFC" && sz >= 22 {
				compression = string(data[payload + 18:payload + 22])
			}
			comm_found = true
		} else if cid == "SSND" && sz >= 8 {
			off := int(audio_be32(data, payload))
			ssnd_off = payload + 8 + off
			ssnd_len = sz - 8 - off
		}
		pos = payload + sz + (sz & 1)
	}
	if !comm_found || ssnd_off < 0 || channels != 1 || bits != 8 || rate <= 0 {
		return nil, 0, false
	}
	if ssnd_off < 0 || ssnd_off >= len(data) { return nil, 0, false }
	payload_end := ssnd_off + ssnd_len
	if payload_end > len(data) { payload_end = len(data) }
	payload := data[ssnd_off:payload_end]
	if compression == "MAC3" {
		out := audio_decode_mace3(payload)
		if len(out) == 0 { return nil, 0, false }
		return out, rate, true
	}
	if compression != "NONE" && compression != "" { return nil, 0, false }
	out := make([]i16, len(payload))
	for b, i in payload {
		out[i] = i16(i32(i8(b)) * 256)
	}
	return out, rate, true
}

// Resample mono S16 audio to the preview playback rate and apply 0..100 volume.
audio_render_pcm :: proc(src: []i16, src_rate: f32, volume: int, dst_rate: int = AUDIO_PLAYBACK_RATE) -> []i16 {
	if len(src) == 0 || src_rate <= 0 || dst_rate <= 0 { return nil }
	vol := clamp(volume, 0, 100)
	dst_n := int(math.round(f64(len(src)) * f64(dst_rate) / f64(src_rate)))
	if dst_n < 1 { dst_n = 1 }
	out := make([]i16, dst_n)
	if vol == 0 { return out }
	for i in 0 ..< dst_n {
		pos := f64(i) * f64(src_rate) / f64(dst_rate)
		idx := int(pos)
		frac := pos - f64(idx)
		a := i32(src[idx]) if idx < len(src) else i32(src[len(src) - 1])
		b := i32(src[idx + 1]) if idx + 1 < len(src) else a
		v := f64(a) + (f64(b) - f64(a)) * frac
		v *= f64(vol) / 100.0
		iv := i32(math.round(v))
		if iv > 32767 { iv = 32767 } else if iv < -32768 { iv = -32768 }
		out[i] = i16(iv)
	}
	return out
}

audio_valid_cue_name :: proc(name: string) -> bool {
	if len(name) == 0 { return false }
	for c in name {
		if c == '/' || c == '\\' || c == '.' { return false }
	}
	return true
}

// Load, decode, resample, and scale a classic cue from <sounds_root>/<name>.aif.
audio_load_cue :: proc(sounds_root, name: string, volume: int) -> (samples: []i16, ok: bool) {
	if !audio_valid_cue_name(name) { return nil, false }
	fname := strings.concatenate({name, ".aif"})
	defer delete(fname)
	path, perr := os.join_path({sounds_root, fname}, context.allocator)
	if perr != nil { return nil, false }
	defer delete(path)
	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil { return nil, false }
	defer delete(data)
	raw, rate, dok := audio_decode_aiff(data)
	if !dok { return nil, false }
	defer delete(raw)
	out := audio_render_pcm(raw, rate, volume)
	if len(out) == 0 { return nil, false }
	return out, true
}
