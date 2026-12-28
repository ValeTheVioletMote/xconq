(game-module "m5-path-mixed"
  (title "M5 Path Mixed Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 4))
(terrain-type hills (char "^") (capacity 4))
(terrain-type forest (char "f") (capacity 4))
(terrain-type swamp (char "w") (capacity 4))
(unit-type tank (char "T") (acp-per-turn 40) (speed 100) (hp-max 10) (vision-range 6))
(table mp-to-enter-terrain (tank plains 1) (tank hills 6) (tank forest 3) (tank swamp 8))
(table mp-to-leave-terrain (tank plains 1) (tank hills 2) (tank forest 1) (tank swamp 3))
(table zoc-range (u* u* -1))
(area (terrain
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaabcaaaa"
  "aaaaaabaaaaa"
  "aaaaaabaaaaa"
  "aaaaaabcaaaa"
  "aaaaaabaaaaa"
  "aaacbcbcbaaa"
  "aaaaaabcaaaa"
  "aaaaaabaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(tank 3 3 1)
(tank 10 9 2)
(scorekeeper (when after-event) (do last-side-wins))
