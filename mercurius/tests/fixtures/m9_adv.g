(game-module "m9_adv"
  (title "M9 Advantage Probe")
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
(player 0 (display-name "stdio") (initial-advantage 99))
(player 1 (initial-advantage 0))
(side 1 (name "One") (player 0) (advantage-min 2) (advantage-max 5))
(side 2 (name "Two") (player 1) (advantage 3) (advantage-min 1) (advantage-max 4))
(scout 2 2 1)
(scout 6 6 2)
