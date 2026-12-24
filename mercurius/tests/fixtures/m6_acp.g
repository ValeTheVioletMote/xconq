(game-module "m6-acp"
  (title "M6 Acp Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(terrain-type hills (char "^") (capacity 16))
(unit-type infantry (char "I") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 5) (defend 3) (vision-range 6))
(unit-type tank (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 6) (defend 4) (vision-range 6))
(unit-type wreck (char "W") (acp-per-turn 0) (speed 0) (hp-max 3) (vision-range 0))
(table hit-chance (u* u* 100))
(table damage (u* u* 3))
(table attack-range (u* u* 1))
(table retreat-chance (u* u* 0))
(table counterattack (u* u* 0))
(table wrecked-type-if-killed (u* u* -1))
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
(infantry 2 2 1)
(infantry 2 3 2)
(table acp-to-attack (u* u* 6))
(tank 4 2 1)
(infantry 4 3 2)
(infantry 6 2 1)
(infantry 6 3 2)
(infantry 8 2 1)
(infantry 8 3 2)
(scorekeeper (when after-event) (do last-side-wins))
