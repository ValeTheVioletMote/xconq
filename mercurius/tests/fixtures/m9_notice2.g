(game-module "m9_notice2"
  (title "M8 Unit Fates Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(set see-all true)
(set event-notices '(
 ((unit-vanished ghost) (0 " POOF"))
 ((unit-wrecked remnant) " rem wreck")
 ((unit-revolted rebel) " rebel event")
 ((unit-surrendered surrenderer) " surr event")
 (side-lost "Goodbye, side!")
 (side-won "Victory!")
))
(set event-narratives '(
 ((unit-vanished ghost) (0 " POOF history"))
 ((unit-wrecked remnant) (0 " wreck history"))
))
(area 10 10)
(terrain-type plains (char ".") (capacity 16))
(unit-type soldier (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1))
(unit-type carcass (char "C") (acp-per-turn 0) (speed 0) (hp-max 3) (vision-range 0) (cp 3) (point-value 0) (lost-vanish-chance 0))
(unit-type remnant (char "R") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5) (point-value 0) (wrecked-type carcass) (lost-wreck-chance 10000) (lost-vanish-chance 0))
(unit-type ghost (char "G") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5) (point-value 0) (lost-vanish-chance 10000))
(unit-type surrenderer (char "U") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5) (point-value 0) (lost-vanish-chance 0))
(unit-type rebel (char "B") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 0) (lost-revolt-chance 10000) (lost-vanish-chance 0))
(table mp-to-enter-terrain (u* plains 1))
(table surrender-chance (surrenderer soldier 1))
(table lost-surrender-chance (surrenderer soldier 10000))
(table wrecked-type-if-killed (u* u* -1))
(table accident-vanish-chance (u* t* 0))
(table people-surrender-chance (u* t* 0))
(area (terrain
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(set sides-min 3)
(set sides-max 3)
(side 1 (name "One"))
(side 2 (name "Two"))
(side 3 (name "Three"))
; side1 and side3 have positive point value
(soldier 2 2 1)
(soldier 8 8 3)
; side2 units with point-value 0 (so side2 loses at first turn end)
(remnant 3 3 2)
(ghost 4 4 2)
(surrenderer 5 5 2)
(surrenderer 6 6 2)
(soldier 5 5 1)
(soldier 9 5 1)
(rebel 7 7 2)
(rebel 7 6 1)
(scorekeeper (when after-turn) (do last-side-wins))
