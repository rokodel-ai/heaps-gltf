/**
	glTF to HMD from the command line.

	  hl build/gltf2hmd.hl <in.glb|in.gltf> [out.hmd] [--sampling 30] [--dump]
	  hl build/gltf2hmd.hl <in.hmd>     prints what an HMD holds (this tool's, or Heaps' FBX import)

	Without `out.hmd` it writes beside the input. `--dump` prints what the HMD holds. Exits 1 with
	the reason when the file cannot be converted.
**/
class Gltf2Hmd {
	static function main() {
		final args = Sys.args();
		var input:String = null;
		var output:String = null;
		var sampling:Null<Float> = null;
		var dump = false;
		var i = 0;
		while (i < args.length) {
			final a = args[i++];
			switch a {
				case "--sampling":
					sampling = Std.parseFloat(args[i++]);
				case "--dump":
					dump = true;
				default:
					if (input == null) input = a else output = a;
			}
		}
		if (input == null) {
			Sys.println("Usage: gltf2hmd <in.glb|in.gltf> [out.hmd] [--sampling 30] [--dump]\n       gltf2hmd <in.hmd>");
			Sys.exit(1);
		}
		if (StringTools.endsWith(input.toLowerCase(), ".hmd")) {
			// An HMD already (this tool's, or Heaps' FBX import): only what it holds.
			final bytes = sys.io.File.getBytes(input);
			Sys.println(describe(new hxd.fmt.hmd.Reader(new haxe.io.BytesInput(bytes)).readHeader()));
			return;
		}
		if (output == null) {
			final dot = input.lastIndexOf(".");
			output = (dot > 0 ? input.substr(0, dot) : input) + ".hmd";
		}
		final dir = haxe.io.Path.directory(input);
		try {
			final gltf = hxd.fmt.gltf.Reader.read(sys.io.File.getBytes(input), haxe.io.Path.withoutDirectory(input), p -> {
				final path = dir == "" ? p : dir + "/" + p;
				return sys.FileSystem.exists(path) ? sys.io.File.getBytes(path) : null;
			});
			final result = hxd.fmt.gltf.ToHmd.convert(gltf, {sampling: sampling});
			for (w in result.warnings)
				Sys.println('Warning: $w');
			sys.io.File.saveBytes(output, result.toBytes());
			if (dump)
				Sys.println(describe(result.data));
		} catch (e:hxd.fmt.gltf.Reader.GltfError) {
			Sys.println(e.message);
			Sys.exit(1);
		}
	}

	public static function describe(d:hxd.fmt.hmd.Data):String {
		final b = new StringBuf();
		inline function r(v:Float)
			return Math.round(v * 1000) / 1000;
		for (i => m in d.models) {
			final p = m.position;
			b.add('model $i ${m.name} parent=${m.parent}${m.follow != null ? " follow=" + m.follow : ""} geom=${m.geometry} pos=(${r(p.x)},${r(p.y)},${r(p.z)}) q=(${r(p.qx)},${r(p.qy)},${r(p.qz)}) s=(${r(p.sx)},${r(p.sy)},${r(p.sz)})\n');
			if (m.skin != null)
				for (j in m.skin.joints)
					b.add('  joint ${j.name} parent=${j.parent} bind=${j.bind}\n');
		}
		for (i => g in d.geometries)
			b.add('geometry $i vertices=${g.vertexCount} indexCounts=${g.indexCounts} bounds=${g.bounds} format=${[for (x in g.vertexFormat.getInputs()) x.name].join(",")}\n');
		for (m in d.materials)
			b.add('material ${m.name} texture=${m.diffuseTexture} blend=${m.blendMode}\n');
		for (a in d.animations)
			b.add('animation ${a.name} frames=${a.frames} sampling=${a.sampling} objects=${a.objects.length}\n');
		return b.toString();
	}
}
