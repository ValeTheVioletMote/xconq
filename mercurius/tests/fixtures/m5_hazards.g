(game-module "m5-hazards"
  (title "M5 Hazards Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 4))
(terrain-type swamp (char "s") (capacity 4))
(terrain-type lava (char "l") (capacity 4))
(unit-type wreck (char "W") (acp-per-turn 0) (speed 0) (hp-max 5) (vision-range 6))
(unit-type tank (char "T") (acp-per-turn 10) (speed 100) (hp-max 10) (vision-range 6) (wrecked-type wreck))
(table vanishes-on (tank swamp 1))
(table wrecks-on (tank lava 1))
(table wrecked-type-if-killed (tank tank -1))
(table zoc-range (u* u* -1))
(area (terrain
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaacaaaaaa"
  "aaaaabaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"))
(set see-terrain-always true)
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(tank 4 5 1)
(tank 4 4 1)
(tank 4 3 1)
(tank 9 5 2)
(scorekeeper (when after-event) (do last-side-wins))
