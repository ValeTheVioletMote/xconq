(game-module "m10-occ-vision"
  (title "M10 Occupant Vision Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 16))
(unit-type carrier (char "C") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 0) (capacity 2))
(unit-type eagle (char "E") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 5))
(unit-type hidden (char "H") (acp-per-turn 5) (speed 0) (hp-max 10) (vision-range 1))
(table zoc-range (u* u* -1))
(table see-chance (u* u* 100))
(table occupant-vision (eagle carrier 0))
(area (terrain
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(carrier 6 6 1)
(eagle 6 6 1 (in 1))
(hidden 7 6 2)
(hidden 6 7 2)
(scorekeeper (when after-event) (do last-side-wins))
