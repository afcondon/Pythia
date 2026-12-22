module Main where

import Prelude

import Effect (Effect)
import Effect.Console (log)
import Local.Beside (origin, add)
import Local.Fallback (shout)
import Packaged.Greeting (greet)

main :: Effect Unit
main = do
  log ("TEST beside: " <> origin)
  log ("TEST beside-curried: " <> show (add 2 3))
  log ("TEST fallback: " <> shout "ffi-py")
  log ("TEST packaged: " <> greet "program")
