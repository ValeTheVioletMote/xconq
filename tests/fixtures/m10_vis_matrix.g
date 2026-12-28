(game-module "m10-vis-matrix"
  (title "M10 Visibility Matrix Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(terrain-type forest (char "f") (capacity 16) (visibility 50))
(unit-type scout (char "S") (acp-per-turn 5) (speed 100) (move-range 3) (hp-max 10) (vision-range 5) (see-chance-at 100) (see-chance-adjacent 100))
(unit-type hidden (char "H") (acp-per-turn 5) (speed 100) (hp-max 10) (vision-range 1))
(unit-type decoy (char "D") (acp-per-turn 5) (speed 100) (hp-max 10) (vision-range 1))
(unit-type tank (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (vision-range 1))
(unit-type carrier (char "C") (acp-per-turn 5) (speed 100) (hp-max 10) (vision-range 5) (capacity 2) (see-occupants true))
(unit-type passenger (char "P") (acp-per-turn 5) (speed 100) (hp-max 10) (vision-range 1))
(table mp-to-enter-terrain (scout plains 1) (scout forest 1) (hidden plains 1) (decoy plains 1) (carrier plains 1) (passenger plains 1))
(table zoc-range (u* u* -1))
(table see-chance-adjacent (scout hidden 100))
(table see-chance (scout hidden 25))
(table see-chance (scout decoy 100))
(table see-mistake-chance (scout decoy 10000))
(table looks-like (decoy tank 100))
(table occupant-vision (passenger carrier 100))
(table see-chance (u* u* 100))
(table visibility (hidden forest 100))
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
(scout 2 2 1)
(hidden 2 3 2)
(decoy 4 2 2)
(carrier 2 5 2)
(passenger 2 5 2 (in 4))
(hidden 8 8 2)
(hidden 5 2 2)
(carrier 2 7 1)
(hidden 2 7 2 (in 8))
(scorekeeper (when after-event) (do last-side-wins))
