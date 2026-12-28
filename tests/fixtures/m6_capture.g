(game-module "m6-capture"
  (title "M6 Capture Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type infantry (char "I") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 4) (defend 2) (vision-range 6) (acp-to-capture 1) (tech-to-own 0))
(unit-type tank (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 6) (defend 3) (vision-range 6) (wrecked-type wreck))
(unit-type wreck (char "W") (acp-per-turn 0) (speed 0) (hp-max 3) (vision-range 0))
(table hit-chance (u* u* 100))
(table damage (u* u* 4))
(table attack-range (u* u* 1))
(table capture-chance (u* u* 100))
(table acp-to-attack (u* u* 1))
(table acp-to-defend (u* u* 1))
(table acp-to-capture (u* u* 1))
(table acp-to-be-fired-on (u* u* 1))
(table retreat-chance (u* u* 0))
(table counterattack (u* u* 0))
(table countercapture (u* u* 0))
(table wrecked-type-if-killed (u* u* -1))
(table tech-to-own (u* -1))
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
; kill pair (2,2) vs (2,3)
(tank 2 2 1)
(infantry 2 3 2 (hp 1))
; wreck pair (4,2) vs (4,3)
(tank 4 2 1)
(tank 4 3 2 (hp 1))
; capture action pair (6,2) vs (6,3)
(infantry 6 2 1)
(infantry 6 3 2)
; retreat pair (8,2) vs (8,3)
(infantry 8 2 1)
(infantry 8 3 2)
; surrender pair (10,2) vs (10,3)
(infantry 10 2 1)
(infantry 10 3 2)
(scorekeeper (when after-event) (do last-side-wins))
