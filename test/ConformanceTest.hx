import hxd.fmt.gltf.GltfModel;
import hxd.fmt.gltf.Reader;
import utest.Assert;

/**
	Every Khronos test file converted and loaded into Heaps, its triangles compared with the
	oracle's: at rest, and for an animated file at a few frames of each animation. A file a reader
	must refuse (the Asset Generator's negative set, and the positives it marks not loadable) must
	be refused with a `GltfError`, never a crash. Writes test/out/conformance.md, a row a file.
**/
class ConformanceTest extends utest.Test {
	static final rows:Array<String> = [];
	/** A line a file as it goes (env HEAPS_GLTF_VERBOSE=1). **/
	static final verbose = Sys.getEnv("HEAPS_GLTF_VERBOSE") == "1";

	@:timeout(1200000)
	function testGenerator() {
		if (!Samples.fetched()) {
			Assert.warn("The Khronos files are not fetched: run node tools/fetch.mjs");
			return;
		}
		final failures = [];
		for (m in Samples.generator(true))
			check(m.path, m.loadable, failures);
		Assert.isTrue(failures.length == 0, failures.join("\n"));
	}

	@:timeout(1200000)
	function testGeneratorNegative() {
		if (!Samples.fetched())
			return;
		final failures = [];
		for (m in Samples.generator(false))
			check(m.path, false, failures, true);
		Assert.isTrue(failures.length == 0, failures.join("\n"));
	}

	@:timeout(1200000)
	function testSamples() {
		if (!Samples.fetched())
			return;
		final failures = [];
		for (path in Samples.samples())
			check(path, true, failures);
		Assert.isTrue(failures.length == 0, failures.join("\n"));
	}

	@:timeout(1200000)
	function testAssets() {
		final failures = [];
		for (path in ["test/assets/kenney-mini-characters/character-male-a.glb"])
			check(path, true, failures);
		Assert.isTrue(failures.length == 0, failures.join("\n"));
	}

	/** The skinned files again, drawn in parts of at most 12 joints (a web build's split, made small). **/
	@:timeout(1200000)
	function testSplitSkins() {
		if (!Samples.fetched())
			return;
		final failures = [];
		var split = 0;
		for (path in Samples.samples())
			if (path.indexOf("/glTF/") >= 0 && SKINNED.indexOf(path.split("/").slice(-3)[0]) >= 0)
				split += check(path, true, failures, false, {maxBones: 12});
		Assert.isTrue(failures.length == 0, failures.join("\n"));
		Assert.isTrue(split >= 4, 'only $split files were split');
	}

	/**
		The oracle reads a meshopt file through the same decoder: here the decoded BrainStem is held
		against the plain one instead (the compressed file is quantized: a looser tolerance).
	**/
	@:timeout(600000)
	function testMeshoptAgainstPlain() {
		if (!Samples.fetched())
			return;
		final dir = Samples.SAMPLES + "/BrainStem/";
		final plain = Samples.open(dir + "glTF/BrainStem.gltf");
		final want = new Oracle(Reader.read(plain.bytes, plain.name, plain.resolve)).triangles();
		for (variant in ["glTF-Meshopt", "glTF-Meshopt-EXT"]) {
			final f = Samples.open(dir + variant + "/BrainStem.gltf");
			final got = HeapsSide.triangles(GltfModel.fromBytes(f.name, f.bytes, f.resolve).makeObject());
			final tol = tolerance(want) * 20;
			final r = HeapsSide.compare(want, got, tol);
			Assert.isTrue(r.missing == 0 && r.extra == 0, '$variant: ${r.missing} of ${want.length} missing, ${r.extra} extra (tolerance $tol, worst ${r.worst}); ${r.example}');
		}
	}

	static final SKINNED = ["Fox", "CesiumMan", "BrainStem", "RiggedFigure", "RiggedSimple", "SimpleSkin", "RecursiveSkeletons"];

	function teardownClass() {
		writeReport();
	}

