{-# LANGUAGE OverloadedStrings #-}

-- |
-- Build orchestration for the Python backend.
--
-- Reads @corefn.json@ for every compiled module, emits one Python module
-- file per PureScript module, the runtime (@_purepy_runtime.py@), the
-- built-in FFI shims, and (when a Main module exists) a @__main__.py@ entry
-- point so the program runs with @python3 OUTPUT_DIR@.
--
-- Unlike the Julia sibling there is no loader: Python's own import
-- statements resolve the dependency order, provided the output directory
-- is on @sys.path@ (main.py arranges this for the entry-point case).
--
module Language.PureScript.Python.Make
  ( compile
  , CompileOptions(..)
  ) where

import Prelude

import Control.Monad (filterM, forM, forM_, unless, when)
import Data.Aeson (decodeFileStrict)
import Data.Aeson.Types (parseMaybe)
import Data.List (find)
import qualified Data.Map.Strict as Map
import Data.Maybe (catMaybes)
import qualified Data.Set as Set
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import System.Directory (createDirectoryIfMissing, doesDirectoryExist, doesFileExist, copyFile)
import System.Exit (exitFailure)
import System.FilePath ((</>), dropExtension, takeFileName)
import System.FilePath.Glob (glob)
import System.IO (hPutStrLn, stderr)

import qualified Language.PureScript as P
import qualified Language.PureScript.CoreFn as CoreFn
import qualified Language.PureScript.CoreFn.FromJSON as CoreFn

import Language.PureScript.Python.CodeGen (Known, aliasImports, generateModulePy, knownBindings)
import Language.PureScript.Python.CodeGen.Common (pyModuleName, pyModuleAlias, pyFileName, pyForeignModuleName, pyForeignFileName, identToPyName)
import Language.PureScript.Python.Foreigns (builtinForeigns)

data CompileOptions = CompileOptions
  { inputDir :: FilePath    -- ^ Directory containing corefn.json files (usually "output")
  , outputDir :: FilePath   -- ^ Directory for Python output (usually "output-py")
  }

-- | Compile all modules in the input directory
compile :: CompileOptions -> IO ()
compile opts = do
  let coreFnGlob = inputDir opts </> "*" </> "corefn.json"
  corefnFiles <- glob coreFnGlob

  when (null corefnFiles) $
    putStrLn "No corefn.json files found. Run 'spago build' (with a backend configured) first."

  unless (null corefnFiles) $ do
    putStrLn $ "Found " ++ show (length corefnFiles) ++ " modules to compile"
    createDirectoryIfMissing True (outputDir opts)

    -- Parse all modules up front (we need the import graph for the
    -- foreign-shim warnings)
    mods <- fmap catMaybes . forM corefnFiles $ \corefnFile -> do
      mJson <- decodeFileStrict corefnFile
      case mJson >>= parseMaybe CoreFn.moduleFromJSON of
        Nothing -> do
          putStrLn $ "Error: failed to parse " ++ corefnFile
          return Nothing
        Just (_version, cfModule) -> return (Just cfModule)

    -- Emit each module. Saturated calls (ADR-0004) need every module's
    -- arities, so the map is built once over all of them.
    let known = knownBindings mods
    forM_ mods $ \cfModule -> do
      let mn = CoreFn.moduleName cfModule
          outFile = outputDir opts </> pyFileName mn
      TIO.writeFile outFile (moduleFile known cfModule)
      putStrLn $ "Compiled: " ++ T.unpack (pyModuleName mn)

    -- Foreigns, each step overwriting the one before: the built-in shims,
    -- then ffi-py/, then the file beside each module (ADR-0006).
    generateRuntime (outputDir opts)
    forM_ builtinForeigns $ \(name, content) ->
      TIO.writeFile (outputDir opts </> name) content
    copyFfiDirectory (outputDir opts)
    forM_ mods (copyForeignBeside (outputDir opts))

    -- A reachable module whose foreign nothing supplies. Every generated
    -- module imports its foreign file, so under a Main this is a certain
    -- ModuleNotFoundError at start-up, and it is an error here instead. With
    -- no Main there is no telling what a program will reach: a warning.
    let mainMod = find (\m -> CoreFn.moduleName m == P.ModuleName "Main") mods
        byName = Map.fromList [(CoreFn.moduleName m, m) | m <- mods]
        reachable = catMaybes [ Map.lookup mn byName | mn <- loadOrder mods mainMod ]
    missing <- filterM (fmap not . foreignSupplied) reachable
    let severity = maybe "Warning: " (const "Error: ") mainMod
    forM_ missing $ \m -> do
      let P.ModuleName name = CoreFn.moduleName m
      hPutStrLn stderr $ severity ++ T.unpack name
        ++ " has foreign imports and no Python file for them. Looked for "
        ++ foreignBeside m ++ " and " ++ foreignInFfiDirectory m
        ++ ", from the directory purepy was run in."
    case mainMod of
      Just _ | not (null missing) -> exitFailure
      _ -> pure ()

    -- Entry point. Named __main__.py (run with `python3 OUTPUT_DIR`):
    -- a file named main.py would OVERWRITE the module file of a
    -- PureScript module called Main on case-insensitive filesystems
    -- (macOS APFS), and dunder names can never collide with PureScript
    -- module names.
    case mainMod of
      Just _ -> do
        TIO.writeFile (outputDir opts </> "__main__.py") $ T.unlines
          [ "# Generated by purepy - program entry point"
          , "import os"
          , "import sys"
          , "sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))"
          , "import Main"
          , "Main.main()"
          ]
        putStrLn $ "Run with: python3 " ++ outputDir opts
      Nothing ->
        putStrLn "No Main module found - no __main__.py entry point generated"

    putStrLn "Done!"

-- | Full text of one generated module file
moduleFile :: Known -> CoreFn.Module CoreFn.Ann -> T.Text
moduleFile known cfModule =
  let mn@(P.ModuleName name) = CoreFn.moduleName cfModule
      isPrimModule (P.ModuleName n) = T.isPrefixOf "Prim" n
      imports = dedupe
        [ depMn
        | depMn <- map snd (CoreFn.moduleImports cfModule) ++ aliasImports known cfModule
        , depMn /= mn
        , not (isPrimModule depMn)
        ]
      foreigns = CoreFn.moduleForeign cfModule
  in T.unlines $
       [ "# Generated by purepy from PureScript module: " <> name
       , "# Do not edit this file directly"
       , "from _purepy_runtime import _runtime_lazy, _js_number_string, _tco_run, _pattern_fail, _len, _mk, _num_div, _int32"
       ]
         -- Aliased into the reserved module namespace so a user identifier
         -- cannot rebind an imported module (tests/purs/passing/4174).
       ++ [ "import " <> pyModuleName depMn <> " as " <> pyModuleAlias depMn
          | depMn <- imports ]
       ++ (if null foreigns
             then []
             else [ "from " <> pyForeignModuleName mn <> " import ("
                    <> T.intercalate ", " (map identToPyName foreigns) <> ")" ])
       ++ [ "" , generateModulePy known cfModule ]

dedupe :: Ord a => [a] -> [a]
dedupe = go Set.empty
  where
    go _ [] = []
    go seen (x:xs)
      | x `Set.member` seen = go seen xs
      | otherwise = x : go (Set.insert x seen) xs

-- | Topologically-ordered module list (dependencies first). When a Main
-- module exists, restrict to its transitive closure; otherwise load
-- everything. (Used only to find foreigns nothing supplies - Python needs
-- no loader.)
loadOrder :: [CoreFn.Module CoreFn.Ann] -> Maybe (CoreFn.Module CoreFn.Ann) -> [P.ModuleName]
loadOrder mods mainMod =
  let compiled = Set.fromList (map CoreFn.moduleName mods)
      depsOf = Map.fromList
        [ ( CoreFn.moduleName m
          , dedupe [ d | d <- map snd (CoreFn.moduleImports m)
                       , d /= CoreFn.moduleName m
                       , d `Set.member` compiled ] )
        | m <- mods ]
      roots = case mainMod of
        Just m -> [CoreFn.moduleName m]
        Nothing -> map CoreFn.moduleName mods
      -- DFS post-order: dependencies emitted before dependents
      visit (visited, acc) mn
        | mn `Set.member` visited = (visited, acc)
        | otherwise =
            let (visited', acc') =
                  foldl visit (Set.insert mn visited, acc)
                        (Map.findWithDefault [] mn depsOf)
            in (visited', acc' ++ [mn])
  in snd (foldl visit (Set.empty, []) roots)

-- | Where a module's own foreign file is: beside its @.purs@, as purs finds
-- @Foo.js@ beside @Foo.purs@. CoreFn records the source path relative to the
-- directory purs ran in, so purepy has to run in the same one. For a
-- dependency the path reaches into its sources
-- (@.spago\/p\/\<package>\/src\/...@), which is how a library carries one.
foreignBeside :: CoreFn.Module CoreFn.Ann -> FilePath
foreignBeside m = dropExtension (CoreFn.modulePath m) <> ".py"

-- | The older layout: one flat directory, always the taking program's.
foreignInFfiDirectory :: CoreFn.Module CoreFn.Ann -> FilePath
foreignInFfiDirectory m = ffiDirectory </> pyForeignFileName (CoreFn.moduleName m)

ffiDirectory :: FilePath
ffiDirectory = "ffi-py"

-- | Copy ./ffi-py into the output directory: all of it, because it also holds
-- helper files that are no module's foreign.
copyFfiDirectory :: FilePath -> IO ()
copyFfiDirectory outDir = do
  exists <- doesDirectoryExist ffiDirectory
  when exists $ do
    files <- glob (ffiDirectory </> "*.py")
    forM_ files $ \f -> do
      copyFile f (outDir </> takeFileName f)
      putStrLn $ "FFI (user, ffi-py): " ++ takeFileName f

-- | Copy the foreign file beside one module, if it has foreign imports and
-- there is such a file, under the name the generated module imports.
copyForeignBeside :: FilePath -> CoreFn.Module CoreFn.Ann -> IO ()
copyForeignBeside outDir m = unless (null (CoreFn.moduleForeign m)) $ do
  let beside = foreignBeside m
  exists <- doesFileExist beside
  when exists $ do
    copyFile beside (outDir </> pyForeignFileName (CoreFn.moduleName m))
    putStrLn $ "FFI (user, beside the module): " ++ beside

-- | Whether anything supplies a module's foreigns. Asks the sources and never
-- the output directory, which may hold a copy from an earlier build.
foreignSupplied :: CoreFn.Module CoreFn.Ann -> IO Bool
foreignSupplied m
  | null (CoreFn.moduleForeign m) = pure True
  | pyForeignFileName (CoreFn.moduleName m) `elem` map fst builtinForeigns = pure True
  | otherwise = (||) <$> doesFileExist (foreignBeside m)
                     <*> doesFileExist (foreignInFfiDirectory m)

-- | Runtime support module
generateRuntime :: FilePath -> IO ()
generateRuntime dir = TIO.writeFile (dir </> "_purepy_runtime.py") $ T.unlines
  [ "# PureScript Python Runtime"
  , "# Generated by purepy"
  , "import functools as _functools"
  , "import math as _math"
  , "import sys as _sys"
  , ""
  , "# Generated code multiplies Python frames per PS call; the corpus's"
  , "# non-trampolined recursion needs headroom over CPython's default 1000."
  , "_sys.setrecursionlimit(10000)"
  , ""
  , "# len, captured: generated pattern-match code must not depend on the"
  , "# builtin name being unshadowed in the importing module."
  , "_len = len"
  , ""
  , "def _pattern_fail(module_name):"
  , "    raise RuntimeError(\"Pattern match failed in module \" + module_name)"
  , ""
  , "# Non-finite Number literals, named rather than spelled inline: a"
  , "# PureScript binding called `float` would shadow the builtin at module"
  , "# level and break float(\"inf\")."
  , "_pos_inf = _math.inf"
  , "_neg_inf = -_math.inf"
  , "_nan = _math.nan"
  , ""
  , "# Primitive-operation helpers. The optimizer IR lowers arithmetic to"
  , "# PrimOps with no foreign to fall back on, so these hold the semantics"
  , "# that Data_EuclideanRing_foreign and Data_Int_Bits_foreign hold for the"
  , "# oracle lane -- ONE definition each, shared by both lanes."
  , "def _int32(n):"
  , "    m = n % 4294967296"
  , "    return m - 4294967296 if m >= 2147483648 else m"
  , ""
  , "# Euclidean int division, matching Data.EuclideanRing's JS foreign:"
  , "# division by zero is 0, not an exception."
  , "def _int_div(x, y):"
  , "    if y == 0:"
  , "        return 0"
  , "    # Euclidean: floor division only for a positive divisor (see intDiv)."
  , "    return x // y if y > 0 else -(x // -y)"
  , ""
  , "# JS float division: 1/0 = Infinity, -1/0 = -Infinity, 0/0 = NaN."
  , "# Python raises ZeroDivisionError instead, so the zero case is explicit."
  , "def _num_div(n1, n2):"
  , "    if n2 != 0.0:"
  , "        return n1 / n2"
  , "    if n1 == 0.0 or _math.isnan(n1):"
  , "        return _math.nan"
  , "    neg = _math.copysign(1.0, n1) * _math.copysign(1.0, n2) < 0"
  , "    return -_math.inf if neg else _math.inf"
  , ""
  , "# Close a lifted lambda (module-level def) back over its free"
  , "# variables, restoring a unary closure. See the lambda-lifting note"
  , "# in the code generator: CPython caps paren nesting, so lambdas are"
  , "# hoisted to flat defs and re-curried here."
  , "#"
  , "# _mk(f, *env) is functools.partial(f, *env): env is captured by value"
  , "# when the closure is built, exactly as `lambda x: f(*env, x)` did, but"
  , "# calling it enters f directly instead of through an extra Python frame"
  , "# (C-level partial_call). Measured: closure call 85 -> 45 ns, build"
  , "# 87 -> 57 ns. The closure is a functools.partial, not a FunctionType;"
  , "# no shim or runtime helper introspects callables."
  , "_mk = _functools.partial"
  , ""
  , "# The TCO dispatch loop: loop returns (1, args) to continue or"
  , "# (0, result) to stop. Function-call-per-iteration so closures created"
  , "# in the loop body capture per-iteration bindings."
  , "def _tco_run(loop, args):"
  , "    r = (1, args)"
  , "    while r[0] == 1:"
  , "        r = loop(*r[1])"
  , "    return r[1]"
  , ""
  , "# Lazy initialization wrapper for mutually recursive top-level bindings."
  , "# state: 0 = uninitialized, 1 = initializing, 2 = done"
  , "def _runtime_lazy(name, module_name, init):"
  , "    state = [0, None]"
  , "    def thunk():"
  , "        if state[0] == 2:"
  , "            return state[1]"
  , "        if state[0] == 1:"
  , "            raise RuntimeError(name + \" was needed before it finished initializing (module \" + module_name + \")\")"
  , "        state[0] = 1"
  , "        state[1] = init()"
  , "        state[0] = 2"
  , "        return state[1]"
  , "    return thunk"
  , ""
  , "# JS Number.prototype.toString formatting, built on Python's shortest-"
  , "# roundtrip repr (same digits, different placement rules). Decimal"
  , "# notation for 1e-6 <= |n| < 1e21, exponential with explicit sign"
  , "# otherwise, integer-valued doubles without a point. Used by the"
  , "# Data.Show and Data.Number.Format shims."
  , "def _js_number_string(n):"
  , "    # Coerce FIRST. A PureScript Number is an IEEE double, but one that"
  , "    # crossed an FFI seam may arrive as any object that IS a double"
  , "    # without BEING a `float` -- numpy.float64 above all, since numpy is"
  , "    # exactly what a purepy program reaches Python for."
  , "    #"
  , "    # This is not defensive coding. `repr(numpy.float64(399.7569))` was"
  , "    # `399.7569` under numpy 1.x and is `np.float64(399.7569)` under"
  , "    # numpy 2.x, and the digit-placement code below strips `.` out of the"
  , "    # mantissa -- so `show` printed 3997569 for 399.7569 and 10 for 1.0."
  , "    # Silently, with no exception, in any program that shows a number it"
  , "    # got back from numpy/scipy/pandas. Found 2026-08-02 by a checksum"
  , "    # gate in perf-seam, not by any test."
  , "    n = float(n)"
  , "    if _math.isnan(n):"
  , "        return \"NaN\""
  , "    if n == _math.inf:"
  , "        return \"Infinity\""
  , "    if n == -_math.inf:"
  , "        return \"-Infinity\""
  , "    if n == 0.0:"
  , "        return \"0\""
  , "    s = repr(n)"
  , "    neg = s.startswith(\"-\")"
  , "    if neg:"
  , "        s = s[1:]"
  , "    parts = s.split(\"e\")"
  , "    mant = parts[0]"
  , "    ex = int(parts[1]) if len(parts) == 2 else 0"
  , "    dot = mant.find(\".\")"
  , "    intlen = len(mant) if dot == -1 else dot"
  , "    digits = mant.replace(\".\", \"\")"
  , "    pp = intlen + ex      # decimal point position: n = 0.digits * 10^pp"
  , "    k0 = len(digits)"
  , "    digits = digits.lstrip(\"0\")"
  , "    pp -= k0 - len(digits)"
  , "    digits = digits.rstrip(\"0\")"
  , "    k = len(digits)"
  , "    if k <= pp <= 21:"
  , "        body = digits + \"0\" * (pp - k)"
  , "    elif 0 < pp <= 21:"
  , "        body = digits[:pp] + \".\" + digits[pp:]"
  , "    elif -6 < pp <= 0:"
  , "        body = \"0.\" + \"0\" * (-pp) + digits"
  , "    else:"
  , "        e = pp - 1"
  , "        body = (digits[0] + (\".\" + digits[1:] if k > 1 else \"\")"
  , "                + \"e\" + (\"+\" if e >= 0 else \"-\") + str(abs(e)))"
  , "    return \"-\" + body if neg else body"
  , ""
  , "# The keys of a Foreign.Object (and of a JSON object), in the order"
  , "# JavaScript enumerates them: keys that are array indices (\"0\", \"7\", \"42\";"
  , "# an integer below 2**32 - 1 written with no leading zero) first, ascending"
  , "# numerically, then every other key in the order it was first inserted. A"
  , "# dict already keeps the second order, so only index keys cost anything, and"
  , "# an object with none of them returns at the first test. See ADR-0005."
  , "def _object_keys(m):"
  , "    index = None"
  , "    for k in m:"
  , "        c = k[:1]"
  , "        if \"0\" <= c <= \"9\" and _is_array_index(k):"
  , "            if index is None:"
  , "                index = []"
  , "            index.append(k)"
  , "    if index is None:"
  , "        return list(m)"
  , "    index.sort(key=int)"
  , "    taken = set(index)"
  , "    return index + [k for k in m if k not in taken]"
  , ""
  , "def _is_array_index(k):"
  , "    if k == \"0\":"
  , "        return True"
  , "    return (k[0] != \"0\" and len(k) <= 10 and k.isascii() and k.isdigit()"
  , "            and int(k) < 4294967295)"
  ]
