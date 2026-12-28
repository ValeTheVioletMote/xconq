(game-module "m8-enveff"
  (title "M8 Environment Effects Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(area 8 8)
(terrain-type plains (char ".") (capacity 16)
  (temperature-min -10) (temperature-max 10) (temperature-average 5))
(unit-type fragile (char "F") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5)
  (temperature-attrition ((0 150) (10 150))))
(unit-type barge (char "B") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5) (capacity 1))
(table temperature-protection (barge fragile 1))
(table mp-to-enter-terrain (u* plains 1))
(table unit-size-in-terrain (u* plains 1))
(table wrecked-type-if-killed (u* u* -1))
(table accident-vanish-chance (u* t* 0))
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
(fragile 2 2 1)
(fragile 2 2 1 (hp 1))
(barge 4 4 1)
(fragile 4 4 1 (in 3))
(fragile 6 6 2)
