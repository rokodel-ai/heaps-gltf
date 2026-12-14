# heaps-gltf: working on it

glTF 2.0 to Heaps' HMD. [README.md](README.md) says what it does and what it does not yet do. This
file is for an agent changing it.

## Layout

| File | What it is |
|---|---|
| `src/hxd/fmt/gltf/Reader.hx` | GLB/`.gltf` to a `Gltf` (JSON, buffers); `GltfError` for every refusal; meshopt views decoded here into buffers of their own |
| `src/hxd/fmt/gltf/Meshopt.hx` | The meshopt codecs (attributes v0/v1, triangles, indices) and filters, from the KHR spec |
| `src/hxd/fmt/gltf/Accessors.hx` | Accessor data as floats or ints: every component type, stride, sparse, matrix padding |
| `src/hxd/fmt/gltf/Mat.hx` | Column-major 4x4 matrices; glTF to Heaps space (`toHeapsSpace`, `toPosition`) |
| `src/hxd/fmt/gltf/ToHmd.hx` | The converter: nodes, skeletons, geometry, materials, animations |
| `src/hxd/fmt/gltf/Extra.hx` | The tail after the HMD: what HMD has no field for |
| `src/hxd/fmt/gltf/GltfModel.hx` | Run time: a model from a resource or from bytes; `GltfLibrary` applies the tail's materials, makes morphing primitives and animations |
| `src/hxd/fmt/gltf/Morph.hx` | `MorphModel` (an HMD primitive moved by target weights on the CPU) and `MorphAnimation` (a `BufferAnimation` that also sets weights) |
| `src/hxd/fmt/gltf/Shaders.hx` | The material shaders: per-axis wrap, sRGB vertex colour (with alpha), flat normals, scaled normal map, alpha cut-off, emission, PBR props |
| `src/hxd/fmt/gltf/Lights.hx` | glTF's point and spot lights on PBR: Heaps' lights with a shader that fades as 1 / d² (Heaps' own: 1 / (d² + 1)); `GltfLibrary.makeLight` makes every light |
| `src/hxd/fmt/gltf/Convert.hx`, `Init.hx` | Heaps' resource converter, and the macro that turns it on |
| `tools/Gltf2Hmd.hx` | The command-line converter; `--dump` and `.hmd` input print what an HMD holds |
| `tools/fetch.mjs`, `tools/run.mjs` | Fetch the Khronos files; build and run the tests |
| `test/Oracle.hx` | An independent glTF evaluator: it must not share code with `src/` |
| `test/HeapsSide.hx` | Reads back the triangles Heaps draws, skins through Heaps' own palette (split skins too), morphs from the CPU copy |
| `test/SameOnJs.hx` | The converter for HL and node: `run.mjs js` compares their output for every test file |
| `test/WebCheck.hx`, `test/web/` | The runtime in a browser: `run.mjs web` serves it on 127.0.0.1:8137 |
| `test/Gallery.hx`, `test/web/gallery.*` | The gallery: each test file's reference beside heaps-gltf's picture, from `build/gallery-index.json`; PBR under three measured lights (`looks`; the samples' under the studio HDRI in `test/web/env/`; `heapsGltf.setStudio` / `setLook` in the console try values without a rebuild); notes saved to `test/review-notes.json`; `reviewCapture()` in the page's console writes pictures to `test/out/review/`. Paths are relative to the page, so it also works below a folder (GitHub Pages); `run.mjs site` writes a copy with `published: true` in its index, which hides the notes |

## Commands

```
node tools/run.mjs test [--verbose]          # every test, ~30 s; a window opens while they run
HEAPS_GLTF_ONLY=UnitTest hl build/test.hl    # one class, after haxe test/test.hxml
HEAPS_GLTF_ONLY=RenderTest HEAPS_GLTF_MODELS=Duck hl build/test.hl   # one render, in a second
node tools/run.mjs js                        # the converter on node and HL: the same output
node tools/run.mjs web                       # build the gallery and browser check, serve them (stop it after)
node tools/run.mjs site                      # the gallery as static files, build/site/ (CI publishes it to Pages)
haxe tools/gltf2hmd.hxml && hl build/gltf2hmd.hl file.glb out.hmd --dump
```

Haxe 4.3.7 through lix (`.haxerc`, `haxe_libraries/`), HashLink 1.15. Tests are HL with SDL: they
open a window, and draw on the GPU or, in CI (`.github/workflows/tests.yml`), on Mesa llvmpipe under
xvfb, against the goldens in `test/golden-llvmpipe/` (`HEAPS_GLTF_GOLDENS`).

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
- **Heaps' PNG reader** refuses palette images under 8 bits (in a browser without an error):
  `GltfLibrary.decodeImage` reads those with format's PNG reader, converted to the native format
  (WebGL has no BGRA texture).
- **HXSL cannot override a parent shader's `fragment`** ("Duplicate function name"): to change a
  Heaps light's maths, give the light a shader of its own (`shader = ...`) and copy the params in
  `sync` (`Lights.hx`). The forward pass (`DefaultForward`, transparent surfaces) keeps Heaps' own.
- **Heaps' default renderer shadows everything from straight above** when no light sets its shadow
  map: a recessed surface (PointLightIntensityTest's panels) is black under any light. RenderTest
  turns shadows off for a model with its own lights.
- **Heaps' image loader ignores `MipMapped`**: it sets `customMipLevels` to the file's own level
  count (one for PNG and JPEG), so a texture is made from the pixels for mipmaps. Except a JPEG in
  a browser: Heaps' pixels for it come from NanoJpeg, which cannot read a progressive JPEG
  (CesiumMan's), so the browser decodes it (`browserJpeg`) into a MipMapped texture, `Loading` until done.
- **A `discard` that reads `pixelColor` breaks the shadow pass**: the linker keeps every shader that
  wrote the colour before it, the shadow pass inherits the main pass's shaders, and the shadow
  receiver among them needs `shadow.proj` ("Missing global value"). `AlphaCutoff` works out its own
  alpha instead.
- **Heaps' 30 s watchdog** stops a long run without a frame: the test main turns it off.
- **HXSL init rule**: a var written in `__init__fragment` counts as set only after that init, so
  reading it there fails ("used without being initialized"): rewrite `calculatedUV` in
  `fragment()`. A `@const` false branch still needs its vars set: a shader that would read
  `calculatedUV` with no texture on the material is a class of its own, with its own varying.
- **Heaps' forward renderer has no gamma**: glTF's linear colours are made sRGB for it; not for PBR.
- **Morph targets are not Heaps blendshapes** (those need storage buffers and move positions
  only): `d.shapes` stays empty, the tail holds the targets, `MorphModel` uploads moved vertices.
- **HMD v3 animations are `BufferAnimation`s** (`Library.makeAnimation`), not `LinearAnimation`s.
- **Skin split**: a vertex names a joint by a byte, and Heaps grows each named joint's bounds by the
  vertex even at weight 0 (its 4th weight is `1 - w1 - w2 - w3`, which rounds): a weightless slot
  names a joint the vertex uses. Split groups get their own vertex copies, so no joint-slot colouring.
- **Meshopt**: a literal byte column holds the block's element count, not a multiple of 16; the XOR
  channel's rotation is undone by rotating right; the triangle encoder may start a triangle at
  another corner, so a fallback buffer can differ by rotation.
- **Heaps on JS decodes images by the name's extension**: an embedded image is named by its bytes
  (`.png`, `.jpg`) in `decodeImage`.
- **A material can be shared by meshes with and without colours**: the vertex colour shader goes
  only where the model's geometry has `color` (a vec4 one where its alpha is not all 1).
- **A mesh of only points and lines has no geometry**: an empty one is an empty GPU buffer
  ("bufferSubData: no buffer" in WebGL); its lines are in the extra data.
- **HL vs JS**: HL writes null fields in JSON, JS omits undefined ones; HL prints 15 digits; `-0`
  must be written as `0`; node needs `process.exit` (Heaps' main loop keeps it alive).
- **Runtime classes stay out of the macro context**: `hxd.fmt.hmd.Library` does not compile on
  eval, so `--interp` scripts cannot use it; build scratch tools for HL.

## Rules

- A converter change that changes the files it writes: raise `version` in `ConvertGLTF2HMD`.
- A new refusal is a `GltfError` with a message that names the file and the thing refused.
- Text people read (warnings, errors, README) is plain English: what is wrong, and what happens.
- `test/samples/`, `test/out/` and `test/golden/` are not committed. Only CC0 files go in
  `test/assets/`, each folder with its licence.
