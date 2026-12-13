import haxe.io.Bytes;
import haxe.io.BytesOutput;
import hxd.fmt.gltf.Accessors;
import hxd.fmt.gltf.Mat;
import hxd.fmt.gltf.Reader;
import utest.Assert;

/** The reader, the accessors and the matrices, on small files made here. **/
class UnitTest extends utest.Test {
	/** A glTF file around `json`, its one buffer `bin` as a data URI. **/
	static function gltfWith(json:Dynamic, bin:Bytes):Gltf {
		json.asset = {version: "2.0"};
		json.buffers = [
			{
				byteLength: bin.length,
				uri: "data:application/octet-stream;base64," + haxe.crypto.Base64.encode(bin)
			}
		];
		return Reader.read(Bytes.ofString(haxe.Json.stringify(json)), "test.gltf");
	}

	function testGlbChunks() {
		final json = Bytes.ofString('{"asset":{"version":"2.0"},"buffers":[{"byteLength":4}]}  ');
		final bin = Bytes.alloc(4);
		bin.setInt32(0, 0x01020304);
		final out = new BytesOutput();
		out.writeInt32(0x46546C67);
		out.writeInt32(2);
		out.writeInt32(12 + 8 + json.length + 8 + bin.length);
		out.writeInt32(json.length);
		out.writeInt32(0x4E4F534A);
		out.write(json);
		out.writeInt32(bin.length);
		out.writeInt32(0x004E4942);
		out.write(bin);
		final g = Reader.read(out.getBytes(), "x.glb");
		Assert.equals(1, g.buffers.length);
		Assert.equals(0x01020304, g.buffers[0].getInt32(0));
	}

	function testRefusals() {
		Assert.raises(() -> Reader.read(Bytes.ofString('{"asset":{"version":"1.0"}}'), "old.gltf"), GltfError);
		Assert.raises(() -> Reader.read(Bytes.ofString('{"asset":{"version":"2.0","minVersion":"2.1"}}'), "new.gltf"), GltfError);
		Assert.raises(() -> Reader.read(Bytes.ofString('not json'), "bad.gltf"), GltfError);
		// A buffer in a file that is not there: the message names the file.
		try {
			Reader.read(Bytes.ofString('{"asset":{"version":"2.0"},"buffers":[{"byteLength":4,"uri":"a%20b.bin"}]}'), "m.gltf", p -> null);
			Assert.fail("read");
		} catch (e:GltfError) {
			Assert.isTrue(e.message.indexOf("a b.bin") >= 0, e.message);
		}
	}

	function testComponentTypes() {
		final b = Bytes.alloc(16);
		b.set(0, 255); // ubyte 255, normalized 1
		b.set(1, 0x80); // byte -128, normalized -1
		b.setUInt16(2, 65535);
		b.setUInt16(4, 0x8000); // short -32768
		b.setInt32(8, -1); // uint 4294967295
		b.setFloat(12, 0.25);
		final g = gltfWith({
			bufferViews: [{buffer: 0, byteLength: 16}],
			accessors: [
				{bufferView: 0, byteOffset: 0, componentType: 5121, normalized: true, count: 1, type: "SCALAR"},
				{bufferView: 0, byteOffset: 1, componentType: 5120, normalized: true, count: 1, type: "SCALAR"},
				{bufferView: 0, byteOffset: 2, componentType: 5123, count: 1, type: "SCALAR"},
				{bufferView: 0, byteOffset: 4, componentType: 5122, count: 1, type: "SCALAR"},
				{bufferView: 0, byteOffset: 8, componentType: 5125, count: 1, type: "SCALAR"},
				{bufferView: 0, byteOffset: 12, componentType: 5126, count: 1, type: "SCALAR"},
			]
		}, b);
		Assert.floatEquals(1, Accessors.floats(g, 0)[0]);
		Assert.floatEquals(-1, Accessors.floats(g, 1)[0]);
		Assert.equals(65535, Accessors.ints(g, 2)[0]);
		Assert.equals(-32768, Accessors.ints(g, 3)[0]);
		Assert.floatEquals(4294967295.0, Accessors.floats(g, 4)[0]);
		Assert.floatEquals(0.25, Accessors.floats(g, 5)[0]);
		Assert.raises(() -> Accessors.ints(g, 5), GltfError);
		// An unsigned int above 2^31, as a whole number: the Int of the same bits.
		Assert.equals(-1, Accessors.ints(g, 4)[0]);
	}

