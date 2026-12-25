(game-module "m9_notice"
  (title "M9 Win Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(set last-turn 10)
(set event-notices '((side-lost "Goodbye, side!") (side-won "Victory!")))
(set event-narratives '((side-lost "History: side lost")) )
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
  (title "Last")
  (when after-turn)
  (do last-side-wins)
  (notes "last side"))
(side 1 (name "One"))
(side 2 (name "Two"))
(scout 2 2 1)
(scout 5 5 2 (point-value 0))
