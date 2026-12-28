(game-module "m8-addside"
  (title "M8 Add Side Probe")
  (variants (sequential true)))
(world 8)
(set synthesis-methods nil)
(area 8 8)
(terrain-type plains (char ".") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5))
(unit-type leader (char "L") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (can-be-self true))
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
(set sides-max 4)
(set self-required true)
(side 1 (name "One"))
(side 2 (name "Two"))
(scout 2 2 1)
(scout 4 4 2)
(leader 3 3 1)
(leader 5 5 2)
