import hxd.fmt.gltf.Accessors;
import hxd.fmt.gltf.Reader;

/**
	Where a glTF file's triangles are, worked out from the file alone, at rest or at a time in an
	animation: what the converted model must show in Heaps. Written apart from the converter on
	purpose (its own matrices, quaternions and samplers), so the two check each other; only the
	reader and the accessors are shared, and those have tests of their own.

	Triangles come out in Heaps' space and winding: the point (x, y, z) at (z, -x, y), and each
	triangle turned so that, as in the glTF file, the side it faces is the side drawn.
**/
class Oracle {
	public final gltf:Gltf;

	final nodes:Array<Dynamic>;
	final parent:Array<Int>;

	public function new(gltf:Gltf) {
		this.gltf = gltf;
		nodes = gltf.root.nodes == null ? [] : cast gltf.root.nodes;
		parent = [for (_ in nodes) -1];
		for (i => n in nodes)
			if (n.children != null)
				for (c in (n.children : Array<Int>))
					parent[c] = i;
	}

	public function sceneNodes():Array<Int> {
		final scenes = gltf.root.scenes;
		var roots:Array<Int>;
		if (scenes != null && scenes.length > 0) {
			final s = gltf.root.scene != null ? gltf.root.scene : 0;
			roots = scenes[s].nodes == null ? [] : scenes[s].nodes;
		} else
			roots = [for (i in 0...nodes.length) if (parent[i] < 0) i];
		final out = [];
		function walk(i:Int) {
			out.push(i);
			final c:Array<Int> = nodes[i].children;
			if (c != null)
				for (k in c)
					walk(k);
		}
		for (r in roots)
			walk(r);
		return out;
	}

	// ---- Matrices: column-major arrays, points as columns ----

	static function trs(t:Array<Float>, q:Array<Float>, s:Array<Float>):Array<Float> {
		final l = Math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
		final x = q[0] / l, y = q[1] / l, z = q[2] / l, w = q[3] / l;
		// R from the quaternion, the usual way, then columns scaled.
		final r00 = 1 - 2 * y * y - 2 * z * z, r01 = 2 * x * y - 2 * z * w, r02 = 2 * x * z + 2 * y * w;
		final r10 = 2 * x * y + 2 * z * w, r11 = 1 - 2 * x * x - 2 * z * z, r12 = 2 * y * z - 2 * x * w;
		final r20 = 2 * x * z - 2 * y * w, r21 = 2 * y * z + 2 * x * w, r22 = 1 - 2 * x * x - 2 * y * y;
		return [
			r00 * s[0], r10 * s[0], r20 * s[0], 0,
			r01 * s[1], r11 * s[1], r21 * s[1], 0,
			r02 * s[2], r12 * s[2], r22 * s[2], 0,
			t[0], t[1], t[2], 1
		];
	}

	static function mul(a:Array<Float>, b:Array<Float>):Array<Float> {
		final r = [];
		for (c in 0...4)
			for (row in 0...4) {
				var v = 0.0;
				for (k in 0...4)
					v += a[k * 4 + row] * b[c * 4 + k];
				r[c * 4 + row] = v;
			}
		return r;
	}

