package gdl

import "core:strings"
import "core:testing"

@(test)
m14_gdl_inspect_and_canonical_roundtrip :: proc(t: ^testing.T) {
	res := gdl_inspect_file("lib/duel.g")
	defer gdl_inspect_result_destroy(&res)
	testing.expect_value(t, res.err, "")
	testing.expect(t, strings.contains(res.summary, "forms=10 "))
	testing.expect(t, strings.contains(res.summary, "max-depth=6 "))
	testing.expect(t, strings.contains(res.summary, "malformed=0"))
	testing.expect(t, strings.contains(res.canonical, "(game-module \"duel\""))

	parsed := parse_source("canonical", res.canonical)
	defer parsed_source_destroy(&parsed)
	testing.expect_value(t, len(parsed.diagnostics), 0)
	st2 := gdl_stats_parsed(&parsed)
	st1 := gdl_stats_parsed(&parsed)
	testing.expect_value(t, st2.forms, 10)
	testing.expect_value(t, st2.atoms, 77)
	testing.expect_value(t, st1.forms, 10)

	bad := gdl_inspect_file("out/mercurius/tmp/does-not-exist-m14.g")
	defer gdl_inspect_result_destroy(&bad)
	testing.expect(t, len(bad.err) > 0)
}

@(test)
m14_imf_inspect_and_canonical_roundtrip :: proc(t: ^testing.T) {
	res := imf_inspect_file("lib/ancient.imf")
	defer imf_inspect_result_destroy(&res)
	testing.expect_value(t, res.err, "")
	testing.expect(t, strings.contains(res.summary, "forms=92 "))
	testing.expect(t, strings.contains(res.summary, "families=88 "))
	testing.expect(t, strings.contains(res.summary, "images=92 "))
	testing.expect(t, strings.contains(res.summary, "valid=1"))
	testing.expect(t, strings.contains(res.canonical, "(imf \"ancient-colonizer\""))

	canon2, stats, err := imf_canonicalize_text("canon", res.canonical)
	testing.expect_value(t, err, "")
	testing.expect_value(t, stats.forms, 92)
	testing.expect_value(t, stats.images, 92)
	testing.expect_value(t, canon2, res.canonical)
	delete(canon2)

	colors := imf_inspect_file("lib/colors.imf")
	defer imf_inspect_result_destroy(&colors)
	testing.expect_value(t, colors.err, "")
	testing.expect(t, strings.contains(colors.summary, "forms=115 "))
	testing.expect(t, strings.contains(colors.summary, "images=115 "))
}

@(test)
m14_imf_malformed_and_fuzz_rejection :: proc(t: ^testing.T) {
	cases := [?]string{
		`(imf "bad name" ((1 1) 0 0 0))`,
		`(imf "x" ((0 5) 0 0 0))`,
		`(imf "x" ((8 8) (color (frobnicate 1) "00")))`,
		`(imf "x" ((8 8) (color (pixel-size 3) "00")))`,
		`(imf "x" ((8 8) (color (pixel-size 1) "0g")))`,
		`(foo "x")`,
		`(imf "x" ((8 8) (blarg 1)))`,
		`(imf "x" ((8 8) (embed-at -1 2)))`,
		`(imf "x" ((8 8) (hexgrid 100 100)))`,
		`(imf "x" ((8 8) (notes)))`,
		`(imf "x" ((8 8) (fake-family-prop 1)))`,
		`(imf "x" ((8 8) (file "f.gif"`,
		`(imf x ((8 8) (file "f.gif")))`,
		`(imf "x" 5)`,
	}
	for c in cases {
		_, err := imf_validate_source("case", c)
		testing.expect(t, len(err) > 0)
		delete(err)
	}
	// Deterministic pseudo-random fuzz: no crashes regardless of diagnostics.
	seed: u64 = 88172645463325252
	alphabet := "()\" abcdef0123\n\t|;'#"
	buf: [96]u8
	for iter := 0; iter < 200; iter += 1 {
		seed = seed ~ (seed << 13); seed = seed ~ (seed >> 7); seed = seed ~ (seed << 17)
		n := int(seed % 64)
		for i := 0; i < n; i += 1 {
			seed = seed ~ (seed << 13); seed = seed ~ (seed >> 7); seed = seed ~ (seed << 17)
			buf[i] = alphabet[int(seed % u64(len(alphabet)))]
		}
		text := string(buf[:n])
		parsed := parse_source("fuzz", text)
		stats := gdl_stats_parsed(&parsed)
		testing.expect(t, stats.forms >= 0)
		parsed_source_destroy(&parsed)
		_, err := imf_validate_source("fuzz", text)
		if len(err) > 0 { delete(err) }
	}
}
