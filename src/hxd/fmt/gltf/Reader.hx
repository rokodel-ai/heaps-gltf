package hxd.fmt.gltf;

import haxe.io.Bytes;
import hxd.fmt.gltf.Data;

/** What went wrong with a glTF file, in words a person can act on. **/
class GltfError extends haxe.Exception {
	public function new(message:String) {
		super(message);
	}
}

/**
	A glTF file read: its JSON and its buffers' bytes. Images are not read here, only found when
	asked for (`imageBytes`), since a converter that keeps texture paths never needs them.
**/
class Gltf {
	/** The file's name, for messages. **/
	public var name(default, null):String;

	public var root(default, null):Root;

	/** Each of `root.buffers`, read. **/
	public var buffers(default, null):Array<Bytes>;

	final resolve:Null<String->Null<Bytes>>;

	public function new(name, root, buffers, resolve) {
		this.name = name;
		this.root = root;
		this.buffers = buffers;
		this.resolve = resolve;
	}

	/**
		The bytes of image `index`: from its buffer view, its `data:` URI, or the file its URI names
		(read through the reader's `resolve`). Null when it is a file and there is no `resolve`.
	**/
	public function imageBytes(index:Int):Null<Bytes> {
		final img = root.images[index];
		if (img.bufferView != null)
			return viewBytes(img.bufferView);
		if (img.uri == null)
			throw new GltfError('$name: image $index has neither a buffer view nor a URI.');
		final data = Reader.dataUri(img.uri);
		if (data != null)
			return data;
		if (resolve == null)
			return null;
		final b = resolve(Reader.uriPath(img.uri));
		if (b == null)
			throw new GltfError('$name: image $index is the file ${Reader.uriPath(img.uri)}, which was not found.');
		return b;
	}

	/** Buffer `index`'s bytes. **/
	public function buffer(index:Int):Bytes {
		if (index < 0 || index >= buffers.length)
			throw new GltfError('$name: buffer $index does not exist.');
		final b = buffers[index];
		if (b == null)
			throw new GltfError('$name: buffer $index is a meshopt fallback with no data, and a buffer view reads it without decompressing.');
		return b;
	}

	/** The bytes of buffer view `index`, copied. **/
	public function viewBytes(index:Int):Bytes {
		final v = root.bufferViews[index];
		final b = buffer(v.buffer);
		final offset = v.byteOffset == null ? 0 : v.byteOffset;
		if (offset + v.byteLength > b.length)
			throw new GltfError('$name: buffer view $index reaches past the end of buffer ${v.buffer}.');
		return b.sub(offset, v.byteLength);
	}
}

/**
	Reads a `.gltf` (JSON, its buffers in other files or in `data:` URIs) or a `.glb` (one binary
	file). `resolve` gives the bytes of a file named relative to the glTF file (a buffer's `.bin`,
	an image), or null when there is no such file.

	```haxe
	var gltf = Reader.read(sys.io.File.getBytes("Box.gltf"), "Box.gltf",
		p -> sys.FileSystem.exists(p) ? sys.io.File.getBytes(p) : null);
	```
**/
class Reader {
	static inline final GLB_MAGIC = 0x46546C67; // "glTF"
	static inline final CHUNK_JSON = 0x4E4F534A;
	static inline final CHUNK_BIN = 0x004E4942;

	public static function isGlb(bytes:Bytes):Bool {
		return bytes.length >= 12 && bytes.getInt32(0) == GLB_MAGIC;
	}

