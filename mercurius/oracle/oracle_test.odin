package oracle

import "core:strings"
import "core:testing"

@(test)
canonical_save_drops_only_documented_runtime_fields :: proc(t: ^testing.T) {
	a := `
(game-module "duel" (title "Duel") (filename "tmp-a.xcq"))
(set elapsed-real-time 17)
(set zz-run-serial-number 4)
(set run-serial-number 9)
(set turn 2)
(set custom-state 42)
(table hit-chance (tank tank 100))
(side 1 (name "One"))
`
	b := `
(game-module "duel" (title "Duel") (filename "/tmp/other-path.xcq"))
(set elapsed-real-time 999)
(set zz-run-serial-number 100)
(set run-serial-number 123)
(set turn 2)
(set custom-state 42)
(table hit-chance (tank tank 100))
(side 1 (name "One"))
`

	ca, ea := canonicalize_oracle_save(a)
	defer delete(ca)
	testing.expect_value(t, ea, "")
	cb, eb := canonicalize_oracle_save(b)
	defer delete(cb)
	testing.expect_value(t, eb, "")
	testing.expect_value(t, ca, cb)
	testing.expect(t, !strings.contains(ca, "filename"))
	testing.expect(t, !strings.contains(ca, "elapsed-real-time"))
	testing.expect(t, !strings.contains(ca, "zz-run-serial-number"))
	testing.expect(t, !strings.contains(ca, "run-serial-number"))
	testing.expect(t, strings.contains(ca, "(set custom-state 42)"))
	testing.expect(t, strings.contains(ca, "(table hit-chance (tank tank 100))"))
}

@(test)
canonical_save_rejects_bad_gdl :: proc(t: ^testing.T) {
	_, err := canonicalize_oracle_save("(set x \"unterminated")
	testing.expect(t, err != "", "unterminated string must fail")
}

@(test)
canonical_stdout_keeps_action_order_and_drops_paths :: proc(t: ^testing.T) {
	out := "Skeleton Xconq version 7.5\n> s1 T 1 tries [move 1 2] - action-done\n> To s1 One: Game was saved to \"/tmp/x.xcq\".\n> s1 One lost!\n> Quitting.\n"
	norm := canonicalize_oracle_stdout(out)
	defer delete(norm)
	want := "s1 T 1 tries [move 1 2] - action-done\nGame was saved.\ns1 One lost!\n"
	testing.expect_value(t, norm, want)
}

@(test)
canonical_snapshot_sorts_sides_and_units :: proc(t: ^testing.T) {
	out := "> Units:\n  s2 T 2 (10,13) acp 2/2\n  s1 T 1 (10,7) acp 2/2\n> Sides: (sequential)\ns0 Independents played by nullplayer\ns2 Two played by ,mplayer/@+1, autofinish 1\ns1 One played by ,/@stdio+1, autofinish 0\n> Quitting.\n"
	norm, err := canonicalize_snapshot(out)
	defer delete(norm)
	testing.expect_value(t, err, "")
	want := "side 1 One\nside 2 Two\nunit 1 T 10 7 1\nunit 2 T 10 13 2\n"
	testing.expect_value(t, norm, want)
}
