package hxd.fmt.gltf;

import haxe.io.Bytes;
import hxd.fmt.gltf.Reader;

/**
	The meshopt codecs (`EXT_meshopt_compression`, `KHR_meshopt_compression`): a buffer view's
	compressed bytes to the bytes it holds. Written from the KHR extension's specification
	(Appendix A, bitstreams; Appendix B, filters); version 0 of the attribute stream is the EXT one.
**/
class Meshopt {
	/**
		Decodes `length` bytes of `src` from `pos` into `count` elements of `stride` bytes.
		`mode`: ATTRIBUTES, TRIANGLES or INDICES; `filter`: NONE, OCTAHEDRAL, QUATERNION,
		EXPONENTIAL or COLOR. Throws `GltfError` on a stream that is not valid.
	**/
	public static function decode(src:Bytes, pos:Int, length:Int, count:Int, stride:Int, mode:String, ?filter:String):Bytes {
		if (pos < 0 || length < 0 || pos + length > src.length)
			fail("its compressed data reaches past the end of its buffer");
		if (count < 0 || stride <= 0)
			fail('count $count and stride $stride are not valid');
		final out = switch mode {
			case "ATTRIBUTES":
				if (stride % 4 != 0 || stride > 256)
					fail('stride $stride is not valid for attributes');
				attributes(src, pos, length, count, stride);
			case "TRIANGLES":
				if (count % 3 != 0 || (stride != 2 && stride != 4))
					fail('count $count and stride $stride are not valid for triangles');
				triangles(src, pos, length, count, stride);
			case "INDICES":
				if (stride != 2 && stride != 4)
					fail('stride $stride is not valid for indices');
				indices(src, pos, length, count, stride);
			default:
				fail('mode $mode is not known');
				null;
		}
		switch filter {
			case null, "NONE":
			case "OCTAHEDRAL" if (mode == "ATTRIBUTES" && (stride == 4 || stride == 8)):
				octahedral(out, count, stride);
			case "QUATERNION" if (mode == "ATTRIBUTES" && stride == 8):
				quaternion(out, count);
			case "EXPONENTIAL" if (mode == "ATTRIBUTES"):
				exponential(out, count * stride >> 2);
			case "COLOR" if (mode == "ATTRIBUTES" && (stride == 4 || stride == 8)):
				color(out, count, stride);
			default:
				fail('filter $filter is not valid with mode $mode and stride $stride');
		}
		return out;
	}

	static function fail(why:String):Dynamic {
		throw new GltfError('meshopt: $why.');
	}

	// ---- Mode 0: attributes ----

	static final BITS_V0 = [0, 2, 4, 8];
	static final BITS_V1 = [[0, 1, 2, 4], [1, 2, 4, 8]];

