import h3d.scene.Object;

/**
	Where Heaps draws a converted model's triangles: read back from the objects Heaps' own HMD
	library made (`makeObject`), each mesh through its absolute position, each skin through the
	joint palette Heaps computes for the current pose, as its skinning shader would.
**/
class HeapsSide {
	/** Every triangle drawn under `root`, as 9 numbers (3 corners, world space). **/
	public static function triangles(root:Object):Array<Array<Float>> {
		final out = [];
		newFrame(root);
		collect(root, out);
		return out;
	}

	/**
		What a drawn frame does before anything reads a joint: each skin's palette for the current
		pose, and a new frame number, without which a joint object (what a mesh on a bone follows)
		keeps the pose of the frame it was first read in.
	**/
	@:access(h3d.scene.Skin)
	@:access(h3d.scene.Object)
	static function newFrame(o:Object) {
		final skin = Std.downcast(o, h3d.scene.Skin);
		if (skin != null) {
			skin.getAbsPos();
			skin.jointsUpdated = true;
			skin.forceJointsUpdateOnFrame = -1;
			skin.syncJoints();
			skin.lastFrame++;
		}
		for (c in o)
			newFrame(c);
	}

	@:access(h3d.scene.Skin)
	@:access(h3d.prim.HMDModel)
	static function collect(o:Object, out:Array<Array<Float>>) {
		final mesh = Std.downcast(o, h3d.scene.Mesh);
		if (mesh != null) {
			final prim = Std.downcast(mesh.primitive, h3d.prim.HMDModel);
			if (prim != null) {
				final geom = prim.data;
				final lib = prim.lib;
				final skin = Std.downcast(o, h3d.scene.Skin);
				final inputs = [new hxd.fmt.hmd.Data.GeometryFormat("position", DVec3)];
				if (skin != null) {
					inputs.push(new hxd.fmt.hmd.Data.GeometryFormat("weights", DVec3));
					inputs.push(new hxd.fmt.hmd.Data.GeometryFormat("indexes", DBytes4));
				}
				final format = hxd.BufferFormat.make(inputs);
				final buf = lib.getBuffers(geom, format);
				final stride = format.stride;
				final points:Array<Array<Float>> = [];
				final abs = mesh.getAbsPos();
				if (skin != null) {
					skin.jointsUpdated = true;
					skin.forceJointsUpdateOnFrame = -1;
					skin.syncJoints();
				}
				// A morphed mesh: its positions as drawn now, not as stored.
				final morph = Std.downcast(prim, hxd.fmt.gltf.Morph.MorphModel);
				final morphed = morph == null ? null : morph.vertexBytes();
				final mstride = geom.vertexFormat.strideBytes;
				// A split skin: a vertex names joints by slot in its index group's list.
				final groupOfVertex:Array<Int> = [];
				final splits = skin == null ? null : skin.skinData.splitJoints;
				if (splits != null) {
					var pos = 0;
					for (gi => n in geom.indexCounts) {
						for (i in pos...pos + n)
							groupOfVertex[buf.indexes[i]] = gi;
						pos += n;
					}
				}
				for (v in 0...geom.vertexCount) {
					final p = morphed == null ? new h3d.col.Point(buf.vertexes[v * stride], buf.vertexes[v * stride + 1],
						buf.vertexes[v * stride + 2]) : new h3d.col.Point(morphed.getFloat(v * mstride), morphed.getFloat(v * mstride + 4),
							morphed.getFloat(v * mstride + 8));
					if (skin == null) {
						p.transform(abs);
						points.push([p.x, p.y, p.z]);
					} else {
						final w0 = buf.vertexes[v * stride + 3], w1 = buf.vertexes[v * stride + 4], w2 = buf.vertexes[v * stride + 5];
						final packed = haxe.io.FPHelper.floatToI32(buf.vertexes[v * stride + 6]);
						final ws = [w0, w1, w2, 1 - w0 - w1 - w2];
						final acc = [0., 0, 0];
						for (k in 0...4) {
							if (ws[k] <= 1e-7)
								continue;
							var bi = (packed >>> (8 * k)) & 0xFF;
							if (splits != null)
								bi = splits[groupOfVertex[v]].joints[bi].bindIndex;
							final q = p.clone();
							q.transform(skin.currentPalette[bi]);
							acc[0] += q.x * ws[k];
							acc[1] += q.y * ws[k];
							acc[2] += q.z * ws[k];
						}
						points.push(acc);
					}
				}
				var t = 0;
				while (t + 2 < buf.indexes.length) {
					final a = points[buf.indexes[t]], b = points[buf.indexes[t + 1]], c = points[buf.indexes[t + 2]];
					out.push(a.concat(b).concat(c));
					t += 3;
				}
			}
		}
		for (c in o)
			collect(c, out);
	}

