package hxd.fmt.gltf;

import haxe.io.Bytes;
import hxd.fmt.gltf.Data;
import hxd.fmt.gltf.Reader;

/**
	An accessor's values, read: every component type, normalized integers turned into fractions as
	the specification says, a buffer view's stride, sparse values put over the base ones, and an
	accessor with no buffer view read as zeros (with its sparse values over them).

	```haxe
	var positions = Accessors.floats(gltf, prim.attributes.get("POSITION")); // x, y, z, x, y, z…
	var indices = Accessors.ints(gltf, prim.indices);
	```
**/
class Accessors {
	public static function components(type:String):Int {
		return switch type {
			case "SCALAR": 1;
			case "VEC2": 2;
			case "VEC3": 3;
			case "VEC4", "MAT2": 4;
			case "MAT3": 9;
			case "MAT4": 16;
			default: throw new GltfError('An accessor of type $type, which glTF does not have.');
		}
	}

	static function componentSize(componentType:Int):Int {
		return switch componentType {
			case 5120, 5121: 1;
			case 5122, 5123: 2;
			case 5125, 5126: 4;
			default: throw new GltfError('An accessor of component type $componentType, which glTF does not have.');
		}
	}

	/** The values as numbers, normalized integers as fractions. **/
	public static function floats(gltf:Gltf, index:Int):Array<Float> {
		return read(gltf, index, true);
	}

	/** The values as integers (indices, joints): a float accessor here is refused. **/
	public static function ints(gltf:Gltf, index:Int):Array<Int> {
		final a = accessor(gltf, index);
		if (a.componentType == 5126)
			throw new GltfError('${gltf.name}: accessor $index holds floats where whole numbers are needed.');
		// An unsigned int above 2^31 comes back as the negative Int of the same bits.
		return [for (v in read(gltf, index, false)) v > 2147483647.0 ? Std.int(v - 4294967296.0) : Std.int(v)];
	}

	public static function accessor(gltf:Gltf, index:Int):Accessor {
		final list = gltf.root.accessors;
		if (list == null || index < 0 || index >= list.length)
			throw new GltfError('${gltf.name}: accessor $index does not exist.');
		return list[index];
	}

	static function read(gltf:Gltf, index:Int, normalize:Bool):Array<Float> {
		final a = accessor(gltf, index);
		final n = components(a.type);
		final out = new Array<Float>();
		out.resize(a.count * n);
		final norm = normalize && a.normalized == true;
		if (a.bufferView == null) {
			for (i in 0...out.length)
				out[i] = 0;
		} else {
			// Matrices of 1- and 2-byte components pad each column to 4 bytes.
			final csize = componentSize(a.componentType);
			final cols = switch a.type {
				case "MAT2": 2;
				case "MAT3": 3;
				case "MAT4": 4;
				default: 1;
			}
			final rows = Std.int(n / cols);
			final colBytes = cols > 1 ? align4(rows * csize) : n * csize;
			final elementSize = colBytes * cols;
			final view = view(gltf, a.bufferView);
			final stride = view.stride == 0 ? elementSize : view.stride;
			final start = view.offset + (a.byteOffset == null ? 0 : a.byteOffset);
			if (a.count > 0 && start + stride * (a.count - 1) + elementSize > view.end)
				throw new GltfError('${gltf.name}: accessor $index reaches past the end of its buffer view.');
			var w = 0;
			for (i in 0...a.count) {
				final base = start + i * stride;
				for (c in 0...cols)
					for (r in 0...rows)
						out[w++] = value(view.bytes, base + c * colBytes + r * csize, a.componentType, norm);
			}
		}
		if (a.sparse != null) {
			final s = a.sparse;
			final iview = view(gltf, s.indices.bufferView);
			final ioffset = iview.offset + (s.indices.byteOffset == null ? 0 : s.indices.byteOffset);
			final isize = componentSize(s.indices.componentType);
			final vview = view(gltf, s.values.bufferView);
			final voffset = vview.offset + (s.values.byteOffset == null ? 0 : s.values.byteOffset);
			final vsize = componentSize(a.componentType);
			for (k in 0...s.count) {
				final at = Std.int(value(iview.bytes, ioffset + k * isize, s.indices.componentType, false));
				if (at < 0 || at >= a.count)
					throw new GltfError('${gltf.name}: accessor $index has a sparse value for element $at, past its ${a.count}.');
				for (c in 0...n)
					out[at * n + c] = value(vview.bytes, voffset + (k * n + c) * vsize, a.componentType, norm);
			}
		}
		return out;
	}

	static inline function align4(v:Int):Int {
		return (v + 3) & ~3;
	}

	static function view(gltf:Gltf, index:Int) {
		final views = gltf.root.bufferViews;
		if (views == null || index < 0 || index >= views.length)
			throw new GltfError('${gltf.name}: buffer view $index does not exist.');
		final v = views[index];
		if (v.buffer < 0 || v.buffer >= gltf.buffers.length)
			throw new GltfError('${gltf.name}: buffer view $index is of buffer ${v.buffer}, which does not exist.');
		final bytes = gltf.buffer(v.buffer);
		final offset = v.byteOffset == null ? 0 : v.byteOffset;
		if (offset + v.byteLength > bytes.length)
			throw new GltfError('${gltf.name}: buffer view $index reaches past the end of buffer ${v.buffer}.');
		return {
			bytes: bytes,
			offset: offset,
			end: offset + v.byteLength,
			stride: v.byteStride == null ? 0 : v.byteStride
		};
	}

	static function value(b:Bytes, pos:Int, componentType:Int, norm:Bool):Float {
		return switch componentType {
			case 5120:
				var v = b.get(pos);
				if (v > 127) v -= 256;
				norm ? Math.max(v / 127.0, -1.0) : v;
			case 5121:
				final v = b.get(pos);
				norm ? v / 255.0 : v;
			case 5122:
				var v = b.getUInt16(pos);
				if (v > 32767) v -= 65536;
				norm ? Math.max(v / 32767.0, -1.0) : v;
			case 5123:
				final v = b.getUInt16(pos);
				norm ? v / 65535.0 : v;
			case 5125:
				// Unsigned: an Int above 2^31 reads negative, made whole again here.
				final v:Float = b.getInt32(pos);
				v < 0 ? v + 4294967296.0 : v;
			case 5126:
				b.getFloat(pos);
			default:
				throw new GltfError('An accessor of component type $componentType, which glTF does not have.');
		}
	}
}
