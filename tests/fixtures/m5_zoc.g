(game-module "m5-zoc"
  (title "M5 ZOC Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 4))
(unit-type tank (char "T") (acp-per-turn 20) (speed 100) (hp-max 10) (vision-range 6))
(table zoc-range (tank tank 1))
(table mp-to-enter-own (tank tank 1))
(table mp-to-enter-zoc (tank tank 1))
(table mp-to-leave-zoc (tank tank 3))
(table mp-to-traverse-zoc (tank tank 2))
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
(tank 4 7 1)
(tank 5 7 2)
(tank 4 6 1)
(tank 9 5 2)
(scorekeeper (when after-event) (do last-side-wins))
