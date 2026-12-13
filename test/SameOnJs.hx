import haxe.io.Bytes;

/**
	The converter on two targets: built for HashLink and for JavaScript (node), each converts the
	files listed in `list` into `outDir` (`<n>.hmd`, or `<n>.txt` with the refusal), and
	`node tools/run.mjs js` holds the two folders against each other, byte for byte. Integer
	overflow, `>>>`, float rounding and field order differ between targets; this is where it shows.

	  hl build/same.hl <list> <outDir>
	  node build/same.js <list> <outDir>
**/
class SameOnJs {
	static function main() {
		final args = #if js js.Syntax.code("process.argv.slice(2)") #else Sys.args() #end;
		final files = read(args[0]).toString().split("\n").map(StringTools.trim).filter(l -> l != "");
		final outDir = args[1];
		for (n => path in files) {
			final slash = path.lastIndexOf("/");
			final dir = slash < 0 ? "" : path.substr(0, slash + 1);
			try {
				final gltf = hxd.fmt.gltf.Reader.read(read(path), path.substr(slash + 1), p -> exists(dir + p) ? read(dir + p) : null);
				final result = hxd.fmt.gltf.ToHmd.convert(gltf);
				write('$outDir/$n.hmd', result.toBytes());
			} catch (e:hxd.fmt.gltf.Reader.GltfError) {
				write('$outDir/$n.txt', Bytes.ofString(e.message));
			}
		}
		// Heaps' main loop would keep node running.
		#if js js.Syntax.code("process.exit(0)"); #end
	}

	#if js
	static final fs:Dynamic = js.Syntax.code("require('fs')");

	static function read(path:String):Bytes {
		final b:Dynamic = fs.readFileSync(path);
		return Bytes.ofData(js.Syntax.code("{0}.buffer.slice({0}.byteOffset, {0}.byteOffset + {0}.byteLength)", b));
	}

	static function exists(path:String):Bool
		return fs.existsSync(path);

	static function write(path:String, b:Bytes)
		fs.writeFileSync(path, js.Syntax.code("new Uint8Array({0}, 0, {1})", b.getData(), b.length));
	#else
	static function read(path:String):Bytes
		return sys.io.File.getBytes(path);

	static function exists(path:String):Bool
		return sys.FileSystem.exists(path);

	static function write(path:String, b:Bytes)
		sys.io.File.saveBytes(path, b);
	#end
}
