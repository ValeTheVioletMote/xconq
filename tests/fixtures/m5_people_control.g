(game-module "m5-people-control"
  (title "M5 People Control Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 4))
(unit-type tank (char "T") (acp-per-turn 20) (speed 100) (hp-max 10) (vision-range 6))
(table mp-to-enter-terrain (tank plains 1))
(table zoc-range (u* u* -1))
(table people-surrender-chance (tank plains 100))
(table control-range (tank plains 0))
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
(area (people-sides
  (by-char "0abcdefghijklmnopqrstuvwyzABCDEFGHIJKLMNOPQRSTUVWYZ!@#$%^&()X")
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXbXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"))
(area (control-sides
  (by-char "0abcdefghijklmnopqrstuvwyzABCDEFGHIJKLMNOPQRSTUVWYZ!@#$%^&()X")
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXbXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(tank 3 5 1)
(tank 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
