package engine

import "core:testing"

@(test)
m15_runtime_options_variants_world_and_side_setup :: proc(t: ^testing.T) {
	opts := Runtime_Options{}
	rt, err := runtime_init_with_options("lib", "duel", 12345, opts, false)
	testing.expect_value(t, err, "")
	runtime_destroy(&rt)

	opts2 := Runtime_Options{}
	ov := [1]Variant_Override{{name = "see-all", value = false}}
	opts2.variant_overrides = ov[:]
	rt2, err2 := runtime_init_with_options("lib", "ww2-42", 12345, opts2, false)
	testing.expect_value(t, err2, "")
	runtime_destroy(&rt2)

	opts3 := Runtime_Options{has_world_override = true, world_override = {30, 20, 120}}
	rt3, err3 := runtime_init_with_options("lib", "standard", 12345, opts3, false)
	testing.expect_value(t, err3, "")
	testing.expect_value(t, rt3.st.area.width, i32(30))
	testing.expect_value(t, rt3.st.area.height, i32(20))
	_, _ = runtime_net_prepare_start(&rt3)
	id, aerr := runtime_setup_add_side(&rt3, "Testland", "flag-france", "mplayer")
	testing.expect_value(t, aerr, "")
	testing.expect(t, id > 0)
	cerr := runtime_setup_configure_side(&rt3, id, "Testland", "mplayer")
	testing.expect_value(t, cerr, "")
	runtime_destroy(&rt3)
}
