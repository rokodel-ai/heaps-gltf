package hxd.fmt.gltf;

#if !macro
import haxe.io.Bytes;
import hxd.fmt.gltf.Extra;
import hxd.fmt.gltf.Shaders;
import hxd.fmt.gltf.Morph;

/**
	A glTF model in a game: its HMD (`library`, Heaps' own) and what the converter kept beside it
	(`extra`), applied to the objects it makes. Made from a resource converted when the game was
	built, or from a glTF file's bytes converted as it is loaded (a file a person picks, one fetched).

	```haxe
	var model = GltfModel.fromResource(hxd.Res.fox);
	var fox = model.makeObject();
	s3d.addChild(fox);
	fox.playAnimation(model.loadAnimation("Run"));
	```
**/
class GltfModel {
	public var library(default, null):GltfLibrary;

	/** What HMD cannot say; null for a plain HMD (an FBX's, or one converted without the tail). **/
	public var extra(default, null):Null<Extra>;

	/** The converter's warnings, when the model was converted here (`fromBytes`). **/
	public var warnings(default, null):Array<String> = [];

	function new(library, extra) {
		this.library = library;
		this.extra = extra;
	}

	/**
		A model resource (`hxd.Res.x.toModel()` or `hxd.Res.x`), converted when the game was built.
		`loadImage` gives a texture for an image path; by default it is loaded from the resources,
		from the resource root, then beside the model.
	**/
	public static function fromResource(res:hxd.res.Model, ?loadImage:String->h3d.mat.Texture):GltfModel {
		final entry = res.entry;
		var extra:Null<Extra> = null;
		if (entry.size >= 12) {
			final foot = Bytes.alloc(12);
			entry.readFull(foot, entry.size - 12, 12);
			if (foot.getString(8, 4) == Extra.MAGIC) {
				final total = foot.getInt32(4);
				if (total >= 12 && total <= entry.size) {
					final tail = Bytes.alloc(total);
					entry.readFull(tail, entry.size - total, total);
					extra = Extra.read(tail);
				}
			}
		}
		final fs = entry.open();
		final header = new hxd.fmt.hmd.Reader(fs).readHeader();
		fs.close();
		return new GltfModel(new GltfLibrary(res, header, extra, loadImage, null), extra);
	}

	/**
		A model from a file's bytes: a `.glb`, a `.gltf` or an HMD. A glTF file is converted here;
		`resolve` gives the bytes of a file it names (a `.bin`, an image), or null.

		`loadImage`, when given, makes the texture of an image file the model names, in place of
		`resolve` and the decoder here: a loader that keeps what it made gives models that name
		one picture one texture (and so one wrap and filter, the last model's).
	**/
	public static function fromBytes(name:String, bytes:Bytes, ?resolve:String->Null<Bytes>, ?options:ToHmd.ToHmdOptions,
			?loadImage:String->h3d.mat.Texture):GltfModel {
		var hmd = bytes;
		var warnings = [];
		if (!isHmd(bytes)) {
			final result = ToHmd.convert(Reader.read(bytes, name, resolve), options);
			hmd = result.toBytes();
			warnings = result.warnings;
		}
		final extra = Extra.read(hmd);
		final res = hxd.res.Any.fromBytes(name + ".hmd", hmd).toModel();
		final fs = res.entry.open();
		final header = new hxd.fmt.hmd.Reader(fs).readHeader();
		fs.close();
		final m = new GltfModel(new GltfLibrary(res, header, extra, loadImage, resolve), extra);
		m.warnings = warnings;
		return m;
	}

	static function isHmd(b:Bytes):Bool {
		return b.length > 4 && b.getString(0, 3) == "HMD";
	}

	/**
		The model as objects; a material's glTF settings applied, a mesh on a bone following it.
		The file's lights (KHR_lights_punctual) are made too unless `lights` is false.
	**/
	public function makeObject(lights = true):h3d.scene.Object {
		return library.makeGltfObject(lights);
	}