	/** A meshopt file's fallback buffer has no data: read only when something needs it. **/
	function testMeshoptFallback() {
		final json = '{"asset":{"version":"2.0"},"buffers":[{"byteLength":64,"extensions":{"EXT_meshopt_compression":{"fallback":true}}}],'
			+ '"bufferViews":[{"buffer":0,"byteLength":12}],"accessors":[{"bufferView":0,"componentType":5126,"count":1,"type":"VEC3"}]}';
		final g = Reader.read(Bytes.ofString(json), "m.gltf");
		try {
			Accessors.floats(g, 0);
			Assert.fail("read");
		} catch (e:GltfError) {
			Assert.isTrue(e.message.indexOf("fallback") >= 0, e.message);
		}
	}

	/**
		Khronos' meshopt test file carries its data twice, compressed and in a fallback buffer: every
		view decoded must be the fallback's bytes (attribute streams of both versions, triangles,
		indices, every filter). A filter may round one unit away (the specification allows it).
	**/
	function testMeshoptAgainstFallback() {
		if (!Samples.fetched())
			return;
		final path = Samples.SAMPLES + "/MeshoptCubeTest/glTF/MeshoptCubeTest.gltf";
		final f = Samples.open(path);
		final json:Dynamic = haxe.Json.parse(f.bytes.toString());
		final g = Reader.read(f.bytes, f.name, f.resolve);
		var checked = 0;
		final modes = new Map<String, Bool>();
		for (i in 0...json.bufferViews.length) {
			final v:Dynamic = json.bufferViews[i];
			final m:Dynamic = v.extensions == null ? null : v.extensions.KHR_meshopt_compression;
			if (m == null)
				continue;
			final fallback = g.buffers[v.buffer].sub(v.byteOffset == null ? 0 : v.byteOffset, v.byteLength);
			final decoded = g.viewBytes(i);
			final filter:String = m.filter == null ? "NONE" : m.filter;
			modes.set(m.mode + "/" + filter + "/v" + (m.mode == "ATTRIBUTES" ? g.buffers[m.buffer].get(m.byteOffset) & 15 : 0), true);
			var worst = 0;
			if (m.mode == "TRIANGLES") {
				// The encoder may start a triangle at another corner (the winding kept).
				final wide = m.byteStride == 4;
				inline function idx(b:Bytes, i:Int)
					return wide ? b.getInt32(i * 4) : b.getUInt16(i * 2);
				var t = 0;
				while (t * 3 < m.count) {
					final a = [for (k in 0...3) idx(decoded, t * 3 + k)];
					final b = [for (k in 0...3) idx(fallback, t * 3 + k)];
					var same = false;
					for (r in 0...3)
						if (a[r] == b[0] && a[(r + 1) % 3] == b[1] && a[(r + 2) % 3] == b[2])
							same = true;
					if (!same)
						worst = 99;
					t++;
				}
			} else if (filter == "EXPONENTIAL" || filter == "NONE")
				worst = decoded.compare(fallback) == 0 ? 0 : 99;
			else {
				// Components of 1 or 2 bytes, compared as numbers.
				final wide = m.byteStride == 8;
				var k = 0;
				while (k < decoded.length) {
					final a = wide ? decoded.getUInt16(k) : decoded.get(k);
					final b = wide ? fallback.getUInt16(k) : fallback.get(k);
					final mod = wide ? 0x10000 : 0x100;
					final d = Std.int(Math.min((a - b + mod) % mod, (b - a + mod) % mod));
					worst = Std.int(Math.max(worst, d));
					k += wide ? 2 : 1;
				}
			}
			Assert.isTrue(worst <= 1, 'view $i (${m.mode}, $filter): differs from the fallback by $worst');
			checked++;
		}
		Assert.isTrue(checked > 40, 'only $checked views checked');
		Sys.println("meshopt kinds checked: " + [for (k in modes.keys()) k].join(", "));
	}

