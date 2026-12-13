import sys.FileSystem;
import sys.io.File;

/** The test files fetched by `node tools/fetch.mjs` (test/samples/), and the ones in test/assets/. **/
class Samples {
	public static final ROOT = "test/samples";
	public static final GENERATOR = ROOT + "/glTF-Asset-Generator/Output";
	public static final SAMPLES = ROOT + "/glTF-Sample-Assets/Models";

	public static function fetched():Bool {
		return FileSystem.exists(GENERATOR + "/Positive/Manifest.json") && FileSystem.exists(SAMPLES);
	}

	/** The Asset Generator's models: folder, file, whether a reader must load it. **/
	public static function generator(positive:Bool):Array<{path:String, loadable:Bool}> {
		final dir = GENERATOR + (positive ? "/Positive" : "/Negative");
		final manifest:Array<Dynamic> = haxe.Json.parse(File.getContent(dir + "/Manifest.json"));
		final out = [];
		for (f in manifest)
			for (m in (f.models : Array<Dynamic>))
				out.push({path: dir + "/" + f.folder + "/" + m.fileName, loadable: positive && m.loadable != false});
		return out;
	}

	/**
		Every file of each sample model, in each of its variants (glTF, glTF-Binary, glTF-Embedded,
		glTF-Quantized, glTF-Draco, …).
	**/
	public static function samples():Array<String> {
		final out = [];
		final names = FileSystem.readDirectory(SAMPLES);
		names.sort(Reflect.compare);
		for (name in names) {
			final dir = SAMPLES + "/" + name;
			if (!FileSystem.isDirectory(dir))
				continue;
			final variants = FileSystem.readDirectory(dir).filter(v -> StringTools.startsWith(v, "glTF") && FileSystem.isDirectory(dir + "/" + v));
			variants.sort(Reflect.compare);
			for (variant in variants) {
				final vd = dir + "/" + variant;
				final files = FileSystem.readDirectory(vd).filter(f -> StringTools.endsWith(f, ".gltf") || StringTools.endsWith(f, ".glb"));
				files.sort(Reflect.compare);
				for (f in files)
					out.push(vd + "/" + f);
			}
		}
		return out;
	}

	/** A file's bytes and a resolver for the files it names, beside it. **/
	public static function open(path:String):{bytes:haxe.io.Bytes, name:String, resolve:String->Null<haxe.io.Bytes>} {
		final dir = haxe.io.Path.directory(path);
		return {
			bytes: File.getBytes(path),
			name: haxe.io.Path.withoutDirectory(path),
			resolve: p -> {
				final full = dir == "" ? p : dir + "/" + p;
				return FileSystem.exists(full) ? File.getBytes(full) : null;
			}
		};
	}
}
