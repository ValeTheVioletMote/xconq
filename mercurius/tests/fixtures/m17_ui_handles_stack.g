(game-module "m17-ui-handles-stack"
  (title "M17 UI Handles and Stack Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type infantry (char "I") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 3) (defend 2) (vision-range 6))
(unit-type town (char "*") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 6))
(table hit-chance (u* u* 100))
(table damage (u* u* 1))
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
(side 1 (name "One") (adjective "one"))
(side 2 (name "Two") (adjective "two"))
(town 4 4 1 (n "Jinod"))
(town 5 4 0 (n "Vetpi"))
(infantry 6 4 1)
(infantry 6 4 1)
(town 7 4 2 (n "Robots"))
(scorekeeper (when after-event) (do last-side-wins))
