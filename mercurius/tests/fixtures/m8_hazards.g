(game-module "m8-hazards"
  (title "M8 Hazards Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char ".") (capacity 16))
(terrain-type marsh (char "~") (capacity 16))
(unit-type victim (char "V") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5))
(unit-type bomb (char "B") (acp-per-turn 1) (speed 0) (hp-max 5) (vision-range 4) (cp 5) (hp-per-detonation 5))
(table accident-hit-chance (victim plains 10000))
(table accident-vanish-chance (victim plains 0) (victim marsh 10000))
(table accident-damage (victim plains 4))
(table attrition (victim marsh 500))
(table detonation-accident-chance (bomb plains 10000))
(table detonation-unit-range (bomb u* 1))
(table detonation-damage-at (bomb u* 4))
(table detonation-damage-adjacent (bomb u* 2))
(table detonation-terrain-range (bomb u* 0))
(area (terrain
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaabbbaaaa"
  "aaabbbaaaa"
  "aaabbbaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(victim 2 2 1 (hp 10))
(victim 3 3 1 (hp 3))
(victim 5 5 1 (hp 10))
(victim 5 6 1 (hp 10))
(victim 4 4 1 (hp 3))
(victim 6 6 1 (hp 4))
(bomb 3 2 2 (hp 5))
(bomb 6 5 2 (hp 5))
