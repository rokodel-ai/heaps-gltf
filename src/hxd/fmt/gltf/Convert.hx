package hxd.fmt.gltf;

#if (sys || nodejs)
/**
	Heaps' resource converter for glTF: a `.gltf` or `.glb` under `res/` becomes an HMD (with the
	glTF tail of `Extra`) when the resources are embedded or served, as an `.fbx` does. Turned on by
	`Init.setup()` (`--macro hxd.fmt.gltf.Init.setup()`).

	A folder's `props.json` may set the animation rate:
	`{ "fs.convert": { "glb,gltf": { "convert": "hmd", "sampling": 60 } } }`,`
	and the most joints a skinned draw may use (`"maxBones": 64`, for a web build).
**/
class ConvertGLTF2HMD extends hxd.fs.Convert {
	public function new() {
		super("gltf,glb", "hmd");
		// A change to what this writes: every converted model is converted again.
		version = 2;
	}

	override function convert() {
		final dir = srcPath.split("\\").join("/");
		final slash = dir.lastIndexOf("/");
		final srcDir = slash < 0 ? "" : dir.substr(0, slash + 1);
		// The model's folder inside res/, for its images' paths: Heaps' loader looks for an image
		// from the resource root first, then only by its bare name beside the model.
		final rel = originalFilename == null ? "" : originalFilename.split("\\").join("/");
		final relSlash = rel.lastIndexOf("/");
		final resDir = relSlash < 0 ? "" : rel.substr(0, relSlash + 1);
		final gltf = Reader.read(srcBytes, originalFilename == null ? srcPath : originalFilename, p -> {
			final path = srcDir + p;
			return sys.FileSystem.exists(path) ? sys.io.File.getBytes(path) : null;
		});
		final sampling:Null<Float> = params == null ? null : Reflect.field(params, "sampling");
		final maxBones:Null<Int> = params == null ? null : Reflect.field(params, "maxBones");
		final result = ToHmd.convert(gltf, {
			sampling: sampling,
			maxBones: maxBones,
			texturePath: p -> normalize(resDir + p)
		});
		for (w in result.warnings)
			#if macro haxe.macro.Context.warning #else Sys.println #end ('$srcPath: $w' #if macro, haxe.macro.Context.currentPos() #end);
		save(result.toBytes());
	}

	/** `a/./b/../c` as `a/c`. **/
	static function normalize(path:String):String {
		final out = [];
		for (p in path.split("/"))
			switch p {
				case "", ".":
				case "..":
					if (out.length > 0) out.pop();
				default:
					out.push(p);
			}
		return out.join("/");
	}

	static var _ = hxd.fs.Convert.register(new ConvertGLTF2HMD());
}
#end
