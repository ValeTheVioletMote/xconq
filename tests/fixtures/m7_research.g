(game-module "m7-research"
  (title "M7 Research Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(set see-all true)
(set side-can-research false)
(set indepside-can-research false)
(set indepside-has-treasury false)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(material-type rp (treasury 1) (initial-treasury 150))
(unit-type lab (char "L") (acp-per-turn 0) (speed 0) (hp-max 10) (cp 5) (vision-range 4))
(advance-type alpha (rp 100) (ai-next-goal (beta gamma)))
(advance-type beta (rp 50))
(advance-type gamma (rp 40))
(table unit-size-in-terrain (lab t* 1))
(table advance-consumption-per-rp (alpha rp 1) (beta rp 1) (gamma rp 1))
(table advance-needed-to-research (beta alpha 1))
(table advance-precludes-advance (gamma beta 1))
(area (terrain
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One") (current-advance -1) (advance-goal -1))
(side 2 (name "Two") (current-advance 0) (advance-goal 0))
(lab 2 2 1)
(lab 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