	static function attributes(src:Bytes, start:Int, length:Int, count:Int, stride:Int):Bytes {
		final end = start + length;
		if (length < 1)
			fail("the attribute stream is empty");
		final version = switch src.get(start) {
			case 0xa0: 0;
			case 0xa1: 1;
			case h: fail('the attribute stream begins with 0x${StringTools.hex(h, 2)}, not 0xa0 or 0xa1');
		}
		final channels = stride >> 2;
		final tailBlock = stride + (version == 1 ? channels : 0);
		final tailSize = Std.int(Math.max(tailBlock, version == 1 ? 24 : 32));
		if (length < 1 + tailSize)
			fail("the attribute stream is too short for its tail");
		final dataEnd = end - tailSize;
		final tail = end - tailBlock;
		final last = src.sub(tail, stride);
		final modes = [for (c in 0...channels) version == 1 ? src.get(tail + stride + c) : 0];
		for (m in modes)
			if ((m & 15) > 2 || ((m & 15) < 2 && (m >> 4) != 0))
				fail('channel mode 0x${StringTools.hex(m, 2)} is not valid');

		final out = Bytes.alloc(count * stride);
		final maxBlock = Std.int(Math.min((Std.int(8192 / stride)) & ~15, 256));
		final deltas = Bytes.alloc(((maxBlock + 15) & ~15) * stride);
		var pos = start + 1;
		var done = 0;
		while (done < count) {
			final n = Std.int(Math.min(count - done, maxBlock));
			final groups = (n + 15) >> 4;
			final aligned = groups << 4;
			final control = pos;
			if (version == 1)
				pos += channels;
			for (k in 0...stride) {
				final ctrl = version == 0 ? 0 : (src.get(control + (k >> 2)) >> ((k & 3) * 2)) & 3;
				final at = k * aligned;
				if (ctrl == 3) {
					// Literal: a byte for each element of the block, no more.
					if (pos + n > dataEnd)
						fail("the attribute stream ends too early");
					deltas.blit(at, src, pos, n);
					pos += n;
				} else if (ctrl == 2) {
					deltas.fill(at, aligned, 0);
				} else {
					pos = byteGroups(src, pos, dataEnd, deltas, at, groups, version == 0 ? BITS_V0 : BITS_V1[ctrl]);
				}
			}
			for (c in 0...channels) {
				final m = modes[c] & 15, rot = modes[c] >> 4;
				final k0 = c * 4;
				for (i in 0...n) {
					final o = (done + i) * stride + k0;
					switch m {
						case 0:
							for (j in 0...4) {
								final d = deltas.get((k0 + j) * aligned + i);
								final v = (last.get(k0 + j) + ((d & 1) != 0 ? ~(d >> 1) : d >> 1)) & 0xFF;
								out.set(o + j, v);
								last.set(k0 + j, v);
							}
						case 1:
							for (j in [0, 2]) {
								final d = deltas.get((k0 + j) * aligned + i) | (deltas.get((k0 + j + 1) * aligned + i) << 8);
								final p = last.get(k0 + j) | (last.get(k0 + j + 1) << 8);
								final v = (p + ((d & 1) != 0 ? ~(d >> 1) : d >> 1)) & 0xFFFF;
								out.set(o + j, v & 0xFF);
								out.set(o + j + 1, v >> 8);
								last.set(k0 + j, v & 0xFF);
								last.set(k0 + j + 1, v >> 8);
							}
						default:
							var d = 0;
							for (j in 0...4)
								d |= deltas.get((k0 + j) * aligned + i) << (8 * j);
							// The encoder rotated the XOR left by `rot`: turned back here.
							final r = rot == 0 ? d : (d >>> rot) | (d << (32 - rot));
							final v = r ^ last.getInt32(k0);
							out.setInt32(o, v);
							last.setInt32(k0, v);
					}
				}
			}
			done += n;
		}
		if (pos != dataEnd)
			fail('${dataEnd - pos} bytes are left over before the attribute stream\'s tail');
		return out;
	}

	/** One byte position's deltas for `groups` groups of 16: header bits, then each group. **/
	static function byteGroups(src:Bytes, pos:Int, end:Int, out:Bytes, at:Int, groups:Int, bits:Array<Int>):Int {
		final header = pos;
		pos += (groups + 3) >> 2;
		if (pos > end)
			fail("the attribute stream ends too early");
		for (g in 0...groups) {
			final b = bits[(src.get(header + (g >> 2)) >> ((g & 3) * 2)) & 3];
			final o = at + (g << 4);
			switch b {
				case 0:
					out.fill(o, 16, 0);
				case 8:
					if (pos + 16 > end)
						fail("the attribute stream ends too early");
					out.blit(o, src, pos, 16);
					pos += 16;
				default:
					final packed = pos;
					var extra = pos + 2 * b;
					if (extra > end)
						fail("the attribute stream ends too early");
					final sentinel = (1 << b) - 1;
					for (i in 0...16) {
						var v = switch b {
							case 1: (src.get(packed + (i >> 3)) >> (i & 7)) & 1;
							case 2: (src.get(packed + (i >> 2)) >> (6 - 2 * (i & 3))) & 3;
							default: (src.get(packed + (i >> 1)) >> (4 - 4 * (i & 1))) & 15;
						}
						if (v == sentinel) {
							if (extra >= end)
								fail("the attribute stream ends too early");
							v = src.get(extra++);
						}
						out.set(o + i, v);
					}
					pos = extra;
			}
		}
		return pos;
	}

	// ---- Mode 1: triangles ----

