(game-module "m10-wake"
  (title "M10 Wake Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 5) (speed 100) (move-range 3) (hp-max 10) (vision-range 4))
(table mp-to-enter-terrain (scout plains 1))
(table zoc-range (u* u* -1))
(table see-chance (u* u* 100))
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
(scout 4 4 1)
(scout 6 6 2)
(scorekeeper (when after-event) (do last-side-wins))
