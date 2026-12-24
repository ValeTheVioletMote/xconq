(game-module "m6-reject"
  (title "M6 Reject Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(material-type ammo (char "*"))
(unit-type soldier (char "S") (acp-per-turn 20) (speed 100) (hp-max 10) (attack 5) (defend 2) (vision-range 6) (range 8) (range-min 0) (hit-falloff-range 8) (acp-to-fire 1) (acp-to-detonate 1) (hp-per-detonation 0))
(table hit-chance (u* u* 100))
(table damage (u* u* 2))
(table attack-range (u* u* 1))
(table capture-chance (u* u* 100))
(table acp-to-attack (u* u* 1))
(table acp-to-defend (u* u* 1))
(table acp-to-capture (u* u* 1))
(table acp-to-be-fired-on (u* u* 0))
(table surrender-chance-per-attack (u* u* 0))
(table withdraw-chance-per-attack (u* u* 0))
(table counterattack (u* u* 0))
(table countercapture (u* u* 0))
(table hit-by (u* ammo 1))
(table consumption-per-attack (u* ammo 1))
(table consumption-per-fire (u* ammo 1))
(table material-to-attack (u* ammo 0))
(table material-to-fire (u* ammo 0))
(table detonation-unit-range (u* u* 0))
(table detonation-terrain-range (u* t* 0))
(table zoc-range (u* u* 0))
(table move-cost (u* u* 1))
(table mp-to-enter-terrain (u* t* 1))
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
  "aaaaaaaaaaaa"
  ))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(soldier 2 2 1 (m 5))
(soldier 2 3 2)
(soldier 4 2 1 (acp 0) (m 5))
(soldier 4 4 2)
(soldier 6 2 1 (m 5))
(soldier 6 6 2)
(soldier 8 2 1 (m 0))
(soldier 8 3 2)
(soldier 10 8 1 (m 5))
(soldier 10 9 1)
(soldier 2 6 2)
(soldier 3 6 2)
(scorekeeper (when after-event) (do last-side-wins))
