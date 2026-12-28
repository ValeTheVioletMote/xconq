(game-module "m9_score"
  (title "M9 Scorekeeper Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(set last-turn 10)
(set sides-min 2)
(set sides-max 2)
(area 8 8)
(terrain-type plains (char ".") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1))
(table mp-to-enter-terrain (u* plains 1))
(area (terrain
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"))
(scorekeeper 1
  (title "Scored")
  (when (after-turn 2))
  (applies-to (not "independent"))
  (initial-score 3)
  (do (if (>= (sum-uprop scout point-value) 1) (add-score (+ 1 2 3)))))
(scorekeeper 2
  (title "Hidden")
  (when (after-turn 1))
  (applies-to "beta")
  (keep-score false)
  (do (set-score 99)))
(scorekeeper 3
  (title "Trig")
  (when after-action)
  (trigger (true))
  (keep-score true)
  (do (add-score 100)))
(side 1 (name "One") (class "alpha"))
(side 2 (name "Two") (class "beta"))
(scout 1 1 1)
(scout 6 6 2)
