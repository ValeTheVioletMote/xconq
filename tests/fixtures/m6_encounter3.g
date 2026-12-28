(game-module "m6-encounter3"
  (title "M6 Encounter3 Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(set combat-model 1)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type village (char "V") (acp-per-turn 0) (speed 0) (hp-max 1) (attack 0) (defend 0) (vision-range 0))
(unit-type knight (char "K") (acp-per-turn 5) (speed 100) (hp-max 8) (attack 4) (defend 3) (vision-range 6))
(unit-type tank (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 5) (defend 4) (vision-range 6))
(add village encounter-result (
  '(vanish nil "gone")
  '(unit knight "join")
))
(table hit-chance (u* u* 100))
(table damage (u* u* 3))
(table move-cost (u* u* 1))
(table mp-to-enter-terrain (u* t* 1))
(table mp-to-enter-own (u* u* 1))
(table zoc-range (u* u* 3))
(table wrecked-type-if-killed (u* u* -1))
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
(tank 2 2 1)
(village 2 3 2)
(tank 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
