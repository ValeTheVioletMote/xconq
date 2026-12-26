package gdl

import "core:testing"

@(test)
catalog_grouped_search_orders_genres_and_base_modules :: proc(t: ^testing.T) {
	cat := catalog_scan("lib")
	defer catalog_destroy(&cat)
	all := catalog_grouped_search(&cat, "", true, "All")
	defer catalog_grouping_destroy(&all)

	testing.expect(t, len(cat.entries) >= 90)
	testing.expect(t, len(all.groups) > 5)
	last_rank := -1
	for group in all.groups {
		rank := catalog_genre_rank(group.genre)
		testing.expect(t, rank >= last_rank, "genres must follow canonical genre order")
		last_rank = rank
	}

	find_entry_pos :: proc(group: Catalog_Group, cat: ^Catalog, name: string) -> int {
		for ei, i in group.entries {
			if cat.entries[ei].name == name { return i }
		}
		return -1
	}

	roman_pos := -1
	civ_pos := -1
	opal_rules_pos := -1
	opal_pos := -1
	opal_heroes_pos := -1
	for &group in all.groups {
		if group.genre == "Ancient History" {
			roman_pos = find_entry_pos(group, &cat, "roman")
			civ_pos = find_entry_pos(group, &cat, "rom-civ-war")
		}
		if group.genre == "Fantasy" {
			opal_rules_pos = find_entry_pos(group, &cat, "opal-rules")
			opal_pos = find_entry_pos(group, &cat, "opal")
			opal_heroes_pos = find_entry_pos(group, &cat, "opal-heroes")
		}
	}
	testing.expect(t, roman_pos >= 0 && civ_pos > roman_pos, "base module must precede its submodule")
	testing.expect(t, opal_rules_pos >= 0 && opal_pos > opal_rules_pos)
	testing.expect(t, opal_rules_pos >= 0 && opal_heroes_pos > opal_rules_pos)

	finished := catalog_grouped_search(&cat, "", false, "All")
	defer catalog_grouping_destroy(&finished)
	for &group in finished.groups {
		for ei in group.entries {
			testing.expect(t, catalog_entry_is_finished(&cat.entries[ei]))
		}
	}

	fantasy := catalog_grouped_search(&cat, "", true, "Fantasy")
	defer catalog_grouping_destroy(&fantasy)
	testing.expect(t, len(fantasy.groups) == 1)
	if len(fantasy.groups) == 1 {
		testing.expect_value(t, fantasy.groups[0].genre, "Fantasy")
		testing.expect(t, find_entry_pos(fantasy.groups[0], &cat, "opal") >= 0)
		testing.expect(t, find_entry_pos(fantasy.groups[0], &cat, "roman") < 0)
	}
}
