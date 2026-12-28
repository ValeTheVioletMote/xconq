(game-module "m10-los"
  (title "M10 Fog LOS Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(terrain-type hill (char "^") (capacity 16) (thickness 10))
(unit-type scout (char "S") (acp-per-turn 5) (speed 100) (move-range 3) (hp-max 10) (vision-range 6) (can-see-behind false))
(unit-type hidden (char "H") (acp-per-turn 5) (speed 100) (hp-max 10) (vision-range 1))
(table mp-to-enter-terrain (scout plains 1) (scout hill 1) (hidden plains 1))
(table zoc-range (u* u* -1))
(table see-chance (u* u* 100))
(area (terrain
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaabaaaaaaa"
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
(scout 2 9 1)
(hidden 5 9 2)
(hidden 5 8 2)
(hidden 4 8 2)
(scorekeeper (when after-event) (do last-side-wins))
