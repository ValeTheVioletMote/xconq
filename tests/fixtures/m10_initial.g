(game-module "m10-initial"
  (title "M10 Initial Visibility Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 5) (speed 100) (move-range 3) (hp-max 10) (vision-range 0) (initial-seen-radius 3))
(unit-type beacon (char "B") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 0) (see-always true))
(unit-type hidden (char "H") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 1))
(unit-type relic (char "R") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 1) (already-seen 100))
(table mp-to-enter-terrain (scout plains 1))
(table zoc-range (u* u* -1))
(table see-chance (u* u* 100))
(area (terrain
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(scout 2 10 1)
(beacon 3 10 2)
(hidden 3 9 2)
(relic 4 10 2)
(scorekeeper (when after-event) (do last-side-wins))
