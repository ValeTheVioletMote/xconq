(game-module "m5-path"
  (title "M5 Path Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 2))
(terrain-type hills (char "^") (capacity 2))
(terrain-type forest (char "f") (capacity 2))
(unit-type tank (char "T") (acp-per-turn 30) (speed 100) (hp-max 10) (vision-range 6))
(table mp-to-enter-terrain (tank plains 1) (tank hills 3) (tank forest 2))
(table mp-to-leave-terrain (tank plains 0) (tank hills 0) (tank forest 0))
(table zoc-range (u* u* -1))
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
(tank 5 5 1)
(tank 9 9 2)
(scorekeeper (when after-event) (do last-side-wins))
