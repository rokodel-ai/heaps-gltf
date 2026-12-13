import hxd.fmt.gltf.GltfModel;
import sys.FileSystem;
import sys.io.File;
import utest.Assert;

/**
	What the geometry check cannot see: textures the right way round, vertex colours, alpha, two
	sides, mirrored nodes. Each model is drawn by Heaps off screen, from glTF's front (+Z), lit from
	the camera, into test/out/render/<name>.png, and test/out/render/index.html shows each beside the
	Khronos screenshot of it, to be looked at.

	A drawing is compared with test/golden/<name>.png when there is one: goldens are drawings a
	person has looked at and kept (`HEAPS_GLTF_UPDATE_GOLDENS=1` writes them). They hold for one GPU
	and driver; on another machine expect small differences and look at the page.
**/
class RenderTest extends utest.Test {
	static final SIZE = 256;
	static final OUT = "test/out/render";
	// HEAPS_GLTF_GOLDENS=test/golden-llvmpipe: another folder (CI keeps Mesa's software drawings there).
	static final GOLDEN = {
		final dir = Sys.getEnv("HEAPS_GLTF_GOLDENS");
		dir == null || dir == "" ? "test/golden" : dir;
	};

	/** Sample models, each chosen for what it shows. **/
	static final MODELS = [
		"TextureCoordinateTest", // UV origin: the texture's corners where glTF puts them
		"OrientationTest", // node rotations, which way is up and front
		"BoxTextured",
		"BoxVertexColors",
		"VertexColorTest", // COLOR_0 multiplies the base colour
		"AlphaBlendModeTest", // OPAQUE, MASK with cut-offs, BLEND
		"TwoSidedPlane", // doubleSided
		"NegativeScaleTest", // mirrored nodes, the right faces outward
		"TextureSettingsTest", // wrap and filter per sampler
		"MultiUVTest", // TEXCOORD_1
		"NormalTangentMirrorTest", // normal map with mirrored UVs
		"Duck",
		"Fox", // embedded texture, skinned
		"CesiumMan", // skinned
		"BrainStem",
		"WaterBottle",
		"Lantern",
		"Avocado",
		"Suzanne",
		"MetalRoughSpheres",
		"TextureTransformTest", // KHR_texture_transform: offset, rotation, scale
		"TextureTransformMultiTest",
		"EmissiveStrengthTest", // emission, KHR_materials_emissive_strength
		"UnlitTest",
		"SimpleInstancing", // EXT_mesh_gpu_instancing
		"MorphPrimitivesTest", // morph targets at the mesh's weights, sent to the GPU
		"MorphStressTest",
		"MeshoptCubeTest", // meshopt; a material shared by meshes with and without vertex colours
		"TwoSidedPlane:under", // the back face, lit as the side it shows
		"PointLightIntensityTest", // KHR_lights_punctual: coloured point lights, on the default renderer
		"DirectionalLight", // KHR_lights_punctual: a directional light
	];

	final rows:Array<{name:String, ours:String, theirs:Null<String>, note:String}> = [];

	@:timeout(600000)
	function testRender() {
		FileSystem.createDirectory(OUT);
		final update = Sys.getEnv("HEAPS_GLTF_UPDATE_GOLDENS") == "1";
		if (update)
			FileSystem.createDirectory(GOLDEN);
		final files:Array<{name:String, path:String, shot:Null<String>}> = [];
		// HEAPS_GLTF_MODELS=Duck,Fox: only those (and no golden of the rest is looked at).
		final models = Sys.getEnv("HEAPS_GLTF_MODELS");
		final picked = models == null || models == "" ? null : models.split(",");
		if (Samples.fetched())
			for (entry in MODELS) {
				final m = entry.split(":")[0];
				if (picked != null && picked.indexOf(m) < 0)
					continue;
				final dir = Samples.SAMPLES + "/" + m;
				final gltf = dir + "/glTF/" + m + ".gltf";
				final glb = dir + "/glTF-Binary/" + m + ".glb";
				final path = FileSystem.exists(gltf) ? gltf : FileSystem.exists(glb) ? glb : null;
				if (path != null)
					files.push({name: StringTools.replace(entry, ":", "-"), path: path, shot: screenshot(dir)});
			}
		if (picked == null || picked.indexOf("kenney-character-male-a") >= 0)
			files.push({name: "kenney-character-male-a", path: "test/assets/kenney-mini-characters/character-male-a.glb", shot: null});

		var compared = 0;
		for (f in files) {
			final px = draw(f.path, StringTools.endsWith(f.name, "-under"));
			final ours = OUT + "/" + f.name + ".png";
			File.saveBytes(ours, px.toPNG());
			var note = "";
			final golden = GOLDEN + "/" + f.name + ".png";
			if (update) {
				File.copy(ours, golden);
				note = "golden written";
			} else if (FileSystem.exists(golden)) {
				final d = difference(px, hxd.res.Any.fromBytes(golden, File.getBytes(golden)).toImage().getPixels());
				compared++;
				note = 'differs from its golden in ${Math.round(d * 10000) / 100}% of pixels';
				Assert.isTrue(d < 0.01, '${f.name}: $note (see $ours and $golden)');
			} else
				note = "no golden";
			rows.push({name: f.name, ours: f.name + ".png", theirs: f.shot, note: note});
		}
		writePage();
		if (compared == 0 && !update)
			Sys.println('No goldens to compare with: look at $OUT/index.html, then keep the drawings with HEAPS_GLTF_UPDATE_GOLDENS=1.');
		Assert.isTrue(rows.length > 0);
	}

