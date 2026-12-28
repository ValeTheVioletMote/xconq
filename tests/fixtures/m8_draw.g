(game-module "m8-draw"
  (title "M8 Draw Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(area 8 8)
(terrain-type plains (char ".") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5))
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
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One") (willing-to-draw true))
(side 2 (name "Two") (willing-to-draw true))
(independent-units (willing-to-draw true))
(scout 2 2 1)
(scout 4 4 2)
