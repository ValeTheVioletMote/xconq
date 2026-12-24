(game-module "m6-wreck"
  (title "M6 Wreck Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type wreck (char "W") (acp-per-turn 0) (speed 0) (hp-max 3) (vision-range 0))
(unit-type tank (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 6) (defend 3) (vision-range 6) (wrecked-type wreck))
(table hit-chance (u* u* 100))
(table damage (u* u* 4))
(table attack-range (u* u* 1))
(table retreat-chance (u* u* 0))
(table counterattack (u* u* 0))
(table wrecked-type-if-killed (u* u* -1))
(table wrecked-type-if-attrited (u* u* -1))
(table wrecked-type-if-starved (u* m* -1))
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
(tank 2 2 1)
(tank 2 3 2 (hp 1))
(scorekeeper (when after-event) (do last-side-wins))
