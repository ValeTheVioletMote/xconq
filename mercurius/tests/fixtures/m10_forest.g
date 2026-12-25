(game-module "m10-forest"
  (title "M10 Terrain Visibility Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 16))
(terrain-type forest (char "f") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 5))
(unit-type hidden (char "H") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 1))
(table zoc-range (u* u* -1))
(table see-chance (u* u* 100))
(table visibility (hidden forest 0))
(area (terrain
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaabaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(scout 2 2 1)
(hidden 2 3 2)
(hidden 3 3 2)
(scorekeeper (when after-event) (do last-side-wins))
