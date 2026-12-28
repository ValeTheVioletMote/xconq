(game-module "m5-terrain"
  (title "M5 Terrain Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 4))
(terrain-type hills (char "^") (capacity 4))
(terrain-type road (char "=") (subtype connection) (capacity 4))
(terrain-type river (char "~") (subtype border) (capacity 4))
(terrain-type mud (char "m") (subtype coating) (capacity 4))
(unit-type tank (char "T") (acp-per-turn 20) (speed 100) (hp-max 10) (vision-range 6))
(table mp-to-enter-terrain (tank plains 5) (tank hills 7) (tank road 0) (tank river 0) (tank mud 3))
(table mp-to-leave-terrain (tank plains 5) (tank hills 5) (tank road 0) (tank river 0) (tank mud 0))
(table mp-to-traverse (tank road 1))
(table zoc-range (u* u* -1))
(area (terrain
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaabaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(area (aux-terrain road
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaacqaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(area (aux-terrain river
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaacaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(area (aux-terrain mud
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaabaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(tank 4 6 1)
(tank 4 5 1)
(tank 4 4 1)
(tank 4 3 1)
(tank 4 2 1)
(scorekeeper (when after-event) (do last-side-wins))
