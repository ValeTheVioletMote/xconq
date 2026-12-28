(game-module "m6-terrain"
  (title "M6 Terrain Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(terrain-type crater (char "c") (capacity 16))
(unit-type sapper (char "S") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 2) (defend 2) (vision-range 6) (acp-to-detonate 1) (hp-per-detonation 0))
(unit-type target (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 2) (defend 2) (vision-range 6))
(table detonation-unit-range (u* u* 0))
(table detonation-damage-at (u* u* 0))
(table detonation-damage-adjacent (u* u* 0))
(table detonation-terrain-range (sapper plains 1))
(table detonation-terrain-damage-chance (u* plains 100))
(table blasts-into-ttype (u* crater 1))
(table terrain-damaged-type (plains crater 100))
(table zoc-range (u* u* 3))
(table move-cost (u* u* 1))
(table mp-to-enter-terrain (u* t* 1))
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
(sapper 2 2 1)
(target 2 4 2)
(target 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