	/**
		`negativeMayLoad`: the negative set's no-position files are only warned about by the
		validator; a reader may load them (it draws nothing of the primitive).
	**/
	static function check(path:String, loadable:Bool, failures:Array<String>, negative = false, ?options:hxd.fmt.gltf.ToHmd.ToHmdOptions):Int {
		final short = path.split("/").slice(-2).join("/") + (options != null && options.maxBones != null ? ' (maxBones ${options.maxBones})' : "");
		final started = haxe.Timer.stamp();
		if (verbose)
			Sys.println(short + " ...");
		final f = Samples.open(path);
		var model:GltfModel = null;
		try {
			model = GltfModel.fromBytes(f.name, f.bytes, f.resolve, options);
		} catch (e:GltfError) {
			final needs = unsupportedRequired(f.bytes, f.name, f.resolve);
			if (loadable && needs != null) {
				// glTF: a reader must refuse a file needing an extension it does not read.
				row(short, "refused, as it should be", 'needs $needs, not supported');
			} else if (loadable) {
				failures.push('$short: refused: ${e.message}');
				row(short, "refused, should load", e.message);
			} else
				row(short, "refused, as it should be", e.message);
			return 0;
		} catch (e:haxe.Exception) {
			failures.push('$short: crashed: ${e.message}\n${e.stack}');
			row(short, "crashed", e.message);
			return 0;
		}
		if (!loadable && !(negative && path.indexOf("Mesh_NoPosition") >= 0)) {
			failures.push('$short: loaded, but a reader must refuse it');
			row(short, "loaded, should be refused", "");
			return 0;
		}

		final oracle = new Oracle(Reader.read(f.bytes, f.name, f.resolve));
		final obj = model.makeObject();
		final notes = [];
		var ok = true;

		// At rest: before any animation runs.
		final want = oracle.triangles();
		final tol = tolerance(want);
		final got = HeapsSide.triangles(obj);
		final r = HeapsSide.compare(want, got, tol);
		if (r.missing > 0 || r.extra > 0) {
			ok = false;
			failures.push('$short: at rest, ${r.missing} of ${want.length} triangles missing, ${r.extra} of ${got.length} extra (tolerance $tol); ${r.example}');
		}
		notes.push('${want.length} triangles');

		// Each animation at its first, middle and last frame.
		final anims = oracle.gltf.root.animations;
		if (anims != null) {
			final hmdNames = model.animationNames();
			final seen = new Map<String, Bool>();
			for (ai => a in anims) {
				var n = a.name == null || a.name == "" ? "animation" + ai : ascii(a.name);
				final base = n;
				var k = 2;
				while (seen.exists(n))
					n = base + "_" + k++;
				seen.set(n, true);
				if (hmdNames.indexOf(n) < 0) {
					ok = false;
					failures.push('$short: animation $n is not in the converted model');
					continue;
				}
				final anim = model.loadAnimation(n);
				final inst = obj.playAnimation(anim);
				final frames = anim.frameCount;
				final dur = oracle.duration(ai);
				final picks = frames <= 1 ? [0] : [0, Std.int(frames / 2), frames - 1];
				for (fr in picks) {
					inst.setFrame(fr);
					inst.sync();
					final t = Math.min(fr / anim.sampling, dur);
					final w = oracle.triangles(ai, t);
					final g = HeapsSide.triangles(obj);
					final rr = HeapsSide.compare(w, g, tolerance(w));
					if (rr.missing > 0 || rr.extra > 0) {
						ok = false;
						failures.push('$short: animation $n frame $fr (t=$t): ${rr.missing} of ${w.length} triangles missing, ${rr.extra} extra; ${rr.example}');
						break;
					}
				}
				obj.stopAnimation();
			}
			notes.push('${anims.length} animations');
		}
		// Skins drawn in parts (maxBones).
		var draws = 0;
		for (m in model.library.header.models)
			if (m.skin != null && m.skin.split != null)
				draws += m.skin.split.length;
		if (draws > 0)
			notes.push('skins drawn in $draws parts');
		row(short, ok ? "matches" : "differs", notes.concat(model.warnings).join("; "));
		if (verbose)
			Sys.println(short + ": " + Math.round((haxe.Timer.stamp() - started) * 1000) + " ms");
		return draws > 0 ? 1 : 0;
	}

	static function unsupportedRequired(bytes, name, resolve):Null<String> {
		final req = try Reader.read(bytes, name, resolve).root.extensionsRequired catch (_) null;
		if (req != null)
			for (e in req)
				if (hxd.fmt.gltf.ToHmd.SUPPORTED_REQUIRED.indexOf(e) < 0)
					return e;
		return null;
	}

	static function ascii(s:String):String {
		final b = new StringBuf();
		for (i in 0...s.length) {
			final c = StringTools.fastCodeAt(s, i);
			b.addChar(c >= 0x20 && c < 0x7F ? c : "_".code);
		}
		return b.toString();
	}

	/**
		Float32 storage and a quaternion's w rebuilt from x, y, z: a thousandth of the model's size,
		and never under what float32 holds of its coordinates (a model far from the origin).
	**/
	static function tolerance(tris:Array<Array<Float>>):Float {
		var lo = [1e30, 1e30, 1e30], hi = [-1e30, -1e30, -1e30];
		for (t in tris)
			for (k in 0...3)
				for (c in 0...3) {
					lo[c] = Math.min(lo[c], t[k * 3 + c]);
					hi[c] = Math.max(hi[c], t[k * 3 + c]);
				}
		var size = 0.0, far = 0.0;
		for (c in 0...3) {
			size = Math.max(size, hi[c] - lo[c]);
			far = Math.max(far, Math.max(Math.abs(lo[c]), Math.abs(hi[c])));
		}
		return Math.max(Math.max(size * 1e-3, far * 1e-5), 1e-9);
	}

	static function row(file:String, result:String, notes:String) {
		rows.push('| $file | $result | ${StringTools.replace(notes, "|", "/")} |');
	}

	static function writeReport() {
		sys.FileSystem.createDirectory("test/out");
		sys.io.File.saveContent("test/out/conformance.md", "| File | Result | Notes |\n|---|---|---|\n" + rows.join("\n") + "\n");
	}
}
