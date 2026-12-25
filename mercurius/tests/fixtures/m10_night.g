(game-module "m10-night"
  (title "M10 Night Vision Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 12 (day-length 24) (year-length 0))
(set synthesis-methods nil)
(set initial-day-part 0)
(area 12 12 (sun 1 1))
(terrain-type plains (char "+") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 8))
(unit-type hidden (char "H") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 1))
(table zoc-range (u* u* -1))
(table see-chance (u* u* 100))
(table vision-night-effect (scout plains 50))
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
(scout 5 5 1)
(hidden 8 8 2)
(hidden 7 7 2)
(hidden 10 10 2)
(scorekeeper (when after-event) (do last-side-wins))