	/**
		BrainStem compressed twice, with the attribute stream's version 1 (KHR) and version 0 (EXT):
		big streams (blocks after the first), every channel mode. Each view decodes the same.
	**/
	function testMeshoptVersionsAgree() {
		if (!Samples.fetched())
			return;
		final dir = Samples.SAMPLES + "/BrainStem/";
		final a = Samples.open(dir + "glTF-Meshopt/BrainStem.gltf"), b = Samples.open(dir + "glTF-Meshopt-EXT/BrainStem.gltf");
		final ga = Reader.read(a.bytes, a.name, a.resolve), gb = Reader.read(b.bytes, b.name, b.resolve);
		for (i in 0...ga.root.bufferViews.length) {
			final x = ga.viewBytes(i), y = gb.viewBytes(i);
			var first = -1;
			for (k in 0...x.length)
				if (x.get(k) != y.get(k)) {
					first = k;
					break;
				}
			final stride = ga.root.bufferViews[i].byteStride;
			Assert.isTrue(first < 0, 'view $i (stride $stride): first differs at byte $first (element ${stride == null ? -1 : Std.int(first / stride)})');
		}
	}

	/** glTF forbids an index of the largest value its type holds (primitive restart). **/
	function testPrimitiveRestart() {
		final b = Bytes.alloc(36 + 6);
		for (i in 0...9)
			b.setFloat(i * 4, i);
		b.setUInt16(36, 0);
		b.setUInt16(38, 1);
		b.setUInt16(40, 65535);
		final g = gltfWith({
			bufferViews: [{buffer: 0, byteLength: 36}, {buffer: 0, byteOffset: 36, byteLength: 6}],
			accessors: [
				{bufferView: 0, componentType: 5126, count: 3, type: "VEC3"},
				{bufferView: 1, componentType: 5123, count: 3, type: "SCALAR"}
			],
			meshes: [{primitives: [{attributes: {POSITION: 0}, indices: 1}]}],
			nodes: [{mesh: 0}],
			scenes: [{nodes: [0]}]
		}, b);
		try {
			hxd.fmt.gltf.ToHmd.convert(g);
			Assert.fail("converted");
		} catch (e:GltfError) {
			Assert.isTrue(e.message.indexOf("65535") >= 0, e.message);
		}
	}

	/** One wrap for both ways in Heaps: where glTF's differ, the one that is not repeat. **/
	function testWrapChoice() {
		inline function t(s:Int, tt:Int):hxd.fmt.gltf.Extra.ExtraTexture
			return {image: 0, texCoord: 0, wrapS: s, wrapT: tt};
		Assert.equals(h3d.mat.Data.Wrap.Repeat, hxd.fmt.gltf.GltfModel.GltfLibrary.wrapOf(t(10497, 10497)));
		Assert.equals(h3d.mat.Data.Wrap.Clamp, hxd.fmt.gltf.GltfModel.GltfLibrary.wrapOf(t(10497, 33071)));
		Assert.equals(h3d.mat.Data.Wrap.Mirror, hxd.fmt.gltf.GltfModel.GltfLibrary.wrapOf(t(33648, 10497)));
	}

