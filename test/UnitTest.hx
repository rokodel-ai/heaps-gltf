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
			Assert.isTrue(e.message.indexOf("EXT_meshopt_compression") >= 0, e.message);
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
