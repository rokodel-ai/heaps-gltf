package hxd.fmt.gltf;

#if !macro
import haxe.io.Bytes;
import hxd.fmt.gltf.Extra;

/**
	A glTF model in a game: its HMD (`library`, Heaps' own) and what the converter kept beside it
	(`extra`), applied to the objects it makes. Made from a resource converted when the game was
	built, or from a glTF file's bytes converted as it is loaded (a file a person picks, one fetched).

	```haxe
	var model = GltfModel.fromResource(hxd.Res.fox);
	var fox = model.makeObject();
	s3d.addChild(fox);
	fox.playAnimation(model.loadAnimation("Run"));
	```
**/
class GltfModel {
	public var library(default, null):GltfLibrary;

	/** What HMD cannot say; null for a plain HMD (an FBX's, or one converted without the tail). **/
	public var extra(default, null):Null<Extra>;

	/** The converter's warnings, when the model was converted here (`fromBytes`). **/
	public var warnings(default, null):Array<String> = [];

	function new(library, extra) {
		this.library = library;
		this.extra = extra;
	}

	/**
		A model resource (`hxd.Res.x.toModel()` or `hxd.Res.x`), converted when the game was built.
		`loadImage` gives a texture for an image path; by default it is loaded from the resources,
		from the resource root, then beside the model.
	**/
	public static function fromResource(res:hxd.res.Model, ?loadImage:String->h3d.mat.Texture):GltfModel {
		final entry = res.entry;
		var extra:Null<Extra> = null;
		if (entry.size >= 12) {
			final foot = Bytes.alloc(12);
			entry.readFull(foot, entry.size - 12, 12);
			if (foot.getString(8, 4) == Extra.MAGIC) {
				final total = foot.getInt32(4);
				if (total >= 12 && total <= entry.size) {
					final tail = Bytes.alloc(total);
					entry.readFull(tail, entry.size - total, total);
					extra = Extra.read(tail);
				}
			}
		}
		final fs = entry.open();
		final header = new hxd.fmt.hmd.Reader(fs).readHeader();
		fs.close();
		return new GltfModel(new GltfLibrary(res, header, extra, loadImage, null), extra);
	}

	/**
		A model from a file's bytes: a `.glb`, a `.gltf` or an HMD. A glTF file is converted here;
		`resolve` gives the bytes of a file it names (a `.bin`, an image), or null.
	**/
	public static function fromBytes(name:String, bytes:Bytes, ?resolve:String->Null<Bytes>, ?options:ToHmd.ToHmdOptions):GltfModel {
		var hmd = bytes;
		var warnings = [];
		if (!isHmd(bytes)) {
			final result = ToHmd.convert(Reader.read(bytes, name, resolve), options);
			hmd = result.toBytes();
			warnings = result.warnings;
		}
		final extra = Extra.read(hmd);
		final res = hxd.res.Any.fromBytes(name + ".hmd", hmd).toModel();
		final fs = res.entry.open();
		final header = new hxd.fmt.hmd.Reader(fs).readHeader();
		fs.close();
		final m = new GltfModel(new GltfLibrary(res, header, extra, null, resolve), extra);
		m.warnings = warnings;
		return m;
	}

	static function isHmd(b:Bytes):Bool {
		return b.length > 4 && b.getString(0, 3) == "HMD";
	}

	/** The model as objects; a material's glTF settings applied, a mesh on a bone following it. **/
	public function makeObject():h3d.scene.Object {
		return library.makeGltfObject();
	}

	/** An animation by name; the first when `name` is null. **/
	public function loadAnimation(?name:String):h3d.anim.Animation {
		return library.loadAnimation(name);
	}

	public function animationNames():Array<String> {
		return [for (a in library.header.animations) a.name];
	}

	/** The glTF name of an object or animation whose name was changed to fit HMD. **/
	public function originalName(heapsName:String):String {
		if (extra != null && extra.data.names != null && extra.data.names.exists(heapsName))
			return extra.data.names.get(heapsName);
		return heapsName;
	}
}

/** Heaps' HMD library, with each material's glTF settings applied as it is made. **/
class GltfLibrary extends hxd.fmt.hmd.Library {
	final extra:Null<Extra>;
	final loadImage:Null<String->h3d.mat.Texture>;
	final resolve:Null<String->Null<Bytes>>;
	final textures:Map<String, h3d.mat.Texture> = [];

	public function new(res, header, extra, loadImage, resolve) {
		super(res, header);
		this.extra = extra;
		this.loadImage = loadImage;
		this.resolve = resolve;
	}

	public function makeGltfObject():h3d.scene.Object {
		// Heaps' makeObject reads a folder's props.json through the current resource loader, and
		// fails with none: a model loaded from bytes in an app without resources gets an empty one.
		if (hxd.res.Loader.currentInstance == null)
			hxd.res.Loader.currentInstance = new hxd.res.Loader(new NoFiles());
		final root = makeObject(p -> null);
		// A mesh hung on a bone follows it: HMD says so (`follow`), Heaps' makeObject does not do it.
		for (m in header.models)
			if (m.follow != null) {
				final obj = root.getObjectByName(m.getObjectName());
				final joint = obj == null || obj.parent == null ? null : obj.parent.getObjectByName(m.follow);
				if (obj != null && joint != null)
					obj.follow = joint;
			}
		return root;
	}

