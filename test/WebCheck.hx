import haxe.io.Bytes;
import hxd.fmt.gltf.GltfModel;

/**
	The runtime in a browser (WebGL): models loaded from bytes, drawn in a grid, the animated ones
	played. What it shows: the shaders compile for WebGL (texture transform, wrap, emission, vertex
	colour, back faces), morph targets upload, a skin split by bone count draws. Each model's
	result goes in the page (`#log`); the title says DONE with the number of errors.

	  node tools/run.mjs web     then open the address it prints
**/
class WebCheck extends hxd.App {
	static final MODELS:Array<{path:String, ?maxBones:Int}> = [
		{path: "Fox/glTF-Binary/Fox.glb"},
		{path: "Fox/glTF-Binary/Fox.glb", maxBones: 12},
		{path: "BrainStem/glTF-Binary/BrainStem.glb", maxBones: 16},
		{path: "AnimatedMorphCube/glTF-Binary/AnimatedMorphCube.glb"},
		{path: "MorphPrimitivesTest/glTF-Binary/MorphPrimitivesTest.glb"},
		{path: "TextureTransformTest/glTF/TextureTransformTest.gltf"},
		{path: "TextureSettingsTest/glTF-Binary/TextureSettingsTest.glb"},
		{path: "EmissiveStrengthTest/glTF-Binary/EmissiveStrengthTest.glb"},
		{path: "VertexColorTest/glTF-Binary/VertexColorTest.glb"},
		{path: "TwoSidedPlane/glTF/TwoSidedPlane.gltf"},
		{path: "SimpleInstancing/glTF-Binary/SimpleInstancing.glb"},
		{path: "MeshoptCubeTest/glTF/MeshoptCubeTest.gltf"},
		{path: "UnlitTest/glTF-Binary/UnlitTest.glb"},
		{path: "MetalRoughSpheres/glTF-Binary/MetalRoughSpheres.glb"},
		{path: "CesiumMan/glTF-Binary/CesiumMan.glb"},
		{path: "BoxTextured/glTF-Binary/BoxTextured.glb"},
	];

	static inline final ROOT = "/test/samples/glTF-Sample-Assets/Models/";

	var errors = 0;
	final holders:Array<h3d.scene.Object> = [];
	var placed = 0;

	static function main() {
		new WebCheck();
	}

	override function init() {
		engine.backgroundColor = 0xFF56606A;
		new h3d.scene.fwd.DirLight(new h3d.Vector(-1, 0.3, -0.6), s3d);
		final ls = Std.downcast(s3d.lightSystem, h3d.scene.fwd.LightSystem);
		if (ls != null)
			ls.ambientLight.set(0.4, 0.4, 0.4);
		final cols = 4;
		final rows = Math.ceil(MODELS.length / cols);
		s3d.camera.pos.set(cols * 1.2 + 6, (cols - 1) * 0.6, (rows - 1) * 0.6 + 1.5);
		s3d.camera.target.set(0, (cols - 1) * 0.6, (rows - 1) * 0.6);
		s3d.camera.up.set(0, 0, 1);
		next(0);
	}

	function next(i:Int) {
		if (i >= MODELS.length) {
			js.Browser.document.title = 'DONE $errors errors';
			log('done: $errors errors');
			return;
		}
		final m = MODELS[i];
		load(ROOT + m.path, (bytes, files) -> {
			try {
				final name = m.path.split("/").pop();
				final model = GltfModel.fromBytes(name, bytes, p -> files.get(p), m.maxBones == null ? null : {maxBones: m.maxBones});
				final obj = model.makeObject();
				// Each model fitted in a cell of the grid, a row of 4.
				final b = obj.getBounds();
				final size = Math.max(b.xSize, Math.max(b.ySize, b.zSize));
				final holder = new h3d.scene.Object(s3d);
				holders.push(holder);
				holder.addChild(obj);
				final k = size > 0 ? 1 / size : 1;
				obj.setScale(k);
				final c = b.getCenter();
				obj.setPosition(-c.x * k, -c.y * k, -c.z * k);
				holder.setPosition(0, (i % 4) * 1.2, Std.int(i / 4) * -1.2 + (Math.ceil(MODELS.length / 4) - 1) * 1.2);
				if (model.animationNames().length > 0)
					obj.playAnimation(model.loadAnimation());
				final splits = [for (h in model.library.header.models) if (h.skin != null && h.skin.split != null) h.skin.split.length];
				log('ok: ${m.path}${m.maxBones == null ? "" : ' (maxBones ${m.maxBones}, ${splits.join("+")} parts)'}${model.warnings.length > 0 ? " — " + model.warnings.join("; ") : ""}');
				placed++;
			} catch (e:haxe.Exception) {
				errors++;
				log('ERROR: ${m.path}: ${e.message}');
			}
			// A frame drawn between models, so a shader that fails says which model it was.
			haxe.Timer.delay(() -> next(i + 1), 50);
		});
	}

	/** A file and, for a .gltf, the files it names. **/
	function load(path:String, done:(Bytes, Map<String, Bytes>) -> Void) {
		get(path, bytes -> {
			final files = new Map<String, Bytes>();
			if (!StringTools.endsWith(path, ".gltf")) {
				done(bytes, files);
				return;
			}
			final json:Dynamic = haxe.Json.parse(bytes.toString());
			final uris:Array<String> = [];
			for (list in [json.buffers, json.images])
				if (list != null)
					for (x in (list : Array<Dynamic>))
						if (x.uri != null && !StringTools.startsWith(x.uri, "data:"))
							uris.push(StringTools.urlDecode(x.uri));
			final dir = path.substr(0, path.lastIndexOf("/") + 1);
			var left = uris.length;
			if (left == 0)
				done(bytes, files);
			for (u in uris)
				get(dir + u, b -> {
					files.set(u, b);
					if (--left == 0)
						done(bytes, files);
				});
		});
	}

	function get(url:String, then:Bytes->Void) {
		js.Browser.window.fetch(url).then(r -> r.arrayBuffer()).then(buf -> then(Bytes.ofData(buf))).catchError(e -> {
			errors++;
			log('ERROR: $url: $e');
		});
	}

	override function update(dt:Float) {
		for (o in holders)
			o.rotate(0, 0, dt * 0.3);
	}

	static function log(s:String) {
		final el = js.Browser.document.getElementById("log");
		el.textContent += s + "\n";
		js.Browser.console.log(s);
	}
}