	/** Morph targets: named, starting at the mesh's weights, each object with weights of its own. **/
	/** KHR_lights_punctual: each light on its node, shining down glTF's −Z, at the renderer's kind. **/
	function testLights() {
		final s = Math.sqrt(0.5);
		final json = {
			asset: {version: "2.0"},
			extensionsUsed: ["KHR_lights_punctual"],
			extensions: {
				KHR_lights_punctual: {
					lights: ([
						{type: "directional", name: "sun", color: [1, 0.5, 0.25], intensity: 4},
						{type: "spot", intensity: 9, range: 5, spot: {innerConeAngle: 0.2, outerConeAngle: 0.5}},
						{type: "point", intensity: 25}
					] : Array<Dynamic>)
				}
			},
			// The sun turned to shine down glTF's −Y; the spot and the point where they are put.
			nodes: ([
				{name: "top", children: [1, 2, 3]},
				{name: "sun", rotation: [-s, 0, 0, s], extensions: {KHR_lights_punctual: {light: 0}}},
				{name: "lamp", translation: [1, 2, 3], extensions: {KHR_lights_punctual: {light: 1}}},
				{name: "bulb", extensions: {KHR_lights_punctual: {light: 2}}}
			] : Array<Dynamic>),
			scenes: [{nodes: [0]}]
		};
		final model = hxd.fmt.gltf.GltfModel.fromBytes("lights.gltf", Bytes.ofString(haxe.Json.stringify(json)));
		Assert.equals(3, model.lights().length);
		Assert.equals(0, model.warnings.length, model.warnings.join("; "));
		inline function close(want:Array<Float>, v:h3d.Vector, what:String) {
			for (k in 0...3)
				Assert.floatEquals(want[k], [v.x, v.y, v.z][k], 1e-5, '$what: $v');
		}
		final before = h3d.mat.MaterialSetup.current;
		h3d.mat.MaterialSetup.current = new h3d.mat.PbrMaterialSetup();
		try {
			final root = model.makeObject();
			final sun = Std.downcast(root.getObjectByName("sun_light"), h3d.scene.pbr.DirLight);
			final lamp = Std.downcast(root.getObjectByName("lamp_light"), h3d.scene.pbr.SpotLight);
			final bulb = Std.downcast(root.getObjectByName("bulb_light"), h3d.scene.pbr.PointLight);
			Assert.notNull(sun);
			Assert.notNull(lamp);
			Assert.notNull(bulb);
			// glTF's −Y is Heaps' −Z: down.
			final down = sun.getAbsPos().front();
			down.normalize();
			close([0, 0, -1], down, "the sun's direction");
			Assert.floatEquals(2, sun.power);
			close([1, 0.5, 0.25], sun.color, "the sun's colour");
			// glTF (1, 2, 3) is Heaps (3, −1, 2); glTF's −Z is Heaps' −X.
			final at = lamp.getAbsPos();
			close([3, -1, 2], new h3d.Vector(at.tx, at.ty, at.tz), "the spot's place");
			final dir = at.front();
			dir.normalize();
			close([-1, 0, 0], dir, "the spot's direction");
			Assert.floatEquals(5, lamp.range);
			Assert.floatEquals(1, lamp.angle * Math.PI / 180, 1e-6);
			Assert.floatEquals(0.2, lamp.fallOff * Math.PI / 180, 1e-6);
			Assert.floatEquals(3, lamp.power);
			// No range: where 25 candela fade to a hundredth, 50; Heaps squares ten times the power.
			Assert.floatEquals(50, bulb.range);
			Assert.floatEquals(25, Math.pow(bulb.power * 10, 2), 1e-6);
			Assert.isNull(model.makeObject(false).getObjectByName("sun_light"));
		} catch (e:haxe.Exception) {
			h3d.mat.MaterialSetup.current = before;
			throw e;
		}
		h3d.mat.MaterialSetup.current = before;
		// The default renderer has no spot light: a point light, with a warning.
		hxd.fmt.gltf.GltfModel.GltfLibrary.warnings.splice(0, hxd.fmt.gltf.GltfModel.GltfLibrary.warnings.length);
		final plain = model.makeObject();
		Assert.isTrue(Std.isOfType(plain.getObjectByName("sun_light"), h3d.scene.fwd.DirLight));
		Assert.isTrue(Std.isOfType(plain.getObjectByName("lamp_light"), h3d.scene.fwd.PointLight));
		Assert.equals(1, hxd.fmt.gltf.GltfModel.GltfLibrary.warnings.length);
	}

