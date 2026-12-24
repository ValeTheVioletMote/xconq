(game-module "m5-transport"
  (title "M5 Transport Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 4))
(unit-type tank (char "T") (acp-per-turn 4) (speed 100) (hp-max 10) (vision-range 6))
(unit-type barge (char "B") (acp-per-turn 4) (speed 100) (hp-max 10) (capacity 2) (vision-range 6))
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
(tank 4 6 1)
(barge 5 6 1)
(tank 8 6 1)
(barge 9 6 1)
(tank 9 6 2)
(scorekeeper (when after-event) (do last-side-wins))