	/**
		Which of `want` (the oracle's) have no match in `got` (Heaps'), and which of `got` have none in
		`want`: two triangles match when their corners are within `tol`, in the same turn (any
		corner first, as a different start draws the same face).
	**/
	public static function compare(want:Array<Array<Float>>, got:Array<Array<Float>>, tol:Float):{missing:Int, extra:Int, worst:Float, example:String} {
		final cell = tol * 2;
		// A cell's hash: cells that share one only give more candidates, each still compared.
		final grid = new Map<Int, Array<Int>>();
		inline function hash(x:Int, y:Int, z:Int):Int
			return (x * 73856093) ^ (y * 19349663) ^ (z * 83492791);
		inline function key(x:Float, y:Float, z:Float)
			return hash(Math.floor(x / cell), Math.floor(y / cell), Math.floor(z / cell));
		inline function cx(t:Array<Float>)
			return (t[0] + t[3] + t[6]) / 3;
		inline function cy(t:Array<Float>)
			return (t[1] + t[4] + t[7]) / 3;
		inline function cz(t:Array<Float>)
			return (t[2] + t[5] + t[8]) / 3;
		for (i => t in want) {
			final k = key(cx(t), cy(t), cz(t));
			var l = grid.get(k);
			if (l == null) {
				l = [];
				grid.set(k, l);
			}
			l.push(i);
		}
		final used = [for (_ in want) false];
		var extra = 0;
		var worst = 0.0;
		for (t in got) {
			final x = Math.floor(cx(t) / cell), y = Math.floor(cy(t) / cell), z = Math.floor(cz(t) / cell);
			var found = -1;
			var foundErr = 0.0;
			for (dx in -1...2) {
				for (dy in -1...2) {
					for (dz in -1...2) {
						final l = grid.get(hash(x + dx, y + dy, z + dz));
						if (l == null)
							continue;
						// The closest: triangles smaller than the tolerance have several in reach.
						for (i in l) {
							if (used[i])
								continue;
							final e = turnError(want[i], t);
							if (e <= tol && (found < 0 || e < foundErr)) {
								found = i;
								foundErr = e;
							}
						}
					}
				}
			}
			if (found < 0)
				extra++;
			else {
				used[found] = true;
				worst = Math.max(worst, foundErr);
			}
		}
		var missing = 0;
		var example = "";
		for (i => u in used)
			if (!u) {
				if (missing == 0)
					example = describeMiss(want[i], got);
				missing++;
			}
		return {missing: missing, extra: extra, worst: worst, example: example};
	}

	/** A triangle with no match, and the nearest one drawn: what a failure shows. **/
	static function describeMiss(t:Array<Float>, got:Array<Array<Float>>):String {
		var best = Math.POSITIVE_INFINITY, nearest:Array<Float> = null;
		for (g in got) {
			final e = turnError(t, g);
			if (e < best) {
				best = e;
				nearest = g;
			}
		}
		inline function fmt(a:Array<Float>)
			return a == null ? "none" : "[" + [for (v in a) Math.round(v * 1e5) / 1e5].join(",") + "]";
		return 'e.g. ${fmt(t)}, nearest drawn ${fmt(nearest)} (off by $best)';
	}

	/** The largest corner distance between two triangles, the best of the three starts. **/
	static function turnError(a:Array<Float>, b:Array<Float>):Float {
		var best = Math.POSITIVE_INFINITY;
		for (s in 0...3) {
			var e = 0.0;
			for (k in 0...3) {
				final j = (k + s) % 3;
				final dx = a[k * 3] - b[j * 3], dy = a[k * 3 + 1] - b[j * 3 + 1], dz = a[k * 3 + 2] - b[j * 3 + 2];
				e = Math.max(e, Math.sqrt(dx * dx + dy * dy + dz * dz));
			}
			best = Math.min(best, e);
		}
		return best;
	}
}
