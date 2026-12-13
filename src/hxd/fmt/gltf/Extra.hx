package hxd.fmt.gltf;

import haxe.io.Bytes;

/**
	What an HMD file cannot say about a glTF model, kept after the HMD's own bytes so the model stays
	one file: the glTF materials (colours, factors, alpha mode, two-sidedness, samplers, which image
	each texture is), the images packed inside the glTF file, the names changed to fit HMD, morph
	targets, points and lines, lights, and the converter's warnings.

	Heaps reads an HMD by the positions in its header, so bytes after its data are never read by
	it: a model with this tail still loads with `hxd.Res.x.toModel().toHmd()`, as geometry,
	skeleton, animations and external textures. `hxd.fmt.gltf.GltfModel` reads the tail too and
	applies the rest.

	The tail: the JSON (`ExtraData`), the images' bytes one after another, then the blobs' (morph
	target offsets and weights, float32), then 12 bytes: the JSON's length, the tail's whole length
	(these 12 included), and `HGLX`.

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

	/** A blob's bytes: morph data, float32, little-endian. **/
	public function blobBytes(index:Int):Bytes {
		final b = data.blobs[index];
		return bytes.sub(start + b.offset, b.length);
	}

	/** A blob as numbers. **/
	public function blobFloats(index:Int):Array<Float> {
		final b = data.blobs[index];
		final p = start + b.offset;
		return [for (i in 0...(b.length >> 2)) bytes.getFloat(p + i * 4)];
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

	/**
		The tail for `data`, the images' bytes (null for an image that is a file of its own) and the
		blobs' (`data.blobs` is written here).
	**/
	public static function write(data:ExtraData, images:Array<Null<Bytes>>, ?blobs:Array<Bytes>):Bytes {
		var offset = 0;
		for (i => b in images)
			if (b != null) {
				data.images[i].offset = offset;
				data.images[i].length = b.length;
				offset += b.length;
			}
		if (blobs != null && blobs.length > 0) {
			data.blobs = [];
			for (b in blobs) {
				data.blobs.push({offset: offset, length: b.length});
				offset += b.length;
			}
		}
		final json = Bytes.ofString(haxe.Json.stringify(data));
		final out = new haxe.io.BytesOutput();
		out.write(json);
		for (b in images)
			if (b != null)
				out.write(b);
		if (blobs != null)
			for (b in blobs)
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
	/** Where each blob is, from the end of the JSON. **/
	@:optional var blobs:Array<{offset:Int, length:Int}>;
	/** Morph targets, a geometry each. **/
	@:optional var morphs:Array<ExtraMorph>;
	/** Each model drawn with morph targets, with its default weights. **/
	@:optional var morphUsers:Array<ExtraMorphUser>;
	/** Morph target weights over time, by animation. **/
	@:optional var morphAnimations:Array<ExtraMorphAnimation>;
	/**
		Geometries given without normals. Their flat normals are in the HMD, but a runtime that can
		should make them where it draws, as the surface then is: skinning and morph targets bend a face.
	**/
	@:optional var flatNormals:Array<Int>;
	/** Points and lines, which HMD cannot hold, each by the model it is drawn with. **/
	@:optional var lines:Array<ExtraLines>;
	/** KHR_lights_punctual lights, each by the model it hangs on. **/
	@:optional var lights:Array<ExtraLight>;
}

/**
	A light as glTF gives it: it shines down the model's −X (glTF's −Z, in Heaps' axes). Intensity
	in candela for a point or spot light, lux for a directional one.
**/
typedef ExtraLight = {
	var model:String;
	@:optional var name:String;
	/** directional, point or spot. **/
	var type:String;
	/** Linear r, g, b. **/
	var color:Array<Float>;
	var intensity:Float;
	/** Where a point or spot light stops; none: it fades with distance alone. **/
	@:optional var range:Float;
	/** A spot light's cone, from its axis to its edge, in radians: full inside, none outside. **/
	@:optional var innerCone:Float;
	@:optional var outerCone:Float;
}

/** One primitive of points or lines, a model's (not skinned: those are left out). **/
typedef ExtraLines = {
	var model:String;
	/** 0: points; 1: segments, two vertices each (glTF's loops and strips made segments). **/
	var mode:Int;
	/** Blob of float32 x, y, z, in Heaps' space. **/
	var positions:Int;
	/** Blob of float32 r, g, b, a (linear), a vertex each, if it has colours. **/
	@:optional var colors:Int;
	var material:Int;
}

/**
	A geometry's morph targets: for each, an offset for each vertex, in Heaps' space and the
	geometry's vertex order. Blobs of float32: `[target][vertex][x, y, z]`.
**/
typedef ExtraMorph = {
	var geometry:Int;
	var targets:Int;
	var names:Array<String>;
	var positions:Int;
	@:optional var normals:Int;
	@:optional var tangents:Int;
}

/**
	A model (by its HMD name) drawn with morph targets `first` to `first + count - 1` of its
	geometry, and their weights when nothing animates them. A skinned model merging several glTF
	meshes has one of these each.
**/
typedef ExtraMorphUser = {
	var model:String;
	var geometry:Int;
	var first:Int;
	var count:Int;
	var weights:Array<Float>;
}

typedef ExtraMorphAnimation = {
	/** The HMD animation's name. **/
	var animation:String;
	var tracks:Array<ExtraMorphTrack>;
}

/** Weights for a model's targets `first` to `first + count - 1`, a blob of `[frame][target]`. **/
typedef ExtraMorphTrack = {
	var model:String;
	var first:Int;
	var count:Int;
	var frames:Int;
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
	@:optional var occlusionStrength:Float;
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
	/**
		The texture coordinates the geometry's `uv` holds for this material: set 0 or 1, with the
		transform of the texture they were taken from (the base colour's, else the first texture's).
		A texture on set 1 with no transform of its own reads the geometry's `uv2`.
	**/
	@:optional var uvSet:Int;
	@:optional var uvTransform:Array<Float>;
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
	/**
		KHR_texture_transform as a matrix, `[a, b, c, d, e, f]`: u' = a u + b v + e, v' = c u + d v + f.
		Already applied to the geometry's `uv` when this texture's coordinates are the material's.
	**/
	@:optional var transform:Array<Float>;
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
