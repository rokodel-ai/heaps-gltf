# heaps-gltf

glTF 2.0 models (`.gltf`, `.glb`) for [Heaps](https://heaps.io). Each model is converted to Heaps' own
model format, HMD, so Heaps loads, draws and animates it as it does a converted FBX: meshes,
materials and textures, node hierarchies, skins, animations, and morph targets.

Two ways in:

- **As a resource.** A `.glb` under `res/` is converted when the game is built, as an `.fbx` is.
- **At run time.** The bytes of a file (one a player picks, one fetched) are converted in memory.

Every Khronos glTF test model it can read is checked against an independent glTF evaluator: the
triangles Heaps draws, at rest and through each animation, must be where glTF puts them. See
[Tests](#tests).

**[The gallery](https://rokodel-ai.github.io/heaps-gltf/)** shows every test file in the browser:
the reference picture beside what heaps-gltf draws, live, with the test result. It is built and
published by CI on each push to `main`.

> **This project is written entirely by AI.** The code, the tests, the gallery and this README were
> written by Claude (Anthropic's AI model) in Claude Code, directed and reviewed by a person. No line
> was written by hand.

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
emission, double-sided, unlit, alpha blend and mask, texture wrap, filter and transform, and morph
targets. With Heaps' PBR renderer it also gives metal, roughness and occlusion. It also keeps a mesh
that hangs on a bone attached to that bone. `hxd.Res.x.toHmd().makeObject()` also works, without
those settings.

Morph targets (blend shapes) play with the model's animations. Their weights can also be set by hand:

```haxe
var morph = GltfModel.morphOf(face);   // null when the mesh has none
morph.setWeight(morph.targetIndex("smile"), 0.8);
```

A model from bytes, converted as it is loaded:

```haxe
var model = GltfModel.fromBytes("fox.glb", bytes);
// A .gltf with its .bin and images beside it: give their bytes by name.
var model = GltfModel.fromBytes("fox.gltf", bytes, name -> files.get(name));
// Many models that name one picture: make its texture once and give it to each.
var model = GltfModel.fromBytes("tree.gltf", bytes, name -> files.get(name), null, path -> textureOnce(path));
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

A folder's `props.json` can set two things for the models in it:

- `sampling`: the animation rate. The default is 30 frames a second: glTF keys can be at any time,
  and HMD's are evenly spaced.
- `maxBones`: the most joints one draw of a skinned mesh may use (default 255). A skin that uses
  more is drawn in parts. For a web build use 64 or fewer: WebGL gives a shader few uniforms, and
  each joint takes 3.

```json
{ "fs.convert": { "glb,gltf": { "convert": "hmd", "sampling": 60, "maxBones": 64 } } }
```

`ToHmd.convert(gltf, options)` and `GltfModel.fromBytes(name, bytes, resolve, options)` take
`sampling`, `maxBones`, `texturePath` (how the HMD names an image file) and `scene`.

## What is converted

| glTF | In Heaps |
|---|---|
| Nodes, TRS or matrix | Objects with their positions; a mirrored node's mesh is drawn the right way out |
| Meshes, triangles, strips and fans, indexed or not | One geometry per mesh, a part per material |
| Positions, normals, tangents, UV 0 and 1, colours | The same, normals made flat where missing (flat also once skinned or morphed), tangents made where a normal map needs them; a colour's alpha kept where it is not all 1 |
| Points and lines (`POINTS`, `LINES`, `LINE_LOOP`, `LINE_STRIP`) | Kept beside the HMD and drawn as lines by `GltfModel`, a point as a small cross |
| Quantized attributes (`KHR_mesh_quantization`), sparse accessors | Read as floats |
| Skins, up to 8 influences | One skeleton per set of skins that share joints, 4 influences (the strongest, renormalized); drawn in parts of `maxBones` joints when it uses more |
| Morph targets: positions, normals, tangents; their weights animated | Applied on the CPU and sent to the GPU when the weights change (each object has its own); names from `extras.targetNames` |
| Animations: translation, rotation, scale, morph weights; step, linear, cubic spline | Sampled to HMD frames |
| Materials | Base colour and its texture, normal map at its strength (`scale`), emission (and `KHR_materials_emissive_strength`), alpha blend and mask (its cut-off); metal, roughness and occlusion with Heaps' PBR renderer, where blended, unlit and emissive surfaces are drawn in its forward passes |
| Samplers | Wrap; the magnification filter (Heaps has one filter for both ways); mipmaps as the minification filter asks, made when the image is loaded |
| `KHR_texture_transform` | Offset, rotation and scale baked into the UVs |
| Wrap across and down different | A shader wraps each way as the sampler says |
| Double-sided materials | Back faces drawn and lit as the side they show |
| `EXT_mesh_gpu_instancing` | An object for each instance |
| `EXT_meshopt_compression`, `KHR_meshopt_compression` | Decompressed when read: every mode and filter |
| `KHR_materials_unlit` | No lighting |
| Embedded and external images, PNG and JPEG | Textures; embedded ones kept in the file |
| Cameras | A node with its field of view (`CameraFOVY`) |
| Lights (`KHR_lights_punctual`): directional, point, spot | Heaps lights on their nodes, made by `makeObject()` (`makeObject(false)` leaves them out; `model.lights()` lists them). With the PBR renderer a point or spot light fades as glTF's do, 1 / d² to its range; intensity is taken as Heaps' light power, as three.js does. A light on a joint follows it |

Heaps space is Z up and left-handed. glTF's Y-up axes become Heaps' the way Heaps' own FBX import
does it: a GLB and an FBX of the same model sit in the same place (`PipelineTest` checks this). The
change is made in the data, so the model's root has no extra rotation.

Heaps' default renderer draws colours as they are, with no gamma: glTF's colour factors and vertex
colours, which are linear, are turned to sRGB for it, so they look as in a glTF viewer. With the PBR
renderer they are left linear.

### Not yet

- **One texture transform per material**: the UVs carry one. A material whose textures have
  different transforms uses the base colour's, with a warning.
- **Wrap across and down different** works on the base colour texture only; another texture uses
  the one that isn't repeat, with a warning.
- **Points and lines in a skinned mesh** are left out, with a warning.
- **Lights**: with the PBR renderer, transparent surfaces (drawn in its forward pass) get Heaps'
  own falloff, 1 / (d² + 1), dimmer than glTF's under a metre. Heaps' default renderer has no spot
  light: a spot is a point light there, with a warning. A light's range ignores its node's scale, and
  a light on a skinned node is left out, with a warning.
- **One filter**: Heaps filters an image the same way magnified and shrunk; the magnification
  filter is taken, so a sampler with `magFilter` nearest and no mipmaps shrinks sharp.
- **Draco** (`KHR_draco_mesh_compression`), **KTX2** and **WebP** images are refused (an image only
  in an extension is left out, with a warning).
- **An instanced skin** draws its first instance only, with a warning.
- **Extensions a file requires** but this library does not read are refused, as glTF says a reader
  must. That includes `KHR_materials_pbrSpecularGlossiness`.
- **More than one scene**: only the file's default scene, with a warning.
- **Names** are made ASCII and unique for HMD; `model.originalName(name)` gives the glTF name.
- **The runtime on JavaScript** is checked by hand (`node tools/run.mjs web`), not by the test run.
  The converter is checked on both: `node tools/run.mjs js` converts every test file on HashLink
  and on node and compares the results.

## How it is stored

The converted file is a normal HMD that Heaps reads as is. What HMD has no field for goes in a
tail after it, which Heaps does not read: each material's glTF values, embedded images, morph
targets and their animated weights, the original names, and the warnings. `Extra.read(bytes)` reads it back. The tail ends with the four
bytes `HGLX`.

## Tests

```
node tools/run.mjs fetch     # the Khronos test files, once (~300 MB, into test/samples/)
node tools/run.mjs test      # build and run every test; a window opens while they run
node tools/run.mjs js        # the converter on node and on HashLink: the same output for every file
node tools/run.mjs web       # the runtime in a browser (WebGL): the gallery and the runtime check
node tools/run.mjs site      # the gallery as static files to publish, in build/site/ (after test)
node tools/run.mjs all       # fetch if needed, build the command-line tool, run the tests and js
```

`run.mjs web` serves two pages on 127.0.0.1:8137 until it is stopped:

- **The gallery**, `/test/web/gallery.html`: every test file, its reference picture beside what
  heaps-gltf draws, with the test result; select a card to turn it in a live viewer beside the
  reference (the Asset Generator's animated references play in step with it; a sample model's is a
  screen recording at its own speed), play its animations, move its morph sliders, step through
  the files with ← and →, and see both pictures full screen with F. Notes typed under a file are
  kept in `test/review-notes.json` (not in the published gallery). Files that must be refused show
  the error they get. It draws with Heaps' PBR renderer: the Asset Generator's files under a grey
  environment and a sun, at levels measured against its still pictures and its animated ones
  (dimmer); the sample models under a studio photograph (`test/web/env/`, CC0 from Poly Haven) and
  a sun from the upper left, tone mapped as Khronos' viewer does. A model with its own lights is
  drawn by them, with the studio dimmed and no sun.
- **The runtime check**, `/test/web/`: 16 models loaded in one scene; it reports the errors.

- **UnitTest**: GLB chunks, every accessor kind (component types, stride, sparse, matrix
  padding), refusals, the matrix and axis code, morph weights, and meshopt: every compressed view
  of Khronos' test file against its uncompressed copy, and the stream's two versions against each
  other.
- **PipelineTest**: a `.glb` in a resource folder, converted by Heaps' file system when opened, its
  texture found. Heaps' FBX import and this library's GLB import of the same Kenney model, triangle
  by triangle.
- **ConformanceTest**: the [glTF Asset Generator](https://github.com/KhronosGroup/glTF-Asset-Generator)
  files (236 that must load, 16 that must be refused) and 64
  [glTF Sample Assets](https://github.com/KhronosGroup/glTF-Sample-Assets) models in every variant
  they come in (`.gltf`, `.glb`, embedded, quantized, Draco, meshopt). Each is converted, loaded by
  Heaps, and its drawn triangles compared with an independent evaluator's (`test/Oracle.hx`): at
  rest, and at the first, middle and last frame of every animation, skins and morph targets
  included. The skinned models again with skins drawn in parts of 12 joints. A file that needs an
  extension this library doesn't read must be refused. `test/out/conformance.md` gets a row per
  file. Today: 342 match, 42 are refused as they should be, none differ.
- **RenderTest**: 30 sample models (one also from below; two lit by their own lights) and a Kenney character drawn by Heaps off screen, into
  `test/out/render/`, with `index.html` showing each beside the Khronos screenshot. That is where
  textures the wrong way round, missing vertex colours or wrong alpha show. A drawing is compared
  with `test/golden/` when there is one. Goldens hold for one GPU and driver, so yours aren't in the
  repository: look at the page, then keep the drawings with `HEAPS_GLTF_UPDATE_GOLDENS=1`. A skin
  drawn in parts must look as it does drawn whole.

Four settings for a run: `HEAPS_GLTF_ONLY=RenderTest,UnitTest` runs only those classes,
`HEAPS_GLTF_MODELS=Duck,Fox` draws only those models in RenderTest, `HEAPS_GLTF_GOLDENS=<folder>`
compares with goldens in another folder, and `HEAPS_GLTF_VERBOSE=1` prints a line per file with its
time. The whole run takes about 30 seconds.

### On GitHub

`.github/workflows/tests.yml` runs everything on each push and pull request: Ubuntu, HashLink built
from the same commit as `hlsdl`, the samples fetched, the tests drawn by Mesa's software renderer
(llvmpipe) in a virtual X display, then the HashLink and JavaScript comparison. llvmpipe draws the
same on every machine, so its goldens are in the repository, in `test/golden-llvmpipe/`. To renew
them after a change that is meant to change the drawings, run the workflow by hand with "Write the
goldens", look at the `render` artifact, and commit its `golden-llvmpipe` folder.

On `main`, when the tests pass, the same job writes the gallery with `run.mjs site` (the page, its
code, the test report and the Khronos files it shows) and publishes it to GitHub Pages:
https://rokodel-ai.github.io/heaps-gltf/.

`tools/fetch.mjs` pins both repositories to a commit and leaves out any model whose licence forbids
changes or commercial use. Neither is in this repository.

Test model in `test/assets/`: [Kenney Mini Characters](https://kenney.nl/assets/mini-characters)
(CC0).

## Licence

MIT: [LICENSE](LICENSE).

## Releases

A new `version` in `haxelib.json` is released once the tests pass on `main`
(`.github/workflows/release.yml`): the tag `v<version>`, a GitHub release with the library's zip,
and the same zip on haxelib. It needs the repository secret `HAXELIB_PASSWORD`; without it nothing
is released, and the workflow can be run by hand once the secret is there.
