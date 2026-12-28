(game-module "m8-extraturn"
  (title "M8 Extra Turn Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(set last-turn 1)
(set extra-turn-chance 100)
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
(side 1 (name "One"))
(side 2 (name "Two"))
(scout 2 2 1)
(scout 4 4 2)
