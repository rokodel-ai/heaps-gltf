import hxd.fmt.gltf.GltfModel;
import sys.FileSystem;
import sys.io.File;
import utest.Assert;

/**
	The converter as a game meets it: Heaps' local file system, with the glTF rule on
	(`Init.enable()`), converts a `.glb` under a resource folder when it is opened, and the model
	is made from that resource, its texture found by the loader. And Heaps' own FBX import of a
	Kenney model, beside the converter's import of the same model's GLB: the same triangles in the
	same place, so a game can move from one to the other.
**/
class PipelineTest extends utest.Test {
	static final DIR = "build/res-test";
	static final KENNEY = "test/assets/kenney-mini-characters";

	var loader:hxd.res.Loader;
	var previous:hxd.res.Loader;

	function setupClass() {
		removeDir(DIR);
		copyDir(KENNEY, DIR + "/kenney");
		// Heaps names a converted file by its path without the extension: an FBX and a GLB of the
		// same name in one folder would be converted to the same file.
		FileSystem.createDirectory(DIR + "/fbx");
		FileSystem.rename(DIR + "/kenney/weapon-arrow.fbx", DIR + "/fbx/weapon-arrow.fbx");
		// The converter is in the build once referred to; its rule, for the file system to use.
		hxd.fs.Convert.register(new hxd.fmt.gltf.Convert.ConvertGLTF2HMD());
		hxd.fmt.gltf.Init.enable();
		loader = new hxd.res.Loader(new hxd.fs.LocalFileSystem(DIR, "default"));
		previous = hxd.res.Loader.currentInstance;
		hxd.res.Loader.currentInstance = loader;
	}

	function teardownClass() {
		hxd.res.Loader.currentInstance = previous;
	}

	function testConvertedOnOpen() {
		final res = loader.load("kenney/character-male-a.glb").toModel();
		final model = GltfModel.fromResource(res);
		Assert.notNull(model.extra, "the converted file carries the glTF tail");
		Assert.isTrue(FileSystem.exists(DIR + "/.tmp"), "Heaps wrote its converted copy under .tmp");
		Assert.equals(32, model.animationNames().length);
		final obj = model.makeObject();
		final skin = obj.find(o -> Std.downcast(o, h3d.scene.Skin));
		Assert.notNull(skin, "a skinned mesh");
		final mat = skin.getMaterials()[0];
		Assert.notNull(mat.texture, "the texture, found by its path in the resources");
		Assert.equals(512, mat.texture == null ? 0 : mat.texture.width);

		// The same as the model converted in memory.
		final glb = File.getBytes(KENNEY + "/character-male-a.glb");
		final direct = GltfModel.fromBytes("character-male-a.glb", glb, p -> {
			final path = KENNEY + "/" + p;
			return FileSystem.exists(path) ? File.getBytes(path) : null;
		});
		final want = HeapsSide.triangles(direct.makeObject());
		final got = HeapsSide.triangles(obj);
		final r = HeapsSide.compare(want, got, 1e-4);
		Assert.equals(0, r.missing + r.extra, 'converted on open and in memory: ${r.missing} missing, ${r.extra} extra');
	}

	function testFbxParity() {
		final fbx = loader.load("fbx/weapon-arrow.fbx").toModel().toHmd().makeObject();
		final glb = GltfModel.fromResource(loader.load("kenney/weapon-arrow.glb").toModel()).makeObject();
		final want = HeapsSide.triangles(fbx);
		final got = HeapsSide.triangles(glb);
		Assert.isTrue(want.length > 0, "the FBX has triangles");
		Assert.equals(want.length, got.length, "as many triangles");
		final r = HeapsSide.compare(want, got, 1e-3);
		Assert.equals(0, r.missing + r.extra, 'FBX and GLB: ${r.missing} of ${want.length} missing, ${r.extra} extra');
	}

	static function copyDir(from:String, to:String) {
		FileSystem.createDirectory(to);
		for (f in FileSystem.readDirectory(from)) {
			final a = from + "/" + f, b = to + "/" + f;
			if (FileSystem.isDirectory(a))
				copyDir(a, b);
			else
				File.copy(a, b);
		}
	}

	static function removeDir(dir:String) {
		if (!FileSystem.exists(dir))
			return;
		for (f in FileSystem.readDirectory(dir)) {
			final p = dir + "/" + f;
			if (FileSystem.isDirectory(p))
				removeDir(p);
			else
				FileSystem.deleteFile(p);
		}
		FileSystem.deleteDirectory(dir);
	}
}
