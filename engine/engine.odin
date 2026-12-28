package engine

import "core:fmt"

// Mercurius engine version and the pinned historical compatibility baseline.
// The implementation targets the classic remaster 0.2.5 behavior (historical
// Xconq 7.5 prerelease tree), not a new rule set.
MERCURIUS_VERSION :: "0.1.0-dev"
CLASSIC_BASELINE  :: "remaster-0.2.5"

// A deterministic LCG matching the historical engine's RNG stream shape.
// Rules must pass an explicit Rng value; no global random state is used.
Rng :: struct {
	seed: u32,
}

rng_init :: proc(seed: u32) -> Rng {
	return Rng{seed = seed}
}

rng_next :: proc(rng: ^Rng) -> u32 {
	// Numerical Recipes style 32-bit LCG; exact draw-order/API compatibility is
	// finalized against the historical oracle in M2/M5. Keeping this behind one
	// type prevents accidental wall-clock or map-order nondeterminism.
	rng.seed = rng.seed * 1664525 + 1013904223
	return rng.seed
}

version_string :: proc() -> string {
	return fmt.tprintf("Mercurius %s (classic %s)", MERCURIUS_VERSION, CLASSIC_BASELINE)
}