	static function apply(m:Array<Float>, p:Array<Float>):Array<Float> {
		return [
			m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12],
			m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13],
			m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14]
		];
	}

	static function det(m:Array<Float>):Float {
		return m[0] * (m[5] * m[10] - m[9] * m[6]) - m[4] * (m[1] * m[10] - m[9] * m[2]) + m[8] * (m[1] * m[6] - m[5] * m[2]);
	}

	// ---- Animation ----

	/**
		Each node's morph target weights at `time` in animation `anim` (null: at rest): the node's
		own, else its mesh's, else none; an animation's `weights` channel over them.
	**/
	function morphWeights(anim:Null<Int>, time:Float):Array<Null<Array<Float>>> {
		final out:Array<Null<Array<Float>>> = [];
		for (i => n in nodes) {
			if (n.mesh == null)
				continue;
			final mesh = gltf.root.meshes[n.mesh];
			final w:Array<Float> = n.weights != null ? n.weights : mesh.weights;
			if (w != null)
				out[i] = w.copy();
			else {
				final targets:Array<Dynamic> = mesh.primitives[0].targets;
				if (targets != null)
					out[i] = [for (_ in targets) 0.0];
			}
		}
		if (anim != null) {
			final a = gltf.root.animations[anim];
			for (c in a.channels) {
				final node = c.target.node;
				if (node == null || c.target.path != "weights" || out[node] == null)
					continue;
				final smp = a.samplers[c.sampler];
				out[node] = evaluate(Accessors.floats(gltf, smp.input), Accessors.floats(gltf, smp.output), out[node].length,
					smp.interpolation == null ? "LINEAR" : smp.interpolation, time, false);
			}
		}
		return out;
	}

	/** EXT_mesh_gpu_instancing: each instance's matrix, or null for a node without. **/
	function instances(node:Dynamic):Null<Array<Array<Float>>> {
		final ext:Dynamic = node.extensions == null ? null : Reflect.field(node.extensions, "EXT_mesh_gpu_instancing");
		if (ext == null || ext.attributes == null)
			return null;
		final at:Dynamic = ext.attributes;
		inline function get(name:String):Null<Array<Float>>
			return Reflect.hasField(at, name) ? Accessors.floats(gltf, Reflect.field(at, name)) : null;
		final t = get("TRANSLATION"), r = get("ROTATION"), s = get("SCALE");
		final count = t != null ? Std.int(t.length / 3) : r != null ? Std.int(r.length / 4) : s != null ? Std.int(s.length / 3) : 0;
		return [
			for (k in 0...count)
				trs(t == null ? [0., 0, 0] : t.slice(k * 3, k * 3 + 3), r == null ? [0., 0, 0, 1] : r.slice(k * 4, k * 4 + 4),
					s == null ? [1., 1, 1] : s.slice(k * 3, k * 3 + 3))
		];
	}

	/** Each node's local matrix at `time` in animation `anim` (null: at rest). **/
	function locals(anim:Null<Int>, time:Float):Array<Array<Float>> {
		final t:Array<Array<Float>> = [], r:Array<Array<Float>> = [], s:Array<Array<Float>> = [];
		final fixed:Array<Array<Float>> = [];
		for (i => n in nodes) {
			if (n.matrix != null) {
				fixed[i] = (n.matrix : Array<Float>).copy();
				continue;
			}
			t[i] = n.translation != null ? n.translation : [0., 0, 0];
			r[i] = n.rotation != null ? n.rotation : [0., 0, 0, 1];
			s[i] = n.scale != null ? n.scale : [1., 1, 1];
		}
		if (anim != null) {
			final a = gltf.root.animations[anim];
			for (c in a.channels) {
				final node = c.target.node;
				if (node == null || fixed[node] != null)
					continue;
				final smp = a.samplers[c.sampler];
				final path = c.target.path;
				if (path != "translation" && path != "rotation" && path != "scale")
					continue;
				final v = evaluate(Accessors.floats(gltf, smp.input), Accessors.floats(gltf, smp.output), path == "rotation" ? 4 : 3,
					smp.interpolation == null ? "LINEAR" : smp.interpolation, time, path == "rotation");
				switch path {
					case "translation": t[node] = v;
					case "rotation": r[node] = v;
					default: s[node] = v;
				}
			}
		}
		return [for (i in 0...nodes.length) fixed[i] != null ? fixed[i] : trs(t[i], r[i], s[i])];
	}

	static function evaluate(times:Array<Float>, out:Array<Float>, n:Int, interp:String, time:Float, rotation:Bool):Array<Float> {
		final cubic = interp == "CUBICSPLINE";
		function value(k:Int):Array<Float> {
			final o = cubic ? (3 * k + 1) * n : k * n;
			return out.slice(o, o + n);
		}
		if (time <= times[0])
			return value(0);
		final last = times.length - 1;
		if (time >= times[last])
			return value(last);
		var k = 0;
		while (times[k + 1] <= time)
			k++;
		final span = times[k + 1] - times[k];
		final u = (time - times[k]) / span;
		if (interp == "STEP")
			return value(k);
		if (cubic) {
			final a = value(k), b = value(k + 1);
			final ra = (3 * k + 2) * n, lb = (3 * (k + 1)) * n;
			final res = [];
			for (c in 0...n)
				res.push((2 * u * u * u - 3 * u * u + 1) * a[c] + (u * u * u - 2 * u * u + u) * span * out[ra + c]
					+ (-2 * u * u * u + 3 * u * u) * b[c] + (u * u * u - u * u) * span * out[lb + c]);
			return res;
		}
		final a = value(k), b = value(k + 1);
		if (!rotation)
			return [for (c in 0...n) a[c] * (1 - u) + b[c] * u];
		// Spherical, the shorter way round.
		var d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
		var bb = b;
		if (d < 0) {
			d = -d;
			bb = [for (x in b) -x];
		}
		if (d > 0.99999)
			return [for (c in 0...4) a[c] * (1 - u) + bb[c] * u];
		final angle = Math.acos(d);
		final wa = Math.sin((1 - u) * angle) / Math.sin(angle), wb = Math.sin(u * angle) / Math.sin(angle);
		return [for (c in 0...4) a[c] * wa + bb[c] * wb];
	}

	public function duration(anim:Int):Float {
		var d = 0.0;
		final a = gltf.root.animations[anim];
		for (c in a.channels) {
			final times = Accessors.floats(gltf, a.samplers[c.sampler].input);
			if (times.length > 0)
				d = Math.max(d, times[times.length - 1]);
		}
		return d;
	}

	// ---- Triangles ----

	/** Every triangle drawn, as 9 numbers (3 corners, Heaps' space and winding). **/
	public function triangles(?anim:Int, time = 0.0):Array<Array<Float>> {
		final local = locals(anim, time);
		final morph = morphWeights(anim, time);
		final world:Array<Array<Float>> = [];
		function worldOf(i:Int):Array<Float> {
			if (world[i] != null)
				return world[i];
			final m = parent[i] < 0 ? local[i] : mul(worldOf(parent[i]), local[i]);
			world[i] = m;
			return m;
		}
		final tris = [];
		for (i in sceneNodes()) {
			final node = nodes[i];
			if (node.mesh == null)
				continue;
			final mesh = gltf.root.meshes[node.mesh];
			final skinned = node.skin != null;
			var jointMats:Array<Array<Float>> = null;
			if (skinned) {
				final skin = gltf.root.skins[node.skin];
				final ibms = skin.inverseBindMatrices == null ? null : Accessors.floats(gltf, skin.inverseBindMatrices);
				jointMats = [];
				for (k => j in skin.joints) {
					final ibm = ibms == null ? [1., 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] : ibms.slice(k * 16, k * 16 + 16);
					jointMats.push(mul(worldOf(j), ibm));
				}
			}
			final inst = skinned ? null : instances(node);
			final placements = inst == null ? [worldOf(i)] : [for (im in inst) mul(worldOf(i), im)];
			for (m in placements)
			for (prim in mesh.primitives) {
				final mirrored = !skinned && det(m) < 0;
				final mode = prim.mode == null ? 4 : prim.mode;
				if (mode < 4 || !prim.attributes.exists("POSITION"))
					continue;
				final pos = Accessors.floats(gltf, prim.attributes.get("POSITION"));
				final count = Std.int(pos.length / 3);
				// Morph targets: each target's position offsets, by its weight.
				final targets:Array<Dynamic> = prim.targets;
				if (targets != null && morph[i] != null)
					for (ti => tg in targets) {
						final wt = ti < morph[i].length ? morph[i][ti] : 0.0;
						if (wt == 0 || tg.POSITION == null)
							continue;
						final d = Accessors.floats(gltf, tg.POSITION);
						for (k in 0...pos.length)
							pos[k] += d[k] * wt;
					}
				final idx = prim.indices == null ? [for (k in 0...count) k] : Accessors.ints(gltf, prim.indices);
				var joints:Array<Int> = null, weights:Array<Float> = null;
				if (skinned && prim.attributes.exists("JOINTS_0")) {
					joints = Accessors.ints(gltf, prim.attributes.get("JOINTS_0"));
					weights = Accessors.floats(gltf, prim.attributes.get("WEIGHTS_0"));
				}
				function corner(v:Int):Array<Float> {
					final p = [pos[v * 3], pos[v * 3 + 1], pos[v * 3 + 2]];
					var w:Array<Float>;
					if (!skinned)
						w = apply(m, p);
					else if (joints == null)
						w = apply(jointMats[0], p);
					else {
						w = [0., 0, 0];
						var sum = 0.0;
						for (k in 0...4)
							sum += weights[v * 4 + k];
						for (k in 0...4) {
							final wk = weights[v * 4 + k] / sum;
							if (wk == 0)
								continue;
							final q = apply(jointMats[joints[v * 4 + k]], p);
							for (c in 0...3)
								w[c] += q[c] * wk;
						}
					}
					return [w[2], -w[0], w[1]];
				}
				final order = [];
				switch mode {
					case 4:
						var k = 0;
						while (k + 2 < idx.length) {
							order.push([idx[k], idx[k + 1], idx[k + 2]]);
							k += 3;
						}
					case 5:
						for (k in 0...idx.length - 2)
							order.push(k % 2 == 0 ? [idx[k], idx[k + 1], idx[k + 2]] : [idx[k + 1], idx[k], idx[k + 2]]);
					case 6:
						for (k in 1...idx.length - 1)
							order.push([idx[0], idx[k], idx[k + 1]]);
					default:
				}
				for (t in order) {
					final a = corner(t[0]), b = corner(t[1]), c = corner(t[2]);
					// The axes mirror, which turns the winding round; a mirrored node turns it back.
					tris.push(mirrored ? a.concat(b).concat(c) : a.concat(c).concat(b));
				}
			}
		}
		return tris;
	}
}