	static function triangles(src:Bytes, start:Int, length:Int, count:Int, stride:Int):Bytes {
		final end = start + length;
		final tris = Std.int(count / 3);
		if (length < 1 + tris + 16)
			fail("the triangle stream is too short");
		if (src.get(start) != 0xe1)
			fail('the triangle stream begins with 0x${StringTools.hex(src.get(start), 2)}, not 0xe1');
		final codes = start + 1;
		final aux = end - 16;
		var data = codes + tris;
		final out = Bytes.alloc(count * stride);
		final edgeA = new haxe.ds.Vector<Int>(16), edgeB = new haxe.ds.Vector<Int>(16);
		final verts = new haxe.ds.Vector<Int>(16);
		var edgeHead = 0, vertHead = 0, edgeCount = 0, vertCount = 0;
		var next = 0, last = 0;

		inline function pushEdge(a:Int, b:Int) {
			edgeA[edgeHead] = a;
			edgeB[edgeHead] = b;
			edgeHead = (edgeHead + 1) & 15;
			edgeCount++;
		}
		inline function pushVert(v:Int) {
			verts[vertHead] = v;
			vertHead = (vertHead + 1) & 15;
			vertCount++;
		}
		function vert(i:Int):Int {
			if (i >= vertCount)
				fail("the triangle stream reads a vertex it has not given");
			return verts[(vertHead - 1 - i) & 15];
		}
		function byte():Int {
			if (data >= aux)
				fail("the triangle stream ends too early");
			return src.get(data++);
		}
		function index():Int {
			var v = 0, shift = 0;
			while (true) {
				final b = byte();
				v |= (b & 0x7f) << shift;
				if (b < 0x80)
					break;
				shift += 7;
				if (shift > 28)
					fail("an index in the triangle stream is too long");
			}
			last = (last + ((v & 1) != 0 ? ~(v >>> 1) : v >>> 1)) | 0;
			return last;
		}

		for (t in 0...tris) {
			final code = src.get(codes + t);
			final hi = code >> 4, lo = code & 15;
			var a:Int, b:Int, c:Int;
			if (hi < 15) {
				if (hi >= edgeCount)
					fail("the triangle stream reads an edge it has not given");
				final e = (edgeHead - 1 - hi) & 15;
				a = edgeA[e];
				b = edgeB[e];
				if (lo == 0) {
					c = next;
					next = (next + 1) | 0;
					pushVert(c);
				} else if (lo < 13) {
					c = vert(lo);
				} else if (lo < 15) {
					c = (last + (lo == 13 ? -1 : 1)) | 0;
					last = c;
					pushVert(c);
				} else {
					c = index();
					pushVert(c);
				}
				pushEdge(c, b);
				pushEdge(a, c);
			} else {
				var zw:Int;
				if (lo < 14) {
					zw = src.get(aux + lo);
					a = next;
					next = (next + 1) | 0;
				} else {
					zw = byte();
					if (zw == 0)
						next = 0;
					if (lo == 14) {
						a = next;
						next = (next + 1) | 0;
					} else
						a = index();
				}
				final z = zw >> 4, w = zw & 15;
				if (z == 0) {
					b = next;
					next = (next + 1) | 0;
				} else if (z < 15)
					b = vert(z - 1);
				else
					b = index();
				if (w == 0) {
					c = next;
					next = (next + 1) | 0;
				} else if (w < 15)
					c = vert(w - 1);
				else
					c = index();
				pushEdge(b, a);
				pushEdge(c, b);
				pushEdge(a, c);
				pushVert(a);
				if (z == 0 || z == 15)
					pushVert(b);
				if (w == 0 || w == 15)
					pushVert(c);
			}
			final o = t * 3 * stride;
			for (k => v in [a, b, c])
				if (stride == 2)
					out.setUInt16(o + k * 2, v & 0xFFFF);
				else
					out.setInt32(o + k * 4, v);
		}
		if (data != aux)
			fail('${aux - data} bytes are left over before the triangle stream\'s tail');
		return out;
	}

	// ---- Mode 2: indices ----

	static function indices(src:Bytes, start:Int, length:Int, count:Int, stride:Int):Bytes {
		final end = start + length - 4;
		if (length < 5)
			fail("the index stream is too short");
		if (src.get(start) != 0xd1)
			fail('the index stream begins with 0x${StringTools.hex(src.get(start), 2)}, not 0xd1');
		var pos = start + 1;
		final base = [0, 0];
		final out = Bytes.alloc(count * stride);
		for (i in 0...count) {
			var v = 0, shift = 0;
			while (true) {
				if (pos >= end)
					fail("the index stream ends too early");
				final b = src.get(pos++);
				v |= (b & 0x7f) << shift;
				if (b < 0x80)
					break;
				shift += 7;
				if (shift > 28)
					fail("an index in the index stream is too long");
			}
			final which = v & 1;
			base[which] = (base[which] + ((v & 2) != 0 ? ~(v >>> 2) : v >>> 2)) | 0;
			if (stride == 2)
				out.setUInt16(i * 2, base[which] & 0xFFFF);
			else
				out.setInt32(i * 4, base[which]);
		}
		if (pos != end)
			fail('${end - pos} bytes are left over before the index stream\'s tail');
		return out;
	}