	public static function read(bytes:Bytes, name:String, ?resolve:String->Null<Bytes>):Gltf {
		var json:String;
		var bin:Null<Bytes> = null;
		if (isGlb(bytes)) {
			final version = bytes.getInt32(4);
			if (version != 2)
				throw new GltfError('$name: a GLB file of version $version; only version 2 can be read.');
			final length = bytes.getInt32(8);
			if (length > bytes.length)
				throw new GltfError('$name: the file is cut short (it says ${length} bytes, it has ${bytes.length}).');
			var pos = 12;
			json = null;
			while (pos + 8 <= length) {
				final chunkLength = bytes.getInt32(pos);
				final chunkType = bytes.getInt32(pos + 4);
				pos += 8;
				if (chunkLength < 0 || pos + chunkLength > length)
					throw new GltfError('$name: a chunk reaches past the end of the file.');
				if (chunkType == CHUNK_JSON && json == null)
					json = bytes.getString(pos, chunkLength, UTF8);
				else if (chunkType == CHUNK_BIN && bin == null)
					bin = bytes.sub(pos, chunkLength);
				pos += chunkLength;
			}
			if (json == null)
				throw new GltfError('$name: a GLB file with no JSON chunk.');
		} else {
			json = bytes.getString(0, bytes.length, UTF8);
			// A byte order mark is not allowed, but some exporters write one.
			if (StringTools.startsWith(json, "\u{FEFF}"))
				json = json.substr(1);
		}

		var root:Root;
		try {
			root = haxe.Json.parse(json);
		} catch (e:Dynamic) {
			throw new GltfError('$name: the JSON could not be read ($e).');
		}
		if (root == null || root.asset == null || root.asset.version == null)
			throw new GltfError('$name: not a glTF file (it has no asset version).');
		final major = Std.parseInt(root.asset.version.split(".")[0]);
		if (major != 2)
			throw new GltfError('$name: glTF version ${root.asset.version}; only version 2 can be read.');
		if (root.asset.minVersion != null) {
			final mv = root.asset.minVersion.split(".");
			if (Std.parseInt(mv[0]) != 2 || (mv.length > 1 && Std.parseInt(mv[1]) > 0))
				throw new GltfError('$name: it needs a reader of glTF ${root.asset.minVersion} or later; this one reads 2.0.');
		}

		final buffers = [];
		if (root.buffers != null)
			for (i => b in root.buffers) {
				var data:Null<Bytes>;
				if (b.uri == null && i == 0 && bin != null) {
					data = bin;
				} else if (b.uri == null && isFallback(b)) {
					// Only a size for data compressed elsewhere (meshopt): the views over it are
					// decompressed from their compressed buffer instead (decompress).
					buffers.push(null);
					continue;
				} else if (b.uri == null) {
					if (i != 0 || bin == null)
						throw new GltfError('$name: buffer $i has no URI and the file has no binary chunk for it.');
					data = bin;
				} else {
					data = dataUri(b.uri);
					if (data == null) {
						if (resolve == null)
							throw new GltfError('$name: buffer $i is the file ${uriPath(b.uri)}, and no way to read other files was given.');
						data = resolve(uriPath(b.uri));
						if (data == null)
							throw new GltfError('$name: buffer $i is the file ${uriPath(b.uri)}, which was not found.');
					}
				}
				if (data.length < b.byteLength)
					throw new GltfError('$name: buffer $i has ${data.length} bytes; the file says ${b.byteLength}.');
				buffers.push(data);
			}

		decompress(name, root, buffers);
		return new Gltf(name, root, buffers, resolve);
	}

	/**
		Buffer views compressed with meshopt (`EXT_meshopt_compression`, `KHR_meshopt_compression`):
		each decoded into a buffer of its own, the view then pointing at it, so nothing after the
		reader knows they were compressed.
	**/
	static function decompress(name:String, root:Root, buffers:Array<Null<Bytes>>) {
		if (root.bufferViews == null)
			return;
		for (i => v in root.bufferViews) {
			final ext:Dynamic = v.extensions;
			if (ext == null)
				continue;
			var m:Dynamic = Reflect.field(ext, "KHR_meshopt_compression");
			if (m == null)
				m = Reflect.field(ext, "EXT_meshopt_compression");
			if (m == null)
				continue;
			final bi:Null<Int> = m.buffer;
			if (bi == null || bi < 0 || bi >= buffers.length || buffers[bi] == null)
				throw new GltfError('$name: buffer view $i is compressed in buffer ${m.buffer}, which does not exist or has no data.');
			final count:Int = m.count, stride:Int = m.byteStride;
			if (count * stride != v.byteLength)
				throw new GltfError('$name: buffer view $i holds ${v.byteLength} bytes, but its compressed data gives $count of $stride.');
			final offset:Int = m.byteOffset == null ? 0 : m.byteOffset;
			final data = try {
				Meshopt.decode(buffers[bi], offset, m.byteLength, count, stride, m.mode, m.filter);
			} catch (e:GltfError) {
				throw new GltfError('$name: buffer view $i: ${e.message}');
			}
			v.buffer = buffers.length;
			v.byteOffset = 0;
			buffers.push(data);
		}
	}

	static function isFallback(b:Buffer):Bool {
		final ext:Dynamic = b.extensions;
		if (ext == null)
			return false;
		for (e in ["EXT_meshopt_compression", "KHR_meshopt_compression"]) {
			final m:Dynamic = Reflect.field(ext, e);
			if (m != null && Reflect.field(m, "fallback") == true)
				return true;
		}
		return false;
	}

	/** The bytes of a `data:` URI with base64 data, or null for any other URI. **/
	public static function dataUri(uri:String):Null<Bytes> {
		if (!StringTools.startsWith(uri, "data:"))
			return null;
		final comma = uri.indexOf(",");
		if (comma < 0)
			throw new GltfError('A data URI with no data: ${uri.substr(0, 40)}');
		final head = uri.substring(5, comma);
		final body = uri.substr(comma + 1);
		if (StringTools.endsWith(head, ";base64"))
			return haxe.crypto.Base64.decode(body);
		return Bytes.ofString(StringTools.urlDecode(body));
	}

	/** A relative URI as a file path: `%20` and the like decoded. **/
	public static function uriPath(uri:String):String {
		return StringTools.urlDecode(uri);
	}
}
