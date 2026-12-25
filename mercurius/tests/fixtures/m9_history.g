(game-module "m9_history"
  (title "M9 Model Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(set last-turn 10)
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
(doctrine rrr
  (construction-run (u* 2))
  (resupply-percent 10)
  (rearm-percent 15)
  (repair-percent 20))
(set sides-min 2)
(set sides-max 2)
(evt 0 log-started all)
(evt 0 side-lost 0 1 2 3)
(side 1 (name "One") (class "alpha") (default-doctrine rrr) (trusts (2 1)) (standing-order scout (@ 2 2) (move-to 1 2 4 4 0 0 0)))
(side 2 (name "Two") (class "beta"))
(scout 2 2 1 (# 1) (plan passive 1 (goal 1 0 cell-is-occupied 3 3) (formation 1 0 keep-formation 1 -1 0 1 1)))
(scout 3 2 1 (# 2))
(scorekeeper 1
  (title "Points")
  (when (after-turn 2))
  (applies-to (not "independent"))
  (known-to 1)
  (trigger (true))
  (do (if (>= (sum-uprop scout point-value) 1) (add-score 5)))
  (notes "sk note")
  (initial-score 3))
(exu -2 scout 3 4 0 (z 0) (n "Old Scout") (nb 7))
