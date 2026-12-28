(game-module "m5-fog"
  (title "M5 Fog Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 4))
(unit-type tank (char "T") (acp-per-turn 20) (speed 100) (hp-max 10) (vision-range 2))
(table mp-to-enter-terrain (tank plains 1))
(table zoc-range (u* u* -1))
(table see-chance (tank tank 100))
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
(tank 5 5 1)
(tank 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
