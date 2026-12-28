(game-module "m5-transport-full"
  (title "M5 Transport Full Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 4))
(unit-type tank (char "T") (acp-per-turn 20) (speed 100) (hp-max 10) (vision-range 6))
(unit-type barge (char "B") (acp-per-turn 20) (speed 100) (hp-max 10) (capacity 2) (vision-range 6))
(table mp-to-enter-terrain (tank plains 1) (barge plains 1))
(table zoc-range (u* u* -1))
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
(barge 5 5 1)
(tank 4 5 1)
(tank 6 5 1)
(tank 5 4 1)
(tank 9 9 2)
(scorekeeper (when after-event) (do last-side-wins))
