-- | Its Python foreign is in `ffi-py/`, the older layout, and imports a helper
-- | file from there that is no module's foreign.
module Local.Fallback where

foreign import shout :: String -> String
