package hxd.fmt.gltf;

import haxe.io.Bytes;

/**
	What an HMD file cannot say about a glTF model, kept after the HMD's own bytes so the model stays
	one file: the glTF materials (colours, factors, alpha mode, two-sidedness, samplers, which image
	each texture is), the images packed inside the glTF file, the names changed to fit HMD, and the
	converter's warnings.

	Heaps reads an HMD by the positions in its header, so bytes after its data are never read by
	it: a model with this tail still loads with `hxd.Res.x.toModel().toHmd()`, as geometry,
	skeleton, animations and external textures. `hxd.fmt.gltf.GltfModel` reads the tail too and
	applies the rest.

	The tail: the JSON (`ExtraData`), the images' bytes one after another, then 12 bytes: the
	JSON's length, the tail's whole length (these 12 included), and `HGLX`.

	```haxe
	var extra = Extra.read(bytes); // null for an HMD with no tail
	if (extra != null) trace(extra.data.materials[0].baseColor);
	```
**/
class Extra {
	public static inline final MAGIC = "HGLX";
	public static inline final VERSION = 1;

	public var data(default, null):ExtraData;

	/** The tail's bytes, the images' offsets counted from its start. **/
	final bytes:Bytes;

	final start:Int;

	function new(data, bytes, start) {
		this.data = data;
		this.bytes = bytes;
		this.start = start;
	}

	/** The bytes of an image packed in the tail, or null when that image is a file of its own. **/
	public function imageBytes(index:Int):Null<Bytes> {
		final img = data.images[index];
		if (img == null || img.length == null)
			return null;
		return bytes.sub(start + img.offset, img.length);
	}

	public static function read(bytes:Bytes):Null<Extra> {
		if (bytes.length < 12 || bytes.getString(bytes.length - 4, 4) != MAGIC)
			return null;
		final jsonLength = bytes.getInt32(bytes.length - 12);
		final total = bytes.getInt32(bytes.length - 8);
		final start = bytes.length - total;
		if (start < 0 || jsonLength < 0 || jsonLength > total - 12)
			return null;
		final data:ExtraData = haxe.Json.parse(bytes.getString(start, jsonLength, UTF8));
		return new Extra(data, bytes, start + jsonLength);
	}

	/** The tail for `data` and the images' bytes (null for an image that is a file of its own). **/
	public static function write(data:ExtraData, images:Array<Null<Bytes>>):Bytes {
		var offset = 0;
		for (i => b in images)
			if (b != null) {
				data.images[i].offset = offset;
				data.images[i].length = b.length;
				offset += b.length;
			}
		final json = Bytes.ofString(haxe.Json.stringify(data));
		final out = new haxe.io.BytesOutput();
		out.write(json);
		for (b in images)
			if (b != null)
				out.write(b);
		out.writeInt32(json.length);
		out.writeInt32(json.length + offset + 12);
		out.writeString(MAGIC);
		return out.getBytes();
	}
}

typedef ExtraData = {
	var version:Int;
	@:optional var generator:String;
	/** One for each HMD material, in its order. **/
	var materials:Array<ExtraMaterial>;
	var images:Array<ExtraImage>;
	/** Heaps name to the glTF name, for each name changed to fit HMD. **/
	var names:haxe.DynamicAccess<String>;
	var warnings:Array<String>;
}

typedef ExtraMaterial = {
	var name:String;
	/** Linear r, g, b, a. **/
	var baseColor:Array<Float>;
	@:optional var baseColorTexture:ExtraTexture;
	var metallic:Float;
	var roughness:Float;
	@:optional var metallicRoughnessTexture:ExtraTexture;
	@:optional var normalTexture:ExtraTexture;
	@:optional var normalScale:Float;
	@:optional var occlusionTexture:ExtraTexture;
	@:optional var emissive:Array<Float>;
	@:optional var emissiveTexture:ExtraTexture;
	/** OPAQUE, MASK or BLEND. **/
	var alphaMode:String;
	var alphaCutoff:Float;
	var doubleSided:Bool;
	/** KHR_materials_unlit: no lighting. **/
	var unlit:Bool;
	/** Whether a geometry using it has vertex colours. **/
	var vertexColor:Bool;
}

typedef ExtraTexture = {
	var image:Int;
	var texCoord:Int;
	/** 10497 repeat, 33071 clamp, 33648 mirrored repeat. **/
	var wrapS:Int;
	var wrapT:Int;
	/** 9728 nearest, 9729 linear; null when the file says nothing (linear). **/
	@:optional var magFilter:Int;
	@:optional var minFilter:Int;
}

typedef ExtraImage = {
	@:optional var name:String;
	@:optional var mimeType:String;
	/** For an image that is a file of its own: its path, as the HMD material names it. **/
	@:optional var path:String;
	/** For an image packed in the tail. **/
	@:optional var offset:Int;
	@:optional var length:Int;
}
