package hxd.fmt.gltf;

#if !macro
import haxe.io.Bytes;
import hxd.fmt.gltf.Extra;

/**
	A mesh with glTF morph targets (blend shapes): Heaps' HMD primitive, its vertices moved by the
	targets' weights on the CPU and sent to the GPU again when the weights change. Works on every
	Heaps target (WebGL too) and under skinning, which moves the morphed vertices.

	Each mesh object made from a model gets one of its own, since weights belong to the object.

	```haxe
	var morph = GltfModel.morphOf(mesh);
	morph.setWeight(morph.targetIndex("smile"), 0.8);
	```
**/
class MorphModel extends h3d.prim.HMDModel {
	/** The targets' names (glTF's `extras.targetNames`, else `target0`, `target1`, …). **/
	public var targetNames(default, null):Array<String>;

	/** The current weights, one for each target. Change them with `setWeight` or `setWeights`. **/
	public var weights(default, null):Array<Float>;

	final base:Bytes;
	final morphed:Bytes;
	final positions:Array<Float>;
	final normals:Null<Array<Float>>;
	final tangents:Null<Array<Float>>;
	final stride:Int;
	final normalOffset:Int;
	final tangentOffset:Int;
	var dirty = true;

	public function new(model:hxd.fmt.hmd.Data.Model, dataPos:Int, lib:hxd.fmt.hmd.Library, morph:ExtraMorph, extra:Extra) {
		super(model, dataPos, lib);
		final geom = lib.header.geometries[model.geometry];
		targetNames = morph.names.copy();
		weights = [for (_ in 0...morph.targets) 0.0];
		positions = extra.blobFloats(morph.positions);
		normals = morph.normals == null ? null : extra.blobFloats(morph.normals);
		tangents = morph.tangents == null ? null : extra.blobFloats(morph.tangents);
		final fmt = geom.vertexFormat;
		stride = fmt.strideBytes;
		normalOffset = fmt.hasInput("normal") ? fmt.calculateInputOffset("normal") : -1;
		tangentOffset = fmt.hasInput("tangent") ? fmt.calculateInputOffset("tangent") : -1;
		final size = geom.vertexCount * stride;
		base = Bytes.alloc(size);
		lib.resource.entry.readFull(base, dataPos + geom.vertexPosition, size);
		morphed = Bytes.alloc(size);
		morphed.blit(0, base, 0, size);
	}

	public function targetIndex(name:String):Int {
		return targetNames.indexOf(name);
	}

	public function setWeight(index:Int, w:Float) {
		if (index < 0 || index >= weights.length || weights[index] == w)
			return;
		weights[index] = w;
		changed();
	}

	/** Weights for targets `first` onward. **/
	public function setWeights(values:Array<Float>, first = 0) {
		var change = false;
		for (k => w in values) {
			final i = first + k;
			if (i < weights.length && weights[i] != w) {
				weights[i] = w;
				change = true;
			}
		}
		if (change)
			changed();
	}

	function changed() {
		dirty = true;
		if (buffer != null && !buffer.isDisposed())
			upload();
	}

	override function alloc(engine:h3d.Engine) {
		super.alloc(engine);
		dirty = true;
		upload();
	}

	/** The vertex data as drawn now (Heaps' layout: position first). **/
	public function vertexBytes():Bytes {
		if (dirty)
			apply();
		return morphed;
	}

	function upload() {
		apply();
		buffer.uploadBytes(morphed, 0, data.vertexCount);
	}

	function apply() {
		dirty = false;
		final vc = data.vertexCount;
		morphed.blit(0, base, 0, base.length);
		for (t => w in weights) {
			if (w == 0)
				continue;
			for (v in 0...vc) {
				final d = (t * vc + v) * 3;
				final p = v * stride;
				for (c in 0...3)
					morphed.setFloat(p + c * 4, morphed.getFloat(p + c * 4) + positions[d + c] * w);
				if (normals != null && normalOffset >= 0)
					for (c in 0...3)
						morphed.setFloat(p + normalOffset + c * 4, morphed.getFloat(p + normalOffset + c * 4) + normals[d + c] * w);
			}
		}
		if (tangents != null && tangentOffset >= 0)
			for (v in 0...vc) {
				// Heaps keeps a tangent's handedness in its length (half: the other way): moved as a
				// direction, then given its length back.
				final p = v * stride + tangentOffset;
				var x = base.getFloat(p), y = base.getFloat(p + 4), z = base.getFloat(p + 8);
				final len = Math.sqrt(x * x + y * y + z * z);
				final k = len < 0.75 ? 0.5 : 1.0;
				if (len > 0) {
					x /= len;
					y /= len;
					z /= len;
				}
				for (t => w in weights)
					if (w != 0) {
						final d = (t * vc + v) * 3;
						x += tangents[d] * w;
						y += tangents[d + 1] * w;
						z += tangents[d + 2] * w;
					}
				final l2 = Math.sqrt(x * x + y * y + z * z);
				final s = l2 > 0 ? k / l2 : 0;
				morphed.setFloat(p, x * s);
				morphed.setFloat(p + 4, y * s);
				morphed.setFloat(p + 8, z * s);
			}
	}
}

/**
	Heaps' sampled animation with glTF's morph target weights beside it: each frame's weights,
	between two frames mixed as the transforms are, given to the objects' `MorphModel`s.
**/
class MorphAnimation extends h3d.anim.BufferAnimation {
	var tracks:Array<{model:String, first:Int, count:Int, frames:Array<Float>}> = [];
	var bound:Array<Null<MorphModel>> = [];
	var lastFrame = -1.0;

	public function new(name, frameCount, sampling) {
		super(name, frameCount, sampling);
	}

	/** Heaps' animation as the HMD library made it, with the weights' tracks beside it. **/
	public static function of(anim:h3d.anim.BufferAnimation, tracks:Array<ExtraMorphTrack>, extra:Extra):MorphAnimation {
		final m = new MorphAnimation(anim.name, anim.frameCount, anim.sampling);
		@:privateAccess anim.clone(m);
		for (t in tracks)
			m.tracks.push({model: t.model, first: t.first, count: t.count, frames: extra.blobFloats(t.frames)});
		return m;
	}

	override function clone(?a:h3d.anim.Animation):h3d.anim.Animation {
		if (a == null)
			a = new MorphAnimation(name, frameCount, sampling);
		super.clone(a);
		final m = Std.downcast(a, MorphAnimation);
		if (m != null)
			m.tracks = tracks;
		return a;
	}

	override function bind(base:h3d.scene.Object) {
		super.bind(base);
		bound = [];
		for (t in tracks) {
			final o = base.name == t.model ? base : base.getObjectByName(t.model);
			bound.push(o == null ? null : GltfModel.morphOf(o));
		}
		lastFrame = -1;
	}

	override function sync(decompose = false) {
		super.sync(decompose);
		if (frame == lastFrame)
			return;
		lastFrame = frame;
		// The frames mixed as BufferAnimation mixes them.
		var f1 = getIFrame();
		var f2 = (f1 + 1) % frameCount;
		final k = frame - f1;
		if (f1 < 0)
			f1 = f2 = 0;
		else if (frame >= frameCount)
			f1 = f2 = frameCount - 1;
		else if (!loop && f2 == 0)
			f2 = frameCount - 1;
		for (i => t in tracks) {
			final m = bound[i];
			if (m == null)
				continue;
			final w = [
				for (c in 0...t.count)
					t.frames[f1 * t.count + c] * (1 - k) + t.frames[f2 * t.count + c] * k
			];
			m.setWeights(w, t.first);
		}
	}
}
#end