	function testMorphWeights() {
		final b = Bytes.alloc(72);
		final tri = [0., 0, 0, 1, 0, 0, 0, 0, 1];
		for (i => v in tri)
			b.setFloat(i * 4, v);
		b.setFloat(36 + 4, 2); // the target lifts the first corner by 2 on glTF's y
		final json = {
			asset: {version: "2.0"},
			buffers: [{byteLength: 72, uri: "data:application/octet-stream;base64," + haxe.crypto.Base64.encode(b)}],
			bufferViews: [{buffer: 0, byteLength: 72}],
			accessors: [
				{bufferView: 0, componentType: 5126, count: 3, type: "VEC3", min: [0, 0, 0], max: [1, 0, 1]},
				{bufferView: 0, byteOffset: 36, componentType: 5126, count: 3, type: "VEC3", min: [0, 0, 0], max: [0, 2, 0]}
			],
			meshes: [{primitives: [{attributes: {POSITION: 0}, targets: [{POSITION: 1}]}], weights: [0.5], extras: {targetNames: ["lift"]}}],
			nodes: [{mesh: 0, name: "tri"}],
			scenes: [{nodes: [0]}]
		};
		final model = hxd.fmt.gltf.GltfModel.fromBytes("m.gltf", Bytes.ofString(haxe.Json.stringify(json)));
		inline function highest(o:h3d.scene.Object):Float {
			final m = hxd.fmt.gltf.GltfModel.morphOf(o.getObjectByName("tri"));
			final bytes = m.vertexBytes();
			final stride = Std.int(bytes.length / 3);
			var top = -1.0;
			for (v in 0...3)
				top = Math.max(top, bytes.getFloat(v * stride + 8)); // Heaps' z is glTF's y
			return top;
		}
		final a = model.makeObject(), c = model.makeObject();
		final morph = hxd.fmt.gltf.GltfModel.morphOf(a.getObjectByName("tri"));
		Assert.notNull(morph);
		Assert.equals(0, morph.targetIndex("lift"));
		Assert.floatEquals(1, highest(a));
		morph.setWeight(0, 1);
		Assert.floatEquals(2, highest(a));
		Assert.floatEquals(1, highest(c));
	}

	function testStrideAndSparse() {
		// Two VEC2 floats interleaved with 4 bytes between them (stride 12), then a sparse change.
		final b = Bytes.alloc(36);
		b.setFloat(0, 1);
		b.setFloat(4, 2);
		b.setFloat(12, 3);
		b.setFloat(16, 4);
		b.setUInt16(24, 1); // sparse index: element 1
		b.setFloat(28, 9);
		b.setFloat(32, 8);
		final g = gltfWith({
			bufferViews: ([
				{buffer: 0, byteLength: 24, byteStride: 12},
				{buffer: 0, byteOffset: 24, byteLength: 2},
				{buffer: 0, byteOffset: 28, byteLength: 8}
			] : Array<Dynamic>),
			accessors: ([
				{bufferView: 0, componentType: 5126, count: 2, type: "VEC2"},
				{
					bufferView: 0, componentType: 5126, count: 2, type: "VEC2",
					sparse: {count: 1, indices: {bufferView: 1, componentType: 5123}, values: {bufferView: 2}}
				},
				{componentType: 5126, count: 2, type: "VEC2", sparse: {count: 1, indices: {bufferView: 1, componentType: 5123}, values: {bufferView: 2}}}
			] : Array<Dynamic>)
		}, b);
		Assert.same([1., 2, 3, 4], Accessors.floats(g, 0));
		Assert.same([1., 2, 9, 8], Accessors.floats(g, 1));
		// No buffer view: zeros, the sparse values over them.
		Assert.same([0., 0, 9, 8], Accessors.floats(g, 2));
	}