	/** The file's lights (KHR_lights_punctual), as glTF gives them; none for a file with no lights. **/
	public function lights():Array<ExtraLight> {
		return extra == null || extra.data.lights == null ? [] : extra.data.lights;
	}

	/** An animation by name; the first when `name` is null. **/
	public function loadAnimation(?name:String):h3d.anim.Animation {
		return library.loadAnimation(name);
	}

	/** An object's morph targets and weights, or null when its mesh has none. **/
	public static function morphOf(obj:h3d.scene.Object):Null<MorphModel> {
		final mesh = Std.downcast(obj, h3d.scene.Mesh);
		return mesh == null ? null : Std.downcast(mesh.primitive, MorphModel);
	}

	public function animationNames():Array<String> {
		return [for (a in library.header.animations) a.name];
	}

	/** The glTF name of an object or animation whose name was changed to fit HMD. **/
	public function originalName(heapsName:String):String {
		if (extra != null && extra.data.names != null && extra.data.names.exists(heapsName))
			return extra.data.names.get(heapsName);
		return heapsName;
	}
}

/** Heaps' HMD library, with each material's glTF settings applied as it is made. **/
class GltfLibrary extends hxd.fmt.hmd.Library {
	final extra:Null<Extra>;
	final loadImage:Null<String->h3d.mat.Texture>;
	final resolve:Null<String->Null<Bytes>>;
	final textures:Map<String, h3d.mat.Texture> = [];

	public function new(res, header, extra, loadImage, resolve) {
		super(res, header);
		this.extra = extra;
		this.loadImage = loadImage;
		this.resolve = resolve;
	}

	/**
		The textures made for the objects so far. In a browser an image decodes after the object is
		made: until then its texture has `Loading` in its flags.
	**/
	public function texturesMade():Array<h3d.mat.Texture> {
		return [for (t in textures) t];
	}

	public function makeGltfObject(lights = true):h3d.scene.Object {
		// Heaps' makeObject reads a folder's props.json through the current resource loader, and
		// fails with none: a model loaded from bytes in an app without resources gets an empty one.
		if (hxd.res.Loader.currentInstance == null)
			hxd.res.Loader.currentInstance = new hxd.res.Loader(new NoFiles());
		final root = makeObject(p -> null);
		// A mesh hung on a bone follows it: HMD says so (`follow`), Heaps' makeObject does not do it.
		for (m in header.models)
			if (m.follow != null) {
				final obj = root.getObjectByName(m.getObjectName());
				final joint = obj == null || obj.parent == null ? null : obj.parent.getObjectByName(m.follow);
				if (obj != null && joint != null)
					obj.follow = joint;
			}
		// Each morphed object starts at its node's (or mesh's) weights.
		if (extra != null && extra.data.morphUsers != null)
			for (u in extra.data.morphUsers) {
				final obj = root.name == u.model ? root : root.getObjectByName(u.model);
				final morph = obj == null ? null : GltfModel.morphOf(obj);
				if (morph != null)
					morph.setWeights(u.weights, u.first);
			}
		if (extra != null && extra.data.lines != null)
			for (l in extra.data.lines) {
				final obj = root.name == l.model ? root : root.getObjectByName(l.model);
				if (obj != null)
					drawLines(obj, l);
			}
		if (lights && extra != null && extra.data.lights != null)
			for (l in extra.data.lights) {
				final obj = root.name == l.model ? root : root.getObjectByName(l.model);
				if (obj != null)
					makeLight(obj, l);
			}
		return root;
	}

