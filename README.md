# heaps-gltf

glTF 2.0 models (`.gltf`, `.glb`) for [Heaps](https://heaps.io). Each model is converted to Heaps' own
model format, HMD, so Heaps loads, draws and animates it as it does a converted FBX: meshes,
materials and textures, node hierarchies, skins, and animations.

Two ways in:

- **As a resource.** A `.glb` under `res/` is converted when the game is built, as an `.fbx` is.
- **At run time.** The bytes of a file (one a player picks, one fetched) are converted in memory.

Every Khronos glTF test model it can read is checked against an independent glTF evaluator: the
triangles Heaps draws, at rest and through each animation, must be where glTF puts them. See
[Tests](#tests).

## Use

Add the library and turn on the resource converter in the game's `.hxml`:

```hxml
-lib heaps
-cp ../heaps-gltf/src
--macro hxd.fmt.gltf.Init.setup()
```

Then a `.glb` is a model resource:

```haxe
import hxd.fmt.gltf.GltfModel;

var model = GltfModel.fromResource(hxd.Res.characters.knight);
var knight = model.makeObject();
s3d.addChild(knight);
knight.playAnimation(model.loadAnimation("walk"));
trace(model.animationNames());
```

`GltfModel` also applies the glTF settings that HMD has no field for: base colour, vertex colours,
double-sided, unlit, alpha blend and mask, texture wrap and filter. It also keeps a mesh that hangs
on a bone attached to that bone. `hxd.Res.x.toHmd().makeObject()` also works, without those
settings.

A model from bytes, converted as it is loaded:

```haxe
var model = GltfModel.fromBytes("fox.glb", bytes);
// A .gltf with its .bin and images beside it: give their bytes by name.
var model = GltfModel.fromBytes("fox.gltf", bytes, name -> files.get(name));
for (w in model.warnings) trace(w);
```

From the command line, a `.glb` to an `.hmd` (with `--dump` to see what it holds):

```
haxe tools/gltf2hmd.hxml
hl build/gltf2hmd.hl model.glb [model.hmd] [--sampling 30] [--dump]
```

A `.glb` and an `.fbx` of the same name can't share a folder: Heaps names a converted file by its
path without the extension, so both would become the same `.hmd`.

### Options

A folder's `props.json` can set the animation rate for the models in it. The default is 30
frames a second: glTF keys can be at any time, and HMD's are evenly spaced.

```json
{ "fs.convert": { "glb,gltf": { "convert": "hmd", "sampling": 60 } } }
```

`ToHmd.convert(gltf, options)` takes `sampling`, `texturePath` (how the HMD names an image file) and
`scene`.

## What is converted

| glTF | In Heaps |
|---|---|
| Nodes, TRS or matrix | Objects with their positions; a mirrored node's mesh is drawn the right way out |
| Meshes, triangles, strips and fans, indexed or not | One geometry per mesh, a part per material |
| Positions, normals, tangents, UV 0 and 1, colours | The same, normals made flat where missing, tangents made where a normal map needs them |
| Quantized attributes (`KHR_mesh_quantization`), sparse accessors | Read as floats |
| Skins, up to 8 influences | One skeleton per set of skins that share joints, 4 influences (the strongest, renormalized), up to 255 joints |
| Animations: translation, rotation, scale; step, linear, cubic spline | Sampled to HMD frames |
| Materials | Base colour and its texture, normal map; the rest (metal, roughness, occlusion, emission) kept in the file for a renderer that reads them |
| `KHR_materials_unlit` | No lighting |
| Embedded and external images, PNG and JPEG | Textures; embedded ones kept in the file |
| Cameras | A node with its field of view (`CameraFOVY`) |

Heaps space is Z up and left-handed. glTF's Y-up axes become Heaps' the way Heaps' own FBX import
does it: a GLB and an FBX of the same model sit in the same place (`PipelineTest` checks this). The
change is made in the data, so the model's root has no extra rotation.

### Not yet

- **Morph targets** (blend shapes): meshes are kept in their rest shape, with a warning.
- **`KHR_texture_transform`** offsets, scales and rotations are ignored, with a warning (its
  `texCoord` is read).
- **PBR**: metal, roughness, occlusion and emission are kept in the file, but Heaps' default
  renderer does not use them.
- **Wrapping across and down differently**: a Heaps texture has one wrap for both directions. Where
  a glTF sampler's differ, the one that isn't repeat is used, with a warning.
- **Back faces of double-sided materials** are drawn, but lit as the front faces are, so they
  look darker than in a glTF viewer.
- **Points and lines** are left out, with a warning.
- **Compressed files** are refused: Draco (`KHR_draco_mesh_compression`), meshopt, KTX2 and WebP
  images (an image only in an extension is left out, with a warning).
- **Extensions a file requires** but this library does not read are refused, as glTF says a reader
  must. That includes `KHR_materials_pbrSpecularGlossiness`.
- **More than one scene**: only the file's default scene, with a warning.
- **Names** are made ASCII and unique for HMD; `model.originalName(name)` gives the glTF name.
- **Skins aren't split** by bone count. Up to 255 bones is fine on desktop GPUs; WebGL guarantees
  room for only about 80, where Heaps' FBX import can split a skin.
- Only checked on HashLink. JavaScript should work, but is not tested.

## How it is stored

The converted file is a normal HMD that Heaps reads as is. What HMD has no field for goes in a
tail after it, which Heaps does not read: each material's glTF values, embedded images, the
original names, and the warnings. `Extra.read(bytes)` reads it back. The tail ends with the four
bytes `HGLX`.

## Tests

```
node tools/run.mjs fetch     # the Khronos test files, once (~300 MB, into test/samples/)
node tools/run.mjs test      # build and run every test; a window opens while they run
node tools/run.mjs all       # fetch if needed, build the command-line tool, run the tests
```

- **UnitTest**: GLB chunks, every accessor kind (component types, stride, sparse, matrix
  padding), refusals, and the matrix and axis code.
- **PipelineTest**: a `.glb` in a resource folder, converted by Heaps' file system when opened, its
  texture found. Heaps' FBX import and this library's GLB import of the same Kenney model, triangle
  by triangle.
- **ConformanceTest**: the [glTF Asset Generator](https://github.com/KhronosGroup/glTF-Asset-Generator)
  files (236 that must load, 16 that must be refused) and 52
  [glTF Sample Assets](https://github.com/KhronosGroup/glTF-Sample-Assets) models in every variant
  they come in (`.gltf`, `.glb`, embedded, quantized, Draco, meshopt). Each is converted, loaded by
  Heaps, and its drawn triangles compared with an independent evaluator's (`test/Oracle.hx`): at
  rest, and at the first, middle and last frame of every animation, skins included. A file that
  needs an extension this library doesn't read must be refused. `test/out/conformance.md` gets a
  row per file. Today: 310 match, 44 are refused as they should be, none differ.
- **RenderTest**: 20 sample models and a Kenney character drawn by Heaps off screen, into
  `test/out/render/`, with `index.html` showing each beside the Khronos screenshot. That is where
  textures the wrong way round, missing vertex colours or wrong alpha show. A drawing is compared
  with `test/golden/` when there is one. Goldens hold for one GPU and driver, so they aren't in the
  repository: look at the page, then keep the drawings with `HEAPS_GLTF_UPDATE_GOLDENS=1`.

Two settings for a run: `HEAPS_GLTF_ONLY=RenderTest,UnitTest` runs only those classes, and
`HEAPS_GLTF_VERBOSE=1` prints a line per file with its time. The whole run takes about 30 seconds.

`tools/fetch.mjs` pins both repositories to a commit and leaves out any model whose licence forbids
changes or commercial use. Neither is in this repository.

Test model in `test/assets/`: [Kenney Mini Characters](https://kenney.nl/assets/mini-characters)
(CC0).

## Licence

MIT.
