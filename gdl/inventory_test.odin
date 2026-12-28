package gdl

import "core:testing"

@(test)
kernel_inventory_accounts_for_known_definitions :: proc(t: ^testing.T) {
	rows, err := kernel_inventory("kernel")
	testing.expect_value(t, err, "")
	if err != "" {
		return
	}
	defer inventory_destroy(&rows)

	testing.expect_value(t, len(rows), 808)
	counts := inventory_counts(rows[:])
	defer delete(counts)
	want_counts := "action=24 task=17 plan=6 command=104 table=321 unit-property=167 terrain-property=39 material-property=9 advance-property=6 global=115"
	testing.expect_value(t, counts, want_counts)

	find :: proc(rows: []Inventory_Row, kind, name: string) -> bool {
		for r in rows {
			if r.kind == kind && r.name == name {
				return true
			}
		}
		return false
	}
	testing.expect(t, find(rows[:], "action", "attack"))
	testing.expect(t, find(rows[:], "action", "add-terrain"))
	testing.expect(t, find(rows[:], "task", "move-to"))
	testing.expect(t, find(rows[:], "plan", "Offensive"))
	testing.expect(t, find(rows[:], "table", "hit-chance"))
	testing.expect(t, find(rows[:], "unit-property", "vision-range"))
	testing.expect(t, find(rows[:], "command", "attack"))
	testing.expect(t, rows[0].kind <= rows[len(rows) - 1].kind, "rows must be sorted")
}