	// ---- Filters ----

	/** Rounded half away from nothing. **/
	static inline function round(x:Float):Int {
		return x >= 0 ? Math.floor(x + 0.5) : -Math.floor(-x + 0.5);
	}

	static inline function s8(v:Int):Int
		return (v << 24) >> 24;

	static inline function s16(v:Int):Int
		return (v << 16) >> 16;

	static function octahedral(b:Bytes, count:Int, stride:Int) {
		final wide = stride == 8;
		final max = wide ? 32767 : 127;
		for (e in 0...count) {
			final o = e * stride;
			inline function get(i:Int):Int
				return wide ? s16(b.getUInt16(o + i * 2)) : s8(b.get(o + i));
			inline function put(i:Int, v:Int)
				if (wide) b.setUInt16(o + i * 2, v & 0xFFFF) else b.set(o + i, v & 0xFF);
			final one:Float = get(2);
			var x = get(0) / one, y = get(1) / one;
			final z = 1.0 - Math.abs(x) - Math.abs(y);
			final t = Math.min(z, 0.0);
			// x -= copysign(t, x), t being at most 0
			x -= x < 0 || (x == 0 && 1 / x < 0) ? t : -t;
			y -= y < 0 || (y == 0 && 1 / y < 0) ? t : -t;
			final len = Math.sqrt(x * x + y * y + z * z);
			put(0, round(x / len * max));
			put(1, round(y / len * max));
			put(2, round(z / len * max));
		}
	}

	static function quaternion(b:Bytes, count:Int) {
		final range = 1.0 / Math.sqrt(2.0);
		for (e in 0...count) {
			final o = e * 8;
			final i3 = s16(b.getUInt16(o + 6));
			final one:Float = i3 | 3;
			final x = s16(b.getUInt16(o)) / one * range;
			final y = s16(b.getUInt16(o + 2)) / one * range;
			final z = s16(b.getUInt16(o + 4)) / one * range;
			final w = Math.sqrt(Math.max(0.0, 1.0 - x * x - y * y - z * z));
			final maxc = i3 & 3;
			b.setUInt16(o + ((maxc + 1) % 4) * 2, round(x * 32767.0) & 0xFFFF);
			b.setUInt16(o + ((maxc + 2) % 4) * 2, round(y * 32767.0) & 0xFFFF);
			b.setUInt16(o + ((maxc + 3) % 4) * 2, round(z * 32767.0) & 0xFFFF);
			b.setUInt16(o + maxc * 2, round(w * 32767.0) & 0xFFFF);
		}
	}

	static function exponential(b:Bytes, words:Int) {
		for (i in 0...words) {
			final v = b.getInt32(i * 4);
			final e = v >> 24;
			final m = (v << 8) >> 8;
			b.setFloat(i * 4, Math.pow(2.0, e) * m);
		}
	}

	static function color(b:Bytes, count:Int, stride:Int) {
		final wide = stride == 8;
		final umax = wide ? 65535.0 : 255.0;
		for (e in 0...count) {
			final o = e * stride;
			inline function get(i:Int):Int
				return wide ? b.getUInt16(o + i * 2) : b.get(o + i);
			inline function put(i:Int, v:Int)
				if (wide) b.setUInt16(o + i * 2, v & 0xFFFF) else b.set(o + i, v & 0xFF);
			final i3 = get(3);
			var msb = -1;
			for (k in 0...(wide ? 16 : 8))
				if (i3 & (1 << k) != 0)
					msb = k;
			final as = (1 << (msb + 1)) - 1;
			final y = get(0);
			final co = wide ? s16(get(1)) : s8(get(1));
			final cg = wide ? s16(get(2)) : s8(get(2));
			final r = y + co - cg, g = y + cg, bl = y - co - cg;
			var a = i3 & (as >> 1);
			a = (a << 1) | (a & 1);
			final ss = umax / as;
			put(0, round(r * ss));
			put(1, round(g * ss));
			put(2, round(bl * ss));
			put(3, round(a * ss));
		}
	}
}