	function testMat3Padding() {
		// MAT3 of unsigned bytes: each column of 3 bytes is padded to 4.
		final b = Bytes.alloc(12);
		for (c in 0...3)
			for (r in 0...3)
				b.set(c * 4 + r, c * 3 + r + 1);
		final g = gltfWith({
			bufferViews: [{buffer: 0, byteLength: 12}],
			accessors: [{bufferView: 0, componentType: 5121, count: 1, type: "MAT3"}]
		}, b);
		Assert.same([1., 2, 3, 4, 5, 6, 7, 8, 9], Accessors.floats(g, 0));
	}

	function testOutOfRange() {
		final g = gltfWith({
			bufferViews: [{buffer: 0, byteLength: 4}],
			accessors: [{bufferView: 0, componentType: 5126, count: 2, type: "SCALAR"}]
		}, Bytes.alloc(4));
		Assert.raises(() -> Accessors.floats(g, 0), GltfError);
	}

	function testDecompose() {
		final q = [0.2, -0.4, 0.1, 0.8];
		final l = Math.sqrt(0.04 + 0.16 + 0.01 + 0.64);
		final qn = [for (v in q) v / l];
		final m = Mat.fromTRS([1, 2, 3], qn, [2, 3, 4]);
		final d = m.decompose();
		Assert.same([1., 2, 3], d.t);
		for (k in 0...4)
			Assert.floatEquals(qn[k], d.r[k], 1e-9);
		for (k in 0...3)
			Assert.floatEquals([2., 3, 4][k], d.s[k], 1e-9);
		// Mirrored: the mirror lands on x.
		final mm = Mat.fromTRS([0, 0, 0], [0, 0, 0, 1], [-1, 1, 1]).decompose();
		Assert.floatEquals(-1, mm.s[0]);
	}

	function testInverse() {
		final m = Mat.fromTRS([1, -2, 3], [0, 0.6, 0, 0.8], [2, 2, 0.5]);
		final i = Mat.mul(m, m.inverse());
		for (k in 0...16)
			Assert.floatEquals([1., 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1][k], i[k], 1e-9);
	}

	/**
		A glTF transform turned into an HMD position, rebuilt by Heaps (`Position.toMatrix`, row
		vectors), moves a point where the glTF matrix moves it, the point in Heaps' axes.
	**/
	function testHeapsPosition() {
		final m = Mat.fromTRS([0.5, 1, -2], [0.1, 0.7, -0.1, 0.7], [1, 2, 3]);
		final p = m.toHeapsSpace().toPosition();
		final hm = p.toMatrix();
		final want = m.point(0.3, -0.2, 0.9);
		final pt = new h3d.col.Point(Mat.hx(0.3, -0.2, 0.9), Mat.hy(0.3, -0.2, 0.9), Mat.hz(0.3, -0.2, 0.9));
		pt.transform(hm);
		Assert.floatEquals(Mat.hx(want[0], want[1], want[2]), pt.x, 1e-5);
		Assert.floatEquals(Mat.hy(want[0], want[1], want[2]), pt.y, 1e-5);
		Assert.floatEquals(Mat.hz(want[0], want[1], want[2]), pt.z, 1e-5);
	}

	/** The axes: glTF's up is Heaps' up, its front Heaps' +X, and the space is mirrored once. **/
	function testAxes() {
		Assert.same([0., 0, 1], [Mat.hx(0, 1, 0), Mat.hy(0, 1, 0), Mat.hz(0, 1, 0)]);
		Assert.same([1., 0, 0], [Mat.hx(0, 0, 1), Mat.hy(0, 0, 1), Mat.hz(0, 0, 1)]);
		final a = Mat.identity().toHeapsSpace();
		for (k in 0...16)
			Assert.floatEquals(Mat.identity()[k], a[k]);
	}
}
