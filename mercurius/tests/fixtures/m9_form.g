(game-module "m9_form"
  (title "M9 Formation Probe")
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
(side 1 (name "One"))
(side 2 (name "Two"))
(scout 2 2 1 (# 1))
(scout 6 6 1 (# 2) (plan Passive 0 (formation 1 0 keep-formation 1 1 0 1 1)))
