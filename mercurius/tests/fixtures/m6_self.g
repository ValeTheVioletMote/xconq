(game-module "m6-self"
  (title "M6 Self Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(set self-required 1)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type leader (char "L") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 5) (defend 2) (vision-range 6) (can-be-self 1) (hp 1))
(table hit-chance (u* u* 100))
(table damage (u* u* 5))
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
(leader 2 2 1)
(leader 2 3 2 (hp 1))
(leader 8 2 1)
(scorekeeper (when after-event) (do last-side-wins))
