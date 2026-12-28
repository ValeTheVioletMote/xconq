(game-module "m5-zoc-range2"
  (title "M5 ZOC Range2 Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 4))
(unit-type tank (char "T") (acp-per-turn 20) (speed 100) (hp-max 10) (vision-range 6))
(table mp-to-enter-terrain (tank plains 1))
(table zoc-range (tank tank 2))
(table mp-to-enter-zoc (tank tank -1))
(table mp-to-enter-own (tank tank 1))
(table mp-to-traverse-zoc (tank tank 2))
(table mp-to-leave-zoc (tank tank 3))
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
(tank 4 7 2)
(tank 9 1 2)
(scorekeeper (when after-event) (do last-side-wins))
