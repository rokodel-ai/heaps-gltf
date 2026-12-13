package hxd.fmt.gltf;

/**
	The glTF 2.0 JSON, as typed fields. Only what the converter reads is named; everything else in
	the file is kept by the JSON parser and ignored. The specification's names and defaults
	(https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html): a field left out is `null` here,
	and the reader's users apply the default the specification gives.

	```haxe
	var gltf = hxd.fmt.gltf.Reader.read(bytes, "Fox.glb");
	trace(gltf.root.nodes.length);
	```
**/
typedef Root = {
	var asset:Asset;
	@:optional var scene:Int;
	@:optional var scenes:Array<Scene>;
	@:optional var nodes:Array<Node>;
	@:optional var meshes:Array<Mesh>;
	@:optional var accessors:Array<Accessor>;
	@:optional var bufferViews:Array<BufferView>;
	@:optional var buffers:Array<Buffer>;
	@:optional var materials:Array<Material>;
	@:optional var textures:Array<Texture>;
	@:optional var images:Array<Image>;
	@:optional var samplers:Array<Sampler>;
	@:optional var skins:Array<Skin>;
	@:optional var animations:Array<Animation>;
	@:optional var cameras:Array<Camera>;
	@:optional var extensionsUsed:Array<String>;
	@:optional var extensionsRequired:Array<String>;
	@:optional var extensions:Dynamic;
}

typedef Asset = {
	var version:String;
	@:optional var minVersion:String;
	@:optional var generator:String;
}

typedef Scene = {
	@:optional var name:String;
	@:optional var nodes:Array<Int>;
}

typedef Node = {
	@:optional var name:String;
	@:optional var children:Array<Int>;
	@:optional var mesh:Int;
	@:optional var skin:Int;
	@:optional var camera:Int;
	/** Column-major, as the specification stores it. **/
	@:optional var matrix:Array<Float>;
	@:optional var translation:Array<Float>;
	/** x, y, z, w. **/
	@:optional var rotation:Array<Float>;
	@:optional var scale:Array<Float>;
	@:optional var weights:Array<Float>;
	@:optional var extensions:Dynamic;
}

typedef Mesh = {
	@:optional var name:String;
	var primitives:Array<Primitive>;
	@:optional var weights:Array<Float>;
}

typedef Primitive = {
	var attributes:haxe.DynamicAccess<Int>;
	@:optional var indices:Int;
	@:optional var material:Int;
	/** 0 points, 1 lines, 2 line loop, 3 line strip, 4 triangles (the default), 5 strip, 6 fan. **/
	@:optional var mode:Int;
	@:optional var targets:Array<haxe.DynamicAccess<Int>>;
	@:optional var extensions:Dynamic;
}

typedef Accessor = {
	@:optional var bufferView:Int;
	@:optional var byteOffset:Int;
	/** 5120 byte, 5121 unsigned byte, 5122 short, 5123 unsigned short, 5125 unsigned int, 5126 float. **/
	var componentType:Int;
	@:optional var normalized:Bool;
	var count:Int;
	/** SCALAR, VEC2, VEC3, VEC4, MAT2, MAT3, MAT4. **/
	var type:String;
	@:optional var min:Array<Float>;
	@:optional var max:Array<Float>;
	@:optional var sparse:Sparse;
	@:optional var name:String;
}

typedef Sparse = {
	var count:Int;
	var indices:{bufferView:Int, ?byteOffset:Int, componentType:Int};
	var values:{bufferView:Int, ?byteOffset:Int};
}

typedef BufferView = {
	var buffer:Int;
	@:optional var byteOffset:Int;
	var byteLength:Int;
	@:optional var byteStride:Int;
	@:optional var target:Int;
	@:optional var name:String;
	@:optional var extensions:Dynamic;
}

typedef Buffer = {
	@:optional var uri:String;
	var byteLength:Int;
	@:optional var name:String;
	@:optional var extensions:Dynamic;
}

typedef TextureInfo = {
	var index:Int;
	@:optional var texCoord:Int;
	/** A normal texture's scale. **/
	@:optional var scale:Float;
	/** An occlusion texture's strength. **/
	@:optional var strength:Float;
	@:optional var extensions:Dynamic;
}

typedef Material = {
	@:optional var name:String;
	@:optional var pbrMetallicRoughness:{
		?baseColorFactor:Array<Float>,
		?baseColorTexture:TextureInfo,
		?metallicFactor:Float,
		?roughnessFactor:Float,
		?metallicRoughnessTexture:TextureInfo
	};
	@:optional var normalTexture:TextureInfo;
	@:optional var occlusionTexture:TextureInfo;
	@:optional var emissiveTexture:TextureInfo;
	@:optional var emissiveFactor:Array<Float>;
	/** OPAQUE (the default), MASK, BLEND. **/
	@:optional var alphaMode:String;
	@:optional var alphaCutoff:Float;
	@:optional var doubleSided:Bool;
	@:optional var extensions:Dynamic;
}

typedef Texture = {
	@:optional var sampler:Int;
	@:optional var source:Int;
	@:optional var name:String;
	@:optional var extensions:Dynamic;
}

typedef Image = {
	@:optional var uri:String;
	@:optional var mimeType:String;
	@:optional var bufferView:Int;
	@:optional var name:String;
}

typedef Sampler = {
	/** 9728 nearest, 9729 linear, and the four mipmap ones. **/
	@:optional var magFilter:Int;
	@:optional var minFilter:Int;
	/** 33071 clamp to edge, 33648 mirrored repeat, 10497 repeat (the default). **/
	@:optional var wrapS:Int;
	@:optional var wrapT:Int;
}

typedef Skin = {
	@:optional var name:String;
	@:optional var inverseBindMatrices:Int;
	@:optional var skeleton:Int;
	var joints:Array<Int>;
}

typedef Animation = {
	@:optional var name:String;
	var channels:Array<Channel>;
	var samplers:Array<AnimationSampler>;
}

typedef Channel = {
	var sampler:Int;
	var target:{?node:Int, path:String};
}

typedef AnimationSampler = {
	var input:Int;
	var output:Int;
	/** LINEAR (the default), STEP, CUBICSPLINE. **/
	@:optional var interpolation:String;
}

typedef Camera = {
	var type:String;
	@:optional var name:String;
	@:optional var perspective:{yfov:Float, znear:Float, ?zfar:Float, ?aspectRatio:Float};
	@:optional var orthographic:{xmag:Float, ymag:Float, znear:Float, zfar:Float};
}
