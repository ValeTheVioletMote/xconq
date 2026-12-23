(game-module "combat-test"
  (title "Combat Test")
  (blurb "Deterministic combat fixture for Mercurius oracle traces")
  (base-module "tank")
  (variants
   (world-seen true)
   (see-all true)
   (sequential true)
  )
)
(world 5)
(set synthesis-methods nil)
(area 5 5)
(area (terrain (by-name "+" plains)
  "5+"
  "5+"
  "5+"
  "5+"
  "5+"
))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(tank 2 2 1)
(tank 2 3 2)
(scorekeeper (when after-event) (do last-side-wins))
(table hit-chance (tank tank 100))
(table damage (tank tank 2))