	/**
		A glTF light as a Heaps light, a child of its node's object, for the renderer in use: PBR's
		directional light, or a point or spot light that fades as glTF's do (`Lights`); or the default
		renderer's directional or point light (it has no spot light: a spot is a point light there, with
		a warning).

		glTF's units are physical (lux, candela at a metre); they are taken as Heaps' light colour,
		as three.js does: a directional light of intensity 1 is a white sun of power 1, a point light
		of 1 candela lights a surface a metre away as much. A light with no range gets the distance
		at which it has faded to a hundredth (10 √intensity, at least a metre).
	**/
	function makeLight(obj:h3d.scene.Object, l:ExtraLight):h3d.scene.Object {
		final pbr = Std.isOfType(h3d.mat.MaterialSetup.current, h3d.mat.PbrMaterialSetup);
		final i = Math.max(l.intensity, 0);
		final range = l.range != null && l.range > 0 ? l.range : Math.max(1, 10 * Math.sqrt(i));
		final c = l.color;
		var light:h3d.scene.Object;
		if (pbr) {
			final base:h3d.scene.pbr.Light = switch (l.type) {
				case "directional":
					final d = new h3d.scene.pbr.DirLight(null, obj);
					d.power = Math.sqrt(i);
					d;
				case "spot":
					final s = new Lights.GltfSpotLight(obj);
					s.range = range;
					s.angle = l.outerCone * 2 * 180 / Math.PI;
					s.fallOff = l.innerCone * 180 / Math.PI;
					s.power = Math.sqrt(i);
					s;
				default:
					final p = new Lights.GltfPointLight(obj);
					p.range = range;
					// Heaps squares ten times the power.
					p.power = Math.sqrt(i) / 10;
					p;
			}
			base.color.set(c[0], c[1], c[2]);
			light = base;
		} else {
			// The default renderer's colours are sRGB.
			inline function s(v:Float):Float
				return Math.pow(Math.max(v, 0), 1 / 2.2) * i;
			if (l.type == "directional") {
				final d = new h3d.scene.fwd.DirLight(null, obj);
				d.color.set(s(c[0]), s(c[1]), s(c[2]));
				light = d;
			} else {
				if (l.type == "spot")
					GltfLibrary.warnings.push('light ${l.name ?? l.model}: a spot light, drawn as a point light by Heaps\' default renderer');
				final p = new h3d.scene.fwd.PointLight(obj);
				p.color.set(s(c[0]), s(c[1]), s(c[2]));
				light = p;
			}
		}
		light.name = obj.name + "_light";
		// A Heaps light shines down its +X, a glTF one down its node's −Z, which is −X in Heaps' axes.
		light.setRotation(0, 0, Math.PI);
		return light;
	}

