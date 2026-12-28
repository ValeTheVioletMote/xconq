(game-module "m6-model1"
  (title "M6 Model1 Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(set combat-model 1)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type infantry (char "I") (acp-per-turn 5) (speed 100) (hp-max 5) (attack 3) (defend 2) (vision-range 6))
(unit-type tank (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 5) (defend 4) (vision-range 6))
(table hit-chance (u* u* 100))
(table damage (u* u* 3))
(table capture-chance (u* u* 0))
(table retreat-chance (u* u* 0))
(table counterattack (u* u* 0))
(table countercapture (u* u* 0))
(table move-cost (u* u* 1))
(table mp-to-enter-terrain (u* t* 1))
(table mp-to-enter-own (u* u* 1))
(table zoc-range (u* u* 3))
(table wrecked-type-if-killed (u* u* -1))
(table urban (u* u* 0))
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
(infantry 2 3 2)
(infantry 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
