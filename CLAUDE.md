# heaps-gltf: working on it

glTF 2.0 to Heaps' HMD. [README.md](README.md) says what it does and what it does not yet do. This
file is for an agent changing it.

## Layout

| File | What it is |
|---|---|
| `src/hxd/fmt/gltf/Reader.hx` | GLB/`.gltf` to a `Gltf` (JSON, buffers); `GltfError` for every refusal |
| `src/hxd/fmt/gltf/Accessors.hx` | Accessor data as floats or ints: every component type, stride, sparse, matrix padding |
| `src/hxd/fmt/gltf/Mat.hx` | Column-major 4x4 matrices; glTF to Heaps space (`toHeapsSpace`, `toPosition`) |
| `src/hxd/fmt/gltf/ToHmd.hx` | The converter: nodes, skeletons, geometry, materials, animations |
| `src/hxd/fmt/gltf/Extra.hx` | The tail after the HMD: what HMD has no field for |
| `src/hxd/fmt/gltf/GltfModel.hx` | Run time: a model from a resource or from bytes; `GltfLibrary` applies the tail's materials |
| `src/hxd/fmt/gltf/Convert.hx`, `Init.hx` | Heaps' resource converter, and the macro that turns it on |
| `tools/Gltf2Hmd.hx` | The command-line converter; `--dump` and `.hmd` input print what an HMD holds |
| `tools/fetch.mjs`, `tools/run.mjs` | Fetch the Khronos files; build and run the tests |
| `test/Oracle.hx` | An independent glTF evaluator: it must not share code with `src/` |
| `test/HeapsSide.hx` | Reads back the triangles Heaps draws, skins through Heaps' own palette |

## Commands

```
node tools/run.mjs test [--verbose]          # every test, ~30 s; a window opens while they run
HEAPS_GLTF_ONLY=UnitTest hl build/test.hl    # one class, after haxe test/test.hxml
haxe tools/gltf2hmd.hxml && hl build/gltf2hmd.hl file.glb out.hmd --dump
```

Haxe 4.3.7 through lix (`.haxerc`, `haxe_libraries/`), HashLink 1.15. Tests are HL with SDL: they
need a GPU and open a window.

## Facts that cost time to find

- **Axes**: glTF (x, y, z) is Heaps (z, −x, y), baked into the data; winding is reversed for it.
  That is where Heaps' FBX import puts the same model (`PipelineTest.testFbxParity`).
- **HMD positions**: quaternions are stored as x, y, z with w ≥ 0. `Position.toMatrix` is S·R·T for
  row vectors; a joint's `transpos` is read with `toMatrix(true)`, scale last.
- **One root, one skeleton per joint name**: `Library.makeObject` returns `objs[0]`, and
  `Animation.bind` binds each name once. Skins that share joints are one skeleton. A joint two
  skins bind differently gets a child joint holding the second binding. A skeleton that hangs
  from another's joint is a skin model with `follow`.
- **Stale poses**: Heaps keeps a pose an animation doesn't set, so every animation carries every
  joint and every node any animation moves.
- **`follow` is not applied by Heaps' `makeObject`**: `GltfLibrary.makeGltfObject` does it.
- **Loaders**: `makeObject` needs `hxd.res.Loader.currentInstance`, and Heaps' model cache only
  catches `hxd.res.NotFound` (`NoFiles` in GltfModel.hx).
- **Joint objects update once per drawn frame** (`skin.lastFrame`): a test that reads positions
  without drawing must advance it (`HeapsSide.newFrame`).
- **Heaps' PNG reader** refuses palette images under 8 bits: `GltfLibrary.decodeImage` falls back
  to format's PNG reader.
- **Heaps' 30 s watchdog** stops a long run without a frame: the test main turns it off.
- **Runtime classes stay out of the macro context**: `hxd.fmt.hmd.Library` does not compile on
  eval, so `--interp` scripts cannot use it; build scratch tools for HL.

## Rules

- A converter change that changes the files it writes: raise `version` in `ConvertGLTF2HMD`.
- A new refusal is a `GltfError` with a message that names the file and the thing refused.
- Text people read (warnings, errors, README) is plain English: what is wrong, and what happens.
- `test/samples/`, `test/out/` and `test/golden/` are not committed. Only CC0 files go in
  `test/assets/`, each folder with its licence.
