package hxd.fmt.gltf;

/**
	A 4x4 matrix of doubles in glTF's own convention: column-major (`m[col * 4 + row]`), points as
	columns (`p' = M p`), right-handed, Y up. All of the converter's sums are done in it, and only
	the result is turned into Heaps' space (`toHeaps`): that one place is where the axes change.

	```haxe
	var m = Mat.fromTRS([1, 2, 3], [0, 0, 0, 1], [1, 1, 1]);
	var p = m.point(0, 0, 0); // [1, 2, 3]
	```
**/
abstract Mat(Array<Float>) {
	public inline function new(a:Array<Float>) {
		this = a;
	}

	@:arrayAccess inline function get(i:Int):Float {
		return this[i];
	}

	@:arrayAccess inline function set(i:Int, v:Float):Float {
		return this[i] = v;
	}

	public inline function array():Array<Float> {
		return this;
	}

	public static function identity():Mat {
		return new Mat([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
	}

	public function copy():Mat {
		return new Mat(this.copy());
	}

	/** Translation, rotation (a quaternion x, y, z, w) and scale, applied scale first. **/
	public static function fromTRS(t:Array<Float>, r:Array<Float>, s:Array<Float>):Mat {
		final x = r[0], y = r[1], z = r[2], w = r[3];
		final xx = x * x, yy = y * y, zz = z * z;
		final xy = x * y, xz = x * z, yz = y * z;
		final wx = w * x, wy = w * y, wz = w * z;
		return new Mat([
			(1 - 2 * (yy + zz)) * s[0], (2 * (xy + wz)) * s[0], (2 * (xz - wy)) * s[0], 0,
			(2 * (xy - wz)) * s[1], (1 - 2 * (xx + zz)) * s[1], (2 * (yz + wx)) * s[1], 0,
			(2 * (xz + wy)) * s[2], (2 * (yz - wx)) * s[2], (1 - 2 * (xx + yy)) * s[2], 0,
			t[0], t[1], t[2], 1
		]);
	}

	/** `a * b`: `b` applied first. **/
	public static function mul(a:Mat, b:Mat):Mat {
		final r = new Array<Float>();
		r.resize(16);
		for (c in 0...4)
			for (row in 0...4) {
				var v = 0.0;
				for (k in 0...4)
					v += a[k * 4 + row] * b[c * 4 + k];
				r[c * 4 + row] = v;
			}
		return new Mat(r);
	}

	public function point(x:Float, y:Float, z:Float):Array<Float> {
		return [
			this[0] * x + this[4] * y + this[8] * z + this[12],
			this[1] * x + this[5] * y + this[9] * z + this[13],
			this[2] * x + this[6] * y + this[10] * z + this[14]
		];
	}

	public function vector(x:Float, y:Float, z:Float):Array<Float> {
		return [
			this[0] * x + this[4] * y + this[8] * z,
			this[1] * x + this[5] * y + this[9] * z,
			this[2] * x + this[6] * y + this[10] * z
		];
	}

	/** The determinant of the upper 3x3: below zero, the matrix mirrors (and turns faces inside out). **/
	public function det3():Float {
		final a = this;
		return a[0] * (a[5] * a[10] - a[9] * a[6]) - a[4] * (a[1] * a[10] - a[9] * a[2]) + a[8] * (a[1] * a[6] - a[5] * a[2]);
	}

	/** The inverse of an affine matrix (bottom row 0, 0, 0, 1). **/
	public function inverse():Mat {
		final a = this;
		final d = det3();
		if (Math.abs(d) < 1e-30)
			return identity();
		final id = 1 / d;
		final r = new Array<Float>();
		r.resize(16);
		r[0] = (a[5] * a[10] - a[9] * a[6]) * id;
		r[1] = -(a[1] * a[10] - a[9] * a[2]) * id;
		r[2] = (a[1] * a[6] - a[5] * a[2]) * id;
		r[4] = -(a[4] * a[10] - a[8] * a[6]) * id;
		r[5] = (a[0] * a[10] - a[8] * a[2]) * id;
		r[6] = -(a[0] * a[6] - a[4] * a[2]) * id;
		r[8] = (a[4] * a[9] - a[8] * a[5]) * id;
		r[9] = -(a[0] * a[9] - a[8] * a[1]) * id;
		r[10] = (a[0] * a[5] - a[4] * a[1]) * id;
		r[3] = r[7] = r[11] = 0;
		r[15] = 1;
		r[12] = -(r[0] * a[12] + r[4] * a[13] + r[8] * a[14]);
		r[13] = -(r[1] * a[12] + r[5] * a[13] + r[9] * a[14]);
		r[14] = -(r[2] * a[12] + r[6] * a[13] + r[10] * a[14]);
		return new Mat(r);
	}

	/**
		Split into translation, rotation (a unit quaternion, x, y, z, w with w >= 0) and scale. A
		mirroring matrix gets its mirror on the scale's x. Shear is lost: the rotation is the
		closest one the columns give.
	**/
	public function decompose():{t:Array<Float>, r:Array<Float>, s:Array<Float>} {
		final a = this;
		var sx = Math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]);
		final sy = Math.sqrt(a[4] * a[4] + a[5] * a[5] + a[6] * a[6]);
		final sz = Math.sqrt(a[8] * a[8] + a[9] * a[9] + a[10] * a[10]);
		if (det3() < 0)
			sx = -sx;
		inline function safe(v:Float, s:Float)
			return s == 0 ? 0 : v / s;
		final m00 = safe(a[0], sx), m10 = safe(a[1], sx), m20 = safe(a[2], sx);
		final m01 = safe(a[4], sy), m11 = safe(a[5], sy), m21 = safe(a[6], sy);
		final m02 = safe(a[8], sz), m12 = safe(a[9], sz), m22 = safe(a[10], sz);
		final q = quatFromRotation(m00, m01, m02, m10, m11, m12, m20, m21, m22);
		return {t: [a[12], a[13], a[14]], r: q, s: [sx, sy, sz]};
	}

	/** A rotation matrix (rows of a column-vector matrix) as a unit quaternion with w >= 0. **/
	public static function quatFromRotation(m00:Float, m01:Float, m02:Float, m10:Float, m11:Float, m12:Float, m20:Float, m21:Float, m22:Float):Array<Float> {
		var x, y, z, w;
		final trace = m00 + m11 + m22;
		if (trace > 0) {
			final s = 0.5 / Math.sqrt(trace + 1);
			w = 0.25 / s;
			x = (m21 - m12) * s;
			y = (m02 - m20) * s;
			z = (m10 - m01) * s;
		} else if (m00 > m11 && m00 > m22) {
			final s = 2 * Math.sqrt(1 + m00 - m11 - m22);
			w = (m21 - m12) / s;
			x = 0.25 * s;
			y = (m01 + m10) / s;
			z = (m02 + m20) / s;
		} else if (m11 > m22) {
			final s = 2 * Math.sqrt(1 + m11 - m00 - m22);
			w = (m02 - m20) / s;
			x = (m01 + m10) / s;
			y = 0.25 * s;
			z = (m12 + m21) / s;
		} else {
			final s = 2 * Math.sqrt(1 + m22 - m00 - m11);
			w = (m10 - m01) / s;
			x = (m02 + m20) / s;
			y = (m12 + m21) / s;
			z = 0.25 * s;
		}
		final l = Math.sqrt(x * x + y * y + z * z + w * w);
		final k = (w < 0 ? -1 : 1) / (l == 0 ? 1 : l);
		return [x * k, y * k, z * k, w * k];
	}

	// ---- glTF space to Heaps space ----

	/**
		Where a glTF point lands in Heaps: (x, y, z) to (z, -x, y). Up (glTF's +Y) becomes Heaps' +Z,
		glTF's front (+Z) becomes +X, and the right-handed space becomes Heaps' left-handed one. It is
		where Heaps' own FBX converter puts a Y-up model exported to both formats (Kenney's packs
		ship both), so a pack's `.glb` and `.fbx` stand the same way in a scene.
	**/
	public static inline function hx(x:Float, y:Float, z:Float):Float
		return z;

	public static inline function hy(x:Float, y:Float, z:Float):Float
		return -x;

	public static inline function hz(x:Float, y:Float, z:Float):Float
		return y;

	/** The axis change as a matrix, and its inverse (its transpose: it only permutes and negates). **/
	static final AXES = new Mat([0, -1, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 1]);

	static final AXES_INV = new Mat([0, 0, 1, 0, -1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1]);

	/** A glTF transform as the same transform in Heaps' space: `AXES * m * AXES⁻¹`. **/
	public function toHeapsSpace():Mat {
		return mul(mul(AXES, new Mat(this)), AXES_INV);
	}

	/**
		A transform already in Heaps' space as an HMD position: translation, the quaternion's x, y, z
		(Heaps rebuilds w as the positive root) and scale. Heaps' `Quat.toMatrix` is the transposed
		(row-vector) form of the same rotation, so the quaternion carries over as it is.
	**/
	public function toPosition():hxd.fmt.hmd.Data.Position {
		final d = decompose();
		final p = new hxd.fmt.hmd.Data.Position();
		p.x = clean(d.t[0]);
		p.y = clean(d.t[1]);
		p.z = clean(d.t[2]);
		p.qx = clean(d.r[0]);
		p.qy = clean(d.r[1]);
		p.qz = clean(d.r[2]);
		p.sx = clean(d.s[0]);
		p.sy = clean(d.s[1]);
		p.sz = clean(d.s[2]);
		return p;
	}

	/** Nearly whole numbers made whole, so a scale of 0.99999994 is written as 1 and a file stays small. **/
	public static function clean(v:Float):Float {
		final r = Math.fround(v);
		return Math.abs(v - r) < 1e-6 ? r : v;
	}
}