	/**
		Points and lines, unlit, in the material's base colour times the vertices' colours: lines a
		pixel and a half wide, points small crosses.
	**/
	function drawLines(obj:h3d.scene.Object, l:ExtraLines) {
		final pos = extra.blobFloats(l.positions);
		final col = l.colors == null ? null : extra.blobFloats(l.colors);
		final em = extra.data.materials[l.material];
		final base = em == null ? [1.0, 1, 1, 1] : em.baseColor;
		final gfx = new h3d.scene.Graphics(obj);
		gfx.name = obj.name + "_lines";
		final mat = gfx.material;
		mat.mainPass.enableLights = false;
		mat.mainPass.culling = None;
		final pbr = Std.isOfType(mat, h3d.mat.PbrMaterial);
		if (pbr) {
			mat.mainPass.setPassName("forward");
			final gc = new h3d.shader.pbr.GammaCorrect();
			gc.useEmissiveHDR = false;
			mat.mainPass.addShader(gc);
		}
		// The renderer's colours: sRGB for the default one, gamma 2 for PBR (as makeMaterial).
		inline function c(v:Float):Float
			return pbr ? Math.sqrt(Math.max(v, 0)) : Math.pow(Math.max(v, 0), 1 / 2.2);
		final n = Std.int(pos.length / 3);
		inline function color(i:Int) {
			final r = base[0] * (col == null ? 1 : col[i * 4]);
			final g = base[1] * (col == null ? 1 : col[i * 4 + 1]);
			final b = base[2] * (col == null ? 1 : col[i * 4 + 2]);
			final a = (base.length > 3 ? base[3] : 1) * (col == null ? 1 : col[i * 4 + 3]);
			gfx.setColorF(c(r), c(g), c(b), a);
		}
		if (l.mode == 1) {
			gfx.lineStyle(1.5);
			var i = 0;
			while (i + 1 < n) {
				color(i);
				gfx.moveTo(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]);
				color(i + 1);
				gfx.lineTo(pos[i * 3 + 3], pos[i * 3 + 4], pos[i * 3 + 5]);
				i += 2;
			}
			return;
		}
		// Points: a small cross, a three-hundredth of the points' extent across.
		final b = new h3d.col.Bounds();
		for (i in 0...n)
			b.addPos(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]);
		final d = Math.max(b.getSize().length() * 0.0033, 1e-4);
		gfx.lineStyle(1);
		for (i in 0...n) {
			final x = pos[i * 3], y = pos[i * 3 + 1], z = pos[i * 3 + 2];
			color(i);
			for (axis in 0...3) {
				gfx.moveTo(x - (axis == 0 ? d : 0), y - (axis == 1 ? d : 0), z - (axis == 2 ? d : 0));
				gfx.lineTo(x + (axis == 0 ? d : 0), y + (axis == 1 ? d : 0), z + (axis == 2 ? d : 0));
			}
		}
	}

	/** A geometry with morph targets is made again for each object: each has its own weights. **/
	override function makePrimitive(model:hxd.fmt.hmd.Data.Model):h3d.prim.HMDModel {
		final morph = morphOf(model.geometry);
		if (morph == null || model.isCollider())
			return super.makePrimitive(model);
		return new MorphModel(model, header.dataPosition, this, morph, extra);
	}

	function morphOf(geometry:Int):Null<ExtraMorph> {
		if (extra == null || extra.data.morphs == null)
			return null;
		for (m in extra.data.morphs)
			if (m.geometry == geometry)
				return m;
		return null;
	}

	/** An animation that moves morph target weights plays them beside Heaps' own tracks. **/
	override function makeAnimation(a:hxd.fmt.hmd.Data.Animation):h3d.anim.BufferAnimation {
		final b = super.makeAnimation(a);
		if (extra != null && extra.data.morphAnimations != null)
			for (ma in extra.data.morphAnimations)
				if (ma.animation == a.name)
					return MorphAnimation.of(b, ma.tracks, extra);
		return b;
	}

	override function makeMaterial(model:hxd.fmt.hmd.Data.Model, mid:Int, loadTexture:String->h3d.mat.Texture):h3d.mat.Material {
		final mat = super.makeMaterial(model, mid, path -> null);
		final hm = header.materials[mid];
		final em = extra == null ? null : extra.data.materials[mid];
		if (em == null) {
			// A plain HMD: its textures by path, as Heaps would.
			if (hm.diffuseTexture != null)
				mat.texture = imageByPath(hm.diffuseTexture);
			if (hm.normalMap != null)
				mat.normalMap = imageByPath(hm.normalMap);
			return mat;
		}
		// glTF's colours are linear. Heaps' default renderer draws without gamma, as an image's colours
		// are, so there they are made sRGB; its PBR one squares the colour it is given (gamma 2).
		final pbr = Std.isOfType(mat, h3d.mat.PbrMaterial);
		final c = pbr ? [for (k => v in em.baseColor) k < 3 ? Math.sqrt(Math.max(v, 0)) : v] : srgb(em.baseColor);
		mat.color.set(c[0], c[1], c[2], em.baseColor.length > 3 ? em.baseColor[3] : 1);
		final base = em.baseColorTexture;
		if (base != null) {
			// Wrapping across and down apart: the texture repeats, and a shader does the rest.
			final apart = base.wrapS != base.wrapT;
			mat.texture = texture(base, apart ? Repeat : null);
			if (apart && mat.texture != null) {
				final w = new UVWrap();
				w.clampU = base.wrapS == 33071;
				w.mirrorU = base.wrapS == 33648;
				w.clampV = base.wrapT == 33071;
				w.mirrorV = base.wrapT == 33648;
				w.halfTexel.set(0.5 / mat.texture.width, 0.5 / mat.texture.height);
				mat.mainPass.addShader(w);
			}
		}
		if (em.normalTexture != null) {
			final scale = em.normalScale == null ? 1.0 : em.normalScale;
			if (scale == 1)
				mat.normalMap = texture(em.normalTexture);
			else {
				final tex = texture(em.normalTexture);
				if (tex != null) {
					final s = new ScaledNormalMap();
					s.texture = tex;
					s.scale = scale;
					mat.mainPass.addShader(s);
				}
			}
		}
		// A material shared by a mesh with colours and one without: only where this model has them.
		final colorInput = model.geometry < 0 ? null : [
			for (i in header.geometries[model.geometry].vertexFormat.getInputs()) if (i.name == "color") i
		][0];
		if (em.vertexColor && colorInput != null) {
			if (colorInput.type == DVec4) {
				final s = new VertexColorAlphaSRGB();
				s.pbr = pbr;
				mat.mainPass.addShader(s);
			} else {
				final s = new VertexColorSRGB();
				s.pbr = pbr;
				mat.mainPass.addShader(s);
			}
		}
		final flat = extra.data.flatNormals != null && extra.data.flatNormals.indexOf(model.geometry) >= 0;
		if (flat)
			mat.mainPass.addShader(new FlatNormal());
		if (em.doubleSided) {
			mat.mainPass.culling = None;
			// A back face is lit as the side it shows, not as the front (flat normals face the camera).
			if (!flat && mat.mainPass.getShader(h3d.shader.FlipBackFaceNormal) == null)
				mat.mainPass.addShader(new h3d.shader.FlipBackFaceNormal());
		}
		if (em.unlit)
			mat.mainPass.enableLights = false;
		if (pbr)
			pbrProps(mat, em);
		else
			emission(mat, em);
		switch em.alphaMode {
			case "BLEND":
				mat.blendMode = Alpha;
			case "MASK":
				final cut = new AlphaCutoff();
				cut.cutoff = em.alphaCutoff;
				cut.alpha = em.baseColor.length > 3 ? em.baseColor[3] : 1;
				cut.hasTexture = mat.texture != null;
				if (mat.texture != null)
					cut.texture = mat.texture;
				cut.hasVertexAlpha = em.vertexColor && colorInput != null && colorInput.type == DVec4;
				mat.mainPass.addShader(cut);
			default:
		}
		if (pbr)
			pbrPasses(mat, em, model);
		return mat;
	}

	/**
		Heaps' PBR renderer lights in a deferred pass, which can neither show what is behind a
		see-through surface nor leave one unlit: those are drawn in its forward passes, after the
		lighting. Emission is a pass of its own, added over the lit picture.
	**/
	function pbrPasses(mat:h3d.mat.Material, em:ExtraMaterial, model:hxd.fmt.hmd.Data.Model) {
		final blend = em.alphaMode == "BLEND";
		if (em.unlit) {
			mat.mainPass.setPassName(blend ? "forwardAlpha" : "forward");
			// The renderer works in linear colour; the colour given is sRGB-like (squared there).
			final gc = new h3d.shader.pbr.GammaCorrect();
			gc.useEmissiveHDR = false;
			gc.setPriority(-2);
			mat.mainPass.addShader(gc);
		} else if (blend)
			mat.mainPass.setPassName("forwardAlpha");
		final e = em.emissive;
		if (em.unlit || e == null || (e[0] <= 0 && e[1] <= 0 && e[2] <= 0))
			return;
		final s = new EmissionPbr();
		s.color.set(e[0], e[1], e[2]);
		final t = em.emissiveTexture;
		final tex = t == null ? null : texture(t);
		s.hasTexture = tex != null;
		if (tex != null) {
			s.texture = tex;
			s.useUV2 = onUV2(t, em);
		}
		s.setPriority(-3);
		final p = new h3d.mat.Pass("forwardAlpha", null, mat.mainPass);
		p.enableLights = false;
		p.culling = mat.mainPass.culling;
		p.depth(false, LessEqual);
		p.blend(One, One);
		p.addShader(s);
		mat.addPass(p);
	}

	/** Linear colour channels as sRGB (alpha, a fourth, as it is). **/
	public static function srgb(c:Array<Float>):Array<Float> {
		return [for (k => v in c) k < 3 ? Math.pow(Math.max(v, 0), 1 / 2.2) : v];
	}

	/** Whether texture `t` reads the second coordinates (`uv2`) rather than the material's. **/
	static function onUV2(t:ExtraTexture, em:ExtraMaterial):Bool {
		return t.texCoord == 1 && em.uvSet != 1 && t.transform == null;
	}

	/** Emission for Heaps' default renderer: added after lighting, in its own colour. **/
	function emission(mat:h3d.mat.Material, em:ExtraMaterial) {
		final e = em.emissive == null ? null : srgb(em.emissive);
		final t = em.emissiveTexture;
		if (e == null || (e[0] == 0 && e[1] == 0 && e[2] == 0))
			return;
		final tex = t == null ? null : texture(t);
		if (tex == null) {
			final s = new Emissive();
			s.color.set(e[0], e[1], e[2]);
			mat.mainPass.addShader(s);
		} else {
			final s = new EmissiveTexture();
			s.color.set(e[0], e[1], e[2]);
			s.texture = tex;
			s.useUV2 = onUV2(t, em);
			mat.mainPass.addShader(s);
		}
	}

	/**
		Metal, roughness, occlusion and emission for Heaps' PBR renderer, in place of the values it
		gives every material. Its emission is a strength over the base colour, so glTF's colour of
		emission becomes the strongest of its channels.
	**/
	function pbrProps(mat:h3d.mat.Material, em:ExtraMaterial) {
		for (old in [mat.mainPass.getShader(h3d.shader.pbr.PropsValues), mat.mainPass.getShader(h3d.shader.pbr.PropsTexture)])
			if (old != null)
				mat.mainPass.removeShader(old);
		// glTF's emission is a pass of its own (pbrPasses), not Heaps' strength over the base colour.
		final emissive = 0.0;
		final mr = em.metallicRoughnessTexture == null ? null : texture(em.metallicRoughnessTexture);
		final ao = em.occlusionTexture == null ? null : texture(em.occlusionTexture);
		if (mr == null && ao == null) {
			final s = new PbrProps();
			s.metalnessValue = em.metallic;
			s.roughnessValue = em.roughness;
			s.emissiveValue = emissive;
			mat.mainPass.addShader(s);
			return;
		}
		final s = new PbrPropsTextured();
		s.metalnessValue = em.metallic;
		s.roughnessValue = em.roughness;
		s.emissiveValue = emissive;
		s.hasMetalRough = mr != null;
		s.metalRoughTexture = mr;
		s.hasOcclusion = ao != null;
		s.occlusionTexture = ao;
		s.occlusionOnUV2 = ao != null && onUV2(em.occlusionTexture, em);
		s.occlusionStrength = em.occlusionStrength == null ? 1 : em.occlusionStrength;
		mat.mainPass.addShader(s);
	}

	function texture(t:ExtraTexture, ?wrapOverride:h3d.mat.Data.Wrap):Null<h3d.mat.Texture> {
		// A Heaps texture has one wrap and one filter: an image used with two samplers is two.
		final wrap = wrapOverride != null ? wrapOverride : wrapOf(t);
		final filter = filterOf(t);
		final mip = mipOf(t);
		final key = t.image + ":" + wrap.getIndex() + ":" + filter.getIndex() + ":" + mip.getIndex();
		var tex = textures.get(key);
		if (tex == null) {
			final img = extra.data.images[t.image];
			final bytes = extra.imageBytes(t.image);
			if (bytes != null)
				tex = decodeImage("gltf-image-" + t.image, bytes, mip != None);
			else if (img.path != null)
				tex = imageByPath(img.path, mip != None);
			if (tex == null)
				return null;
			tex.wrap = wrap;
			tex.filter = filter;
			// An image the app made itself may have no mipmaps.
			tex.mipMap = tex.flags.has(MipMapped) ? mip : None;
			textures.set(key, tex);
		}
		return tex;
	}

	/**
		Heaps has one filter for growing and shrinking an image: glTF's magnification filter, else
		its minification one's own (nearest or linear).
	**/
	public static function filterOf(t:ExtraTexture):h3d.mat.Data.Filter {
		if (t.magFilter != null)
			return t.magFilter == 9728 ? Nearest : Linear;
		return switch t.minFilter {
			case 9728, 9984, 9986: Nearest;
			default: Linear;
		};
	}

	/** glTF's minification filter's mipmaps: none, the nearest level, or between two (the default). **/
	public static function mipOf(t:ExtraTexture):h3d.mat.Data.MipMap {
		return switch t.minFilter {
			case 9728, 9729: None;
			case 9984, 9985: Nearest;
			default: Linear;
		};
	}

	/** Heaps wraps both ways alike: where glTF's S and T differ, the one that is not repeat. **/
	public static function wrapOf(t:ExtraTexture):h3d.mat.Data.Wrap {
		final w = t.wrapS != 10497 ? t.wrapS : t.wrapT;
		return switch w {
			case 33071: Clamp;
			case 33648: Mirror;
			default: Repeat;
		};
	}

	function imageByPath(path:String, mipmaps = false):Null<h3d.mat.Texture> {
		if (loadImage != null)
			return loadImage(path);
		if (resolve != null) {
			final b = resolve(path);
			return b == null ? null : decodeImage(path, b, mipmaps);
		}
		final loader = hxd.res.Loader.currentInstance;
		if (loader == null)
			return null;
		for (p in [path, joinPath(resource.entry.directory, path), joinPath(resource.entry.directory, path.split("/").pop())])
			if (p != null && loader.exists(p))
				return decodeImage(p, loader.load(p).entry.getBytes(), mipmaps);
		return null;
	}

	/**
		An image's texture: by Heaps' decoder, else by format's PNG reader, which reads what Heaps'
		does not (palette images under 8 bits); none, with a warning, when neither can. With
		`mipmaps`, the graphics driver makes them when the image is given to it.
	**/
	public static function decodeImage(name:String, bytes:Bytes, mipmaps = false):Null<h3d.mat.Texture> {
		// Heaps in a browser decodes by the name's extension (the image's type): an image kept in
		// the model has none, so it is given the one its first bytes say.
		final lower = name.toLowerCase();
		if (!(StringTools.endsWith(lower, ".png") || StringTools.endsWith(lower, ".jpg") || StringTools.endsWith(lower, ".jpeg")))
			if (bytes.length > 3 && bytes.get(0) == 0x89 && bytes.get(1) == 0x50)
				name += ".png";
			else if (bytes.length > 3 && bytes.get(0) == 0xFF && bytes.get(1) == 0xD8)
				name += ".jpg";
		// A PNG under 8 bits a channel (a palette of 16 colours, say): Heaps cannot read it, and in a
		// browser does not say so; format's reader can.
		final lowDepth = bytes.length > 25 && bytes.get(0) == 0x89 && bytes.get(1) == 0x50 && bytes.get(24) < 8;
		final jpeg = bytes.length > 3 && bytes.get(0) == 0xFF && bytes.get(1) == 0xD8;
		try {
			if (lowDepth)
				throw "under 8 bits";
			final img = hxd.res.Any.fromBytes(name, bytes).toImage();
			if (!mipmaps)
				return img.toTexture();
			#if js
			// A browser decodes a JPEG itself, as Heaps' toTexture has it do (Heaps' own decoder,
			// NanoJpeg, cannot read a progressive one); a bitmap uploaded to a MipMapped texture
			// gets its levels made by the driver.
			if (jpeg)
				return browserJpeg(name, img);
			#end
			// Heaps gives an image's texture as many levels as its file has (a PNG or JPEG: one),
			// whatever its flags say: this one is made from the pixels, and the driver makes the rest.
			final pixels = img.getPixels(h3d.mat.Texture.nativeFormat);
			final tex = new h3d.mat.Texture(pixels.width, pixels.height, [MipMapped], h3d.mat.Texture.nativeFormat);
			tex.setName(name);
			tex.uploadPixels(pixels);
			pixels.dispose();
			return tex;
		} catch (e:Dynamic) {
			// Only a PNG has a second reader to try: anything else is reported with Heaps' reason.
			if (!(bytes.length > 3 && bytes.get(0) == 0x89 && bytes.get(1) == 0x50)) {
				warnings.push('image $name: cannot be read ($e)');
				return null;
			}
			try {
				final png = new format.png.Reader(new haxe.io.BytesInput(bytes)).read();
				final h = format.png.Tools.getHeader(png);
				final pixels = new hxd.Pixels(h.width, h.height, format.png.Tools.extract32(png), BGRA);
				// A browser's graphics take no BGRA texture.
				pixels.convert(h3d.mat.Texture.nativeFormat);
				if (!mipmaps)
					return h3d.mat.Texture.fromPixels(pixels);
				final tex = new h3d.mat.Texture(h.width, h.height, [MipMapped], h3d.mat.Texture.nativeFormat);
				tex.uploadPixels(pixels);
				return tex;
			} catch (e2:Dynamic) {
				warnings.push('image $name: cannot be read ($e2)');
				return null;
			}
		}
	}

	#if js
	/** A JPEG decoded by the browser into a MipMapped texture: `Loading` until it is there, as Heaps' own. **/
	static function browserJpeg(name:String, img:hxd.res.Image):h3d.mat.Texture {
		final size = img.getSize();
		final tex = new h3d.mat.Texture(size.width, size.height, [MipMapped], h3d.mat.Texture.nativeFormat);
		tex.setName(name);
		tex.flags.set(Loading);
		img.entry.loadBitmap(loaded -> {
			final bmp = loaded.toBitmap();
			tex.uploadBitmap(bmp);
			bmp.dispose();
			tex.flags.unset(Loading);
			@:privateAccess if (tex.waitLoads != null) {
				final waiting = tex.waitLoads;
				tex.waitLoads = null;
				for (f in waiting)
					f();
			}
		});
		return tex;
	}
	#end

	/** What went wrong while making objects: images that could not be read. **/
	public static var warnings:Array<String> = [];

	static function joinPath(dir:String, p:String):Null<String> {
		return dir == null || dir == "" ? null : dir + "/" + p;
	}
}

/** A file system with no files: the loader Heaps needs when an app has no resources. **/
private class NoFiles extends hxd.fs.BytesFileSystem {
	public function new() {
		super();
	}

	override function getBytes(path:String):haxe.io.Bytes {
		return null;
	}

	// The error Heaps' loaders catch (ModelDatabase), where BytesFileSystem throws a string.
	override public function get(path:String):hxd.fs.BytesFileSystem.BytesFileEntry {
		throw new hxd.res.NotFound(path);
	}
}
#end
