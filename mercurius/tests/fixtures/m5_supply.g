(game-module "m5-supply"
  (title "M5 Supply Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 4))
(material-type fuel)
(unit-type tank (char "T") (acp-per-turn 20) (speed 100) (hp-max 10) (vision-range 6))
(table mp-to-enter-terrain (tank plains 1))
(table consumption-per-move (tank fuel 1))
(table material-to-move (tank fuel 1))
(table unit-storage-x (tank fuel 3))
(table unit-initial-supply (tank fuel 3))
(table hp-per-starve (tank fuel 10.00))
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
(tank 3 5 1)
(tank 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