	override function makeMaterial(model:hxd.fmt.hmd.Data.Model, mid:Int, loadTexture:String->h3d.mat.Texture):h3d.mat.Material {
		final mat = super.makeMaterial(model, mid, path -> null);
		final hm = header.materials[mid];
		final em = extra == null ? null : extra.data.materials[mid];
		if (em == null) {
			// A plain HMD: its textures by path, as Heaps would.
			if (hm.diffuseTexture != null)
				mat.texture = imageByPath(hm.diffuseTexture);
			if (hm.normalMap != null)
				mat.normalMap = imageByPath(hm.normalMap);
			return mat;
		}
		final c = em.baseColor;
		mat.color.set(c[0], c[1], c[2], c.length > 3 ? c[3] : 1);
		if (em.baseColorTexture != null)
			mat.texture = texture(em.baseColorTexture);
		if (em.normalTexture != null)
			mat.normalMap = texture(em.normalTexture);
		if (em.vertexColor)
			mat.mainPass.addShader(new h3d.shader.VertexColor());
		if (em.doubleSided)
			mat.mainPass.culling = None;
		if (em.unlit)
			mat.mainPass.enableLights = false;
		switch em.alphaMode {
			case "BLEND":
				mat.blendMode = Alpha;
			case "MASK":
				if (mat.textureShader != null) {
					mat.textureShader.killAlpha = true;
					mat.textureShader.killAlphaThreshold = em.alphaCutoff;
				}
			default:
		}
		return mat;
	}

	function texture(t:ExtraTexture):Null<h3d.mat.Texture> {
		// A Heaps texture has one wrap and one filter: an image used with two samplers is two.
		final wrap = wrapOf(t);
		final filter:h3d.mat.Data.Filter = t.magFilter == 9728 ? Nearest : Linear;
		final key = t.image + ":" + wrap.getIndex() + ":" + filter.getIndex();
		var tex = textures.get(key);
		if (tex == null) {
			final img = extra.data.images[t.image];
			final bytes = extra.imageBytes(t.image);
			if (bytes != null)
				tex = decodeImage("gltf-image-" + t.image, bytes);
			else if (img.path != null)
				tex = imageByPath(img.path);
			if (tex == null)
				return null;
			tex.wrap = wrap;
			tex.filter = filter;
			textures.set(key, tex);
		}
		return tex;
	}

	/** Heaps wraps both ways alike: where glTF's S and T differ, the one that is not repeat. **/
	public static function wrapOf(t:ExtraTexture):h3d.mat.Data.Wrap {
		final w = t.wrapS != 10497 ? t.wrapS : t.wrapT;
		return switch w {
			case 33071: Clamp;
			case 33648: Mirror;
			default: Repeat;
		};
	}

	function imageByPath(path:String):Null<h3d.mat.Texture> {
		if (loadImage != null)
			return loadImage(path);
		if (resolve != null) {
			final b = resolve(path);
			return b == null ? null : decodeImage(path, b);
		}
		final loader = hxd.res.Loader.currentInstance;
		if (loader == null)
			return null;
		for (p in [path, joinPath(resource.entry.directory, path), joinPath(resource.entry.directory, path.split("/").pop())])
			if (p != null && loader.exists(p))
				return decodeImage(p, loader.load(p).entry.getBytes());
		return null;
	}

	/**
		An image's texture: by Heaps' decoder, else by format's PNG reader, which reads what Heaps'
		does not (palette images under 8 bits); none, with a warning, when neither can.
	**/
	public static function decodeImage(name:String, bytes:Bytes):Null<h3d.mat.Texture> {
		try {
			return hxd.res.Any.fromBytes(name, bytes).toImage().toTexture();
		} catch (e:Dynamic) {
			try {
				final png = new format.png.Reader(new haxe.io.BytesInput(bytes)).read();
				final h = format.png.Tools.getHeader(png);
				final pixels = new hxd.Pixels(h.width, h.height, format.png.Tools.extract32(png), BGRA);
				return h3d.mat.Texture.fromPixels(pixels);
			} catch (e2:Dynamic) {
				warnings.push('image $name: cannot be read ($e)');
				return null;
			}
		}
	}

	/** What went wrong while making objects: images that could not be read. **/
	public static var warnings:Array<String> = [];

	static function joinPath(dir:String, p:String):Null<String> {
		return dir == null || dir == "" ? null : dir + "/" + p;
	}
}

/** A file system with no files: the loader Heaps needs when an app has no resources. **/
private class NoFiles extends hxd.fs.BytesFileSystem {
	public function new() {
		super();
	}

	override function getBytes(path:String):haxe.io.Bytes {
		return null;
	}

	// The error Heaps' loaders catch (ModelDatabase), where BytesFileSystem throws a string.
	override public function get(path:String):hxd.fs.BytesFileSystem.BytesFileEntry {
		throw new hxd.res.NotFound(path);
	}
}
#end
