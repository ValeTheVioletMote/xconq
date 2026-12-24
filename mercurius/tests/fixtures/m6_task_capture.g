(game-module "m6-task-capture"
  (title "M6 Task Capture Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type infantry (char "I") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 4) (defend 2) (vision-range 6) (acp-to-capture 1))
(unit-type other (char "O") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 2) (defend 2) (vision-range 6))
(table hit-chance (u* u* 100))
(table damage (u* u* 4))
(table attack-range (u* u* 1))
(table capture-chance (u* u* 100))
(table acp-to-capture (u* u* 1))
(table acp-to-attack (u* u* 1))
(table acp-to-defend (u* u* 1))
(table retreat-chance (u* u* 0))
(table counterattack (u* u* 0))
(table countercapture (u* u* 0))
(table people-surrender-chance (u* t* 0))
(table control-range (u* t* -1))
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
(other 9 9 2)
(scorekeeper (when after-event) (do last-side-wins))
