(game-module "m9_doc"
  (title "M9 Doctrine Override Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(set last-turn 10)
(set sides-min 2)
(set sides-max 2)
(area 8 8)
(terrain-type plains (char ".") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1))
(unit-type tank (char "T") (acp-per-turn 1) (speed 50) (hp-max 20) (vision-range 2) (cp 10) (point-value 3))
(table mp-to-enter-terrain (u* plains 1))
(area (terrain
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"))
(doctrine alpha
  (resupply-percent 11)
  (rearm-percent 22)
  (repair-percent 33)
  (construction-run (scout 2) (tank 1))
  (locked 2))
(doctrine beta
  (resupply-percent 44))
(side 1 (name "One") (default-doctrine alpha) (doctrines (tank beta)))
(side 2 (name "Two") (default-doctrine 3))
(scout 2 2 1)
(tank 5 5 1)
(scout 6 6 2)
