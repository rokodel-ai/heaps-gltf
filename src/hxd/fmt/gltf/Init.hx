package hxd.fmt.gltf;

/**
	Turns glTF on for a game's resources: add `--macro hxd.fmt.gltf.Init.setup()` to the `.hxml`.
	A `.glb` or `.gltf` under `res/` is then a model, as an `.fbx` is (`hxd.Res.hero.toModel()`),
	converted to HMD when the game is built.

	```hxml
	-lib heaps
	-cp ../heaps-gltf/src
	--macro hxd.fmt.gltf.Init.setup()
	```
**/
class Init {
	#if macro
	public static function setup() {
		hxd.res.Config.addExtension("gltf,glb", "hxd.res.Model");
		// Here, in the macro context, for resources embedded when the game is built…
		hxd.fs.Convert.register(new hxd.fmt.gltf.Convert.ConvertGLTF2HMD());
		enable();
		// …and in the game, for a file system that converts as it reads.
		haxe.macro.Compiler.include("hxd.fmt.gltf.Convert");
		haxe.macro.Compiler.include("hxd.fmt.gltf.Init");
	}
	#end

	/** The converter's rule (`gltf` and `glb` to `hmd`), for a file system that converts. **/
	public static function enable() {
		#if (sys || nodejs)
		hxd.fs.FileConverter.addConfig({
			"fs.convert": {
				"gltf": {convert: "hmd", priority: -1},
				"glb": {convert: "hmd", priority: -1}
			}
		});
		#end
	}
}