	/** A skin drawn in parts (maxBones) looks as it does drawn whole: the split palettes reach the shader. **/
	function testSplitSkinDraws() {
		if (!Samples.fetched())
			return;
		FileSystem.createDirectory(OUT);
		for (m in ["Fox", "BrainStem"]) {
			final path = Samples.SAMPLES + "/" + m + "/glTF/" + m + ".gltf";
			final whole = draw(path), split = draw(path, false, {maxBones: 12});
			File.saveBytes(OUT + "/" + m + "-split.png", split.toPNG());
			final d = difference(whole, split);
			Assert.isTrue(d < 0.001, '$m drawn in parts differs from it drawn whole in ${Math.round(d * 10000) / 100}% of pixels');
		}
	}

	/** One model drawn off screen: its bounds filling the picture, seen from glTF's front. **/
	static function draw(path:String, under = false, ?options:hxd.fmt.gltf.ToHmd.ToHmdOptions):hxd.Pixels {
		final f = Samples.open(path);
		final model = GltfModel.fromBytes(f.name, f.bytes, f.resolve, options);
		final scene = new h3d.scene.Scene();
		final obj = model.makeObject();
		scene.addChild(obj);

		final b = obj.getBounds();
		final c = b.getCenter();
		final radius = Math.max(b.getSize().length() / 2, 1e-6);
		final cam = scene.camera;
		cam.fovY = 30;
		final dist = radius / Math.tan(cam.fovY * Math.PI / 360) * 1.05;
		// glTF's front, +Z, is Heaps' +X (glTF (x, y, z) is Heaps (z, -x, y)), a little from above.
		final dir = new h3d.Vector(1, 0, under ? -0.6 : 0.25);
		dir.normalize();
		cam.target.set(c.x, c.y, c.z);
		cam.pos.set(c.x + dir.x * dist, c.y + dir.y * dist, c.z + dir.z * dist);
		cam.up.set(0, 0, 1);
		cam.zNear = dist * 0.01;
		cam.zFar = dist * 10;

		// A model with lights of its own is lit by them, and a little ambient light; with no shadows,
		// which this renderer casts from straight above whatever the lights are.
		final own = model.lights().length > 0;
		if (own)
			for (m in obj.getMaterials())
				m.receiveShadows = false;
		final ls = Std.downcast(scene.lightSystem, h3d.scene.fwd.LightSystem);
		if (ls != null)
			ls.ambientLight.set(own ? 0.1 : 0.4, own ? 0.1 : 0.4, own ? 0.1 : 0.4);
		if (!own)
			new h3d.scene.fwd.DirLight(new h3d.Vector(-1, 0.3, -0.6), scene);

		final engine = h3d.Engine.getCurrent();
		final target = new h3d.mat.Texture(SIZE, SIZE, [Target]);
		target.depthBuffer = new h3d.mat.Texture(SIZE, SIZE, null, Depth24Stencil8);
		engine.begin();
		engine.pushTarget(target);
		engine.clear(0xFF56606A, 1);
		scene.render(engine);
		engine.popTarget();
		final px = target.capturePixels();
		engine.end();
		target.depthBuffer.dispose();
		target.dispose();
		scene.dispose();
		return px;
	}

	/** The share of pixels that differ visibly (by more than 24 of 255 in a channel). **/
	static function difference(a:hxd.Pixels, b:hxd.Pixels):Float {
		if (a.width != b.width || a.height != b.height)
			return 1;
		a.convert(RGBA);
		b.convert(RGBA);
		var off = 0;
		for (y in 0...a.height)
			for (x in 0...a.width) {
				final p = a.getPixel(x, y), q = b.getPixel(x, y);
				for (s in [0, 8, 16, 24])
					if (Std.int(Math.abs(((p >>> s) & 0xFF) - ((q >>> s) & 0xFF))) > 24) {
						off++;
						break;
					}
			}
		return off / (a.width * a.height);
	}

	static function screenshot(dir:String):Null<String> {
		final d = dir + "/screenshot";
		if (!FileSystem.exists(d))
			return null;
		for (ext in ["png", "jpg", "gif"])
			if (FileSystem.exists(d + "/screenshot." + ext))
				return d + "/screenshot." + ext;
		return null;
	}

	function writePage() {
		final b = new StringBuf();
		b.add('<!DOCTYPE html>\n<html lang="en"><head><meta charset="utf-8"><title>heaps-gltf renders</title>\n');
		b.add('<style>body{font:14px system-ui,sans-serif;margin:24px;background:#1e2226;color:#dde}table{border-collapse:collapse}');
		b.add('td,th{padding:8px;border-bottom:1px solid #333;vertical-align:top;text-align:left}img{width:256px;height:256px;object-fit:contain;background:#000}</style></head><body>\n');
		b.add('<h1>heaps-gltf: drawn by Heaps, beside the Khronos screenshot</h1>\n');
		b.add('<p>Camera on glTF\'s front (+Z), a little from above; the Khronos screenshots are from their own angles.</p>\n');
		b.add('<table><tr><th>Model</th><th>Heaps</th><th>Khronos</th><th>Golden</th></tr>\n');
		for (r in rows) {
			final theirs = r.theirs == null ? "" : '<img src="../../${r.theirs.substr("test/".length)}" alt="">';
			b.add('<tr><td>${r.name}</td><td><img src="${r.ours}" alt=""></td><td>$theirs</td><td>${r.note}</td></tr>\n');
		}
		b.add('</table></body></html>\n');
		File.saveContent(OUT + "/index.html", b.toString());
	}
}
