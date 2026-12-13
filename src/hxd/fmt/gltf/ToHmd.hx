package hxd.fmt.gltf;

import haxe.io.Bytes;
import haxe.io.BytesOutput;
import hxd.fmt.gltf.Data.Node as GNode;
import hxd.fmt.gltf.Data.Primitive as GPrimitive;
import hxd.fmt.gltf.Data.Material as GMaterial;
import hxd.fmt.gltf.Data.TextureInfo as GTextureInfo;
import hxd.fmt.gltf.Extra;
import hxd.fmt.gltf.Reader;
import hxd.fmt.hmd.Data.Animation as HAnimation;
import hxd.fmt.hmd.Data.AnimationObject as HAnimationObject;
import hxd.fmt.hmd.Data.Geometry as HGeometry;
import hxd.fmt.hmd.Data.Material as HMaterial;
import hxd.fmt.hmd.Data.Model as HModel;
import hxd.fmt.hmd.Data.Position as HPosition;
import hxd.fmt.hmd.Data.Skin as HSkin;
import hxd.fmt.hmd.Data.SkinJoint as HSkinJoint;

typedef ToHmdOptions = {
	/** Animation frames a second (default 30). glTF keys are at any times; HMD's are evenly spaced. **/
	@:optional var sampling:Float;

	/**
		The path the HMD names an image file by, given the image's URI decoded (`Textures/a.png`).
		Default: the URI as it is. Heaps' resource loader looks for it from the resource root first,
		so a converter of a `res/` folder passes the model's folder in front.
	**/
	@:optional var texturePath:String->String;

	/** Which scene (default: the file's `scene`, else the first). **/
	@:optional var scene:Int;
}

/**
	A glTF model converted: the HMD, what HMD cannot hold (`Extra`), and the warnings (what was
	left out, and why). `toBytes` is the file: the HMD with the extra after it.
**/
class ToHmdResult {
	public var data(default, null):hxd.fmt.hmd.Data;
	public var extra(default, null):ExtraData;
	public var images(default, null):Array<Null<Bytes>>;
	public var warnings(default, null):Array<String>;

	public function new(data, extra, images, warnings) {
		this.data = data;
		this.extra = extra;
		this.images = images;
		this.warnings = warnings;
	}

	public function toBytes():Bytes {
		final out = new BytesOutput();
		new hxd.fmt.hmd.Writer(out).write(data);
		out.write(Extra.write(extra, images));
		return out.getBytes();
	}
}

/** A skeleton: every skin that shares a joint with another, with the nodes between their joints. **/
private class Skeleton {
	public var skins:Array<Int> = [];
	/** Skeleton nodes, parents before children. **/
	public var nodes:Array<Int> = [];
	/** The node the skin model is placed under (-1: the root). **/
	public var placement:Int = -1;
	/** Mesh nodes it skins. **/
	public var meshNodes:Array<Int> = [];
	/** Node to bind index. **/
	public var bind:Map<Int, Int> = [];
	/** Bind index to its inverse bind matrix (glTF space). **/
	public var ibm:Array<Mat> = [];
	/** Skin index to (joint slot to bind index). **/
	public var bindOfSkin:Map<Int, Array<Int>> = [];
	/** Joints a second skin binds differently: a child joint each, holding that binding. **/
	public var extraBinds:Array<{node:Int, bind:Int}> = [];
	public var model:Int = -1;
	public var name:String;

	public function new() {}
}

/** A primitive, read and triangulated, in glTF space. **/
private class Part {
	public var pos:Array<Float>;
	public var normal:Array<Float>;
	public var tangent:Null<Array<Float>>;
	public var uv:Null<Array<Float>>;
	public var uv2:Null<Array<Float>>;
	public var color:Null<Array<Float>>;
	public var colorSize:Int = 3;
	public var joints:Null<Array<Int>>;
	public var weights:Null<Array<Float>>;
	/** Triangles, glTF's winding. **/
	public var tris:Array<Int>;
	public var material:Int;
	/** The skin whose joint slots `joints` are, or -1. **/
	public var skin:Int = -1;

	public function new() {}

	public var count(get, never):Int;

	inline function get_count()
		return Std.int(pos.length / 3);
}

/**
	glTF to HMD. Everything is turned into Heaps' space (Z up, left-handed: see `Mat.hx`), so the
	model needs no rotation at its root, as Heaps' FBX converter gives it one.

	```haxe
	var gltf = Reader.read(bytes, "Fox.glb");
	var result = ToHmd.convert(gltf);
	sys.io.File.saveBytes("Fox.hmd", result.toBytes());
	for (w in result.warnings) Sys.println(w);
	```
**/
class ToHmd {
	/** Extensions a file may require: what they change is read, or needs nothing done. **/
	public static final SUPPORTED_REQUIRED = ["KHR_mesh_quantization", "KHR_materials_unlit"];

	/** Extensions read when a file uses them. **/
	public static final SUPPORTED_USED = [
		"KHR_mesh_quantization",
		"KHR_materials_unlit",
		"KHR_texture_transform",
		"KHR_materials_emissive_strength"
	];

	final g:Gltf;
	final name:String;
	final sampling:Float;
	final texturePath:String->String;
	final sceneIndex:Null<Int>;

	final warnings:Array<String> = [];
	final warned:Map<String, Bool> = [];
	final out = new BytesOutput();
	final d = new hxd.fmt.hmd.Data();

	var nodes:Array<GNode>;
	var parent:Array<Int>;
	var depth:Array<Int>;
	var inScene:Array<Bool>;
	var sceneRoots:Array<Int>;
	var nodeName:Array<String>;
	var nodeModel:Array<Int>;
	/** For a node whose HMD parent is not its glTF parent: what its local transform is put under. **/
	var fold:Array<Null<Mat>>;
	var skeletonOf:Array<Int>;
	var skeletons:Array<Skeleton> = [];
	var skinnedNode:Array<Bool>;

	final usedNames:Map<String, Bool> = [];
	final names:haxe.DynamicAccess<String> = {};
	final materialIndex:Map<Int, Int> = [];
	final extraMaterials:Array<ExtraMaterial> = [];
	final geometryCache:Map<String, {geom:Int, materials:Array<Int>}> = [];
	var images:Array<Null<Bytes>> = [];
	var extraImages:Array<ExtraImage> = [];

	public static function convert(gltf:Gltf, ?options:ToHmdOptions):ToHmdResult {
		return new ToHmd(gltf, options).run();
	}

	function new(gltf:Gltf, ?options:ToHmdOptions) {
		g = gltf;
		name = gltf.name;
		sampling = options != null && options.sampling != null ? options.sampling : 30;
		texturePath = options != null && options.texturePath != null ? options.texturePath : p -> p;
		sceneIndex = options == null ? null : options.scene;
	}

	function warn(message:String) {
		if (warned.exists(message))
			return;
		warned.set(message, true);
		warnings.push(message);
	}

	function fail(message:String):Dynamic {
		throw new GltfError('$name: $message');
	}

	function run():ToHmdResult {
		final root = g.root;
		if (root.extensionsRequired != null)
			for (e in root.extensionsRequired)
				if (SUPPORTED_REQUIRED.indexOf(e) < 0)
					fail('it needs the extension $e, which this converter cannot read.');
		if (root.extensionsUsed != null)
			for (e in root.extensionsUsed)
				if (SUPPORTED_USED.indexOf(e) < 0)
					warn('It uses the extension $e, which is ignored.');

		d.version = hxd.fmt.hmd.Data.CURRENT_VERSION;
		d.geometries = [];
		d.materials = [];
		d.models = [];
		d.animations = [];
		d.shapes = [];

		readImages();
		readNodes();
		findSkeletons();
		emitModels();
		emitAnimations();

		d.data = out.getBytes();
		final extra:ExtraData = {
			version: Extra.VERSION,
			generator: root.asset.generator,
			materials: extraMaterials,
			images: extraImages,
			names: names,
			warnings: warnings
		};
		return new ToHmdResult(d, extra, images, warnings);
	}

	// ---- Names ----

	/** A name HMD can hold (ASCII, 1 to 200 bytes) and no other object has. **/
	function makeName(want:Null<String>, fallback:String):String {
		final base0 = want == null || want == "" ? fallback : want;
		final buf = new StringBuf();
		for (i in 0...base0.length) {
			final c = StringTools.fastCodeAt(base0, i);
			buf.addChar(c >= 0x20 && c < 0x7F ? c : "_".code);
		}
		var base = buf.toString();
		if (base.length > 200)
			base = base.substr(0, 200);
		var n = base;
		var k = 2;
		while (usedNames.exists(n))
			n = base + "_" + k++;
		usedNames.set(n, true);
		if (want != null && want != "" && n != want)
			names.set(n, want);
		return n;
	}

	// ---- Images ----

	function readImages() {
		final list = g.root.images == null ? [] : g.root.images;
		for (i => img in list) {
			final e:ExtraImage = {name: img.name, mimeType: img.mimeType};
			var bytes:Null<Bytes> = null;
			if (img.bufferView != null)
				bytes = g.viewBytes(img.bufferView);
			else if (img.uri != null) {
				bytes = Reader.dataUri(img.uri);
				if (bytes == null)
					e.path = texturePath(Reader.uriPath(img.uri));
			} else
				warn('Image $i has neither a URI nor a buffer view; it is left out.');
			images.push(bytes);
			extraImages.push(e);
		}
	}

	// ---- Nodes ----

	function readNodes() {
		nodes = g.root.nodes == null ? [] : g.root.nodes;
		final n = nodes.length;
		parent = [for (_ in 0...n) -1];
		for (i => node in nodes)
			if (node.children != null)
				for (c in node.children) {
					if (c < 0 || c >= n)
						fail('node $i has child $c, which does not exist.');
					if (parent[c] >= 0)
						fail('node $c is the child of two nodes, ${parent[c]} and $i.');
					parent[c] = i;
				}

		final scenes = g.root.scenes;
		if (scenes != null && scenes.length > 0) {
			var s = sceneIndex != null ? sceneIndex : (g.root.scene != null ? g.root.scene : 0);
			if (s < 0 || s >= scenes.length)
				fail('scene $s does not exist.');
			if (scenes.length > 1)
				warn('It has ${scenes.length} scenes; only scene $s is converted.');
			sceneRoots = scenes[s].nodes == null ? [] : scenes[s].nodes.copy();
		} else
			sceneRoots = [for (i in 0...n) if (parent[i] < 0) i];

		inScene = [for (_ in 0...n) false];
		depth = [for (_ in 0...n) 0];
		function mark(i:Int, dep:Int) {
			if (i < 0 || i >= n)
				fail('the scene names node $i, which does not exist.');
			if (inScene[i])
				fail('node $i is reached twice: the nodes are not a tree.');
			inScene[i] = true;
			depth[i] = dep;
			final c = nodes[i].children;
			if (c != null)
				for (k in c)
					mark(k, dep + 1);
		}
		for (r in sceneRoots) {
			if (r >= 0 && r < n && parent[r] >= 0)
				fail('the scene names node $r as a root, but it is the child of node ${parent[r]}.');
			mark(r, 0);
		}

		nodeName = [for (i in 0...n) null];
		nodeModel = [for (_ in 0...n) -1];
		fold = [for (_ in 0...n) null];
		skeletonOf = [for (_ in 0...n) -1];
		skinnedNode = [for (i in 0...n) inScene[i] && nodes[i].mesh != null && nodes[i].skin != null];
	}

	function restTRS(i:Int):{t:Array<Float>, r:Array<Float>, s:Array<Float>} {
		final n = nodes[i];
		if (n.matrix != null)
			return new Mat(n.matrix.copy()).decompose();
		return {
			t: n.translation != null ? n.translation : [0, 0, 0],
			r: n.rotation != null ? normQuat(n.rotation) : [0, 0, 0, 1],
			s: n.scale != null ? n.scale : [1, 1, 1]
		};
	}

	function restLocal(i:Int):Mat {
		final n = nodes[i];
		if (n.matrix != null) {
			if (n.matrix.length != 16)
				fail('node $i has a matrix of ${n.matrix.length} numbers; it needs 16.');
			return new Mat(n.matrix.copy());
		}
		final trs = restTRS(i);
		return Mat.fromTRS(trs.t, trs.r, trs.s);
	}

	function world(i:Int):Mat {
		var m = restLocal(i);
		var p = parent[i];
		while (p >= 0) {
			m = Mat.mul(restLocal(p), m);
			p = parent[p];
		}
		return m;
	}

	static function normQuat(q:Array<Float>):Array<Float> {
		final l = Math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
		return l == 0 ? [0, 0, 0, 1] : [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
	}

	// ---- Skeletons ----

	function findSkeletons() {
		final skins = g.root.skins == null ? [] : g.root.skins;
		final used = new Map<Int, Bool>();
		for (i in 0...nodes.length)
			if (skinnedNode[i]) {
				final s = nodes[i].skin;
				if (s < 0 || s >= skins.length)
					fail('node $i uses skin $s, which does not exist.');
				used.set(s, true);
			}
		// Skins that share a joint are one skeleton: Heaps moves each joint name once.
		final owner = new Map<Int, Skeleton>();
		final order = [for (s in used.keys()) s];
		order.sort((a, b) -> a - b);
		for (s in order) {
			final joints = skins[s].joints;
			if (joints == null || joints.length == 0)
				fail('skin $s has no joints.');
			var sk:Skeleton = null;
			for (j in joints) {
				if (j < 0 || j >= nodes.length)
					fail('skin $s names node $j as a joint, which does not exist.');
				if (!inScene[j])
					fail('skin $s has joint $j, which is not in the scene.');
				final o = owner.get(j);
				if (o != null && o != sk) {
					if (sk == null)
						sk = o;
					else {
						// Two skeletons joined by this skin: merge the second into the first.
						for (s2 in o.skins)
							sk.skins.push(s2);
						for (k => v in owner)
							if (v == o)
								owner.set(k, sk);
						skeletons.remove(o);
					}
				}
			}
			if (sk == null) {
				sk = new Skeleton();
				skeletons.push(sk);
			}
			sk.skins.push(s);
			for (j in joints)
				owner.set(j, sk);
		}

		for (k => sk in skeletons) {
			sk.skins.sort((a, b) -> a - b);
			final joints = new Map<Int, Bool>();
			for (s in sk.skins)
				for (j in skins[s].joints)
					joints.set(j, true);
			final jointList = [for (j in joints.keys()) j];
			// The lowest node above (or at) every joint.
			var anchor = jointList[0];
			for (j in jointList)
				anchor = common(anchor, j);
			final anchorIsJoint = anchor >= 0 && joints.exists(anchor);
			final stop = anchorIsJoint ? parent[anchor] : anchor;
			final inSk = new Map<Int, Bool>();
			for (j in jointList) {
				var n = j;
				while (n != stop && n >= 0) {
					inSk.set(n, true);
					n = parent[n];
				}
			}
			sk.nodes = [for (n in inSk.keys()) n];
			sk.nodes.sort((a, b) -> depth[a] != depth[b] ? depth[a] - depth[b] : a - b);
			sk.placement = stop;
			for (n in sk.nodes) {
				if (skeletonOf[n] >= 0)
					fail('node $n is a joint of two skeletons.');
				skeletonOf[n] = k;
			}
			for (i in 0...nodes.length)
				if (skinnedNode[i] && sk.skins.indexOf(nodes[i].skin) >= 0)
					sk.meshNodes.push(i);

			// Bind indices, in the order the skins list their joints.
			for (s in sk.skins) {
				final skin = skins[s];
				final mats = skin.inverseBindMatrices == null ? null : Accessors.floats(g, skin.inverseBindMatrices);
				if (mats != null && mats.length < skin.joints.length * 16)
					fail('skin $s has fewer inverse bind matrices than joints.');
				final slots:Array<Int> = [];
				for (slot => j in skin.joints) {
					final ibm = mats == null ? Mat.identity() : new Mat(mats.slice(slot * 16, slot * 16 + 16));
					var b:Int;
					if (!sk.bind.exists(j)) {
						b = sk.ibm.length;
						sk.bind.set(j, b);
						sk.ibm.push(ibm);
					} else {
						b = sk.bind.get(j);
						if (!sameMat(sk.ibm[b], ibm)) {
							// HMD binds a joint once: another binding goes on a joint of its own, a
							// child at the same place that no animation moves.
							b = -1;
							for (e in sk.extraBinds)
								if (e.node == j && sameMat(sk.ibm[e.bind], ibm))
									b = e.bind;
							if (b < 0) {
								b = sk.ibm.length;
								sk.ibm.push(ibm);
								sk.extraBinds.push({node: j, bind: b});
							}
						}
					}
					slots.push(b);
				}
				sk.bindOfSkin.set(s, slots);
			}
			if (sk.ibm.length > 255)
				fail('a skeleton has ${sk.ibm.length} bound joints; HMD can hold 255.');
		}
	}

	function common(a:Int, b:Int):Int {
		final seen = new Map<Int, Bool>();
		var n = a;
		while (n >= 0) {
			seen.set(n, true);
			n = parent[n];
		}
		n = b;
		while (n >= 0) {
			if (seen.exists(n))
				return n;
			n = parent[n];
		}
		return -1;
	}

	static function sameMat(a:Mat, b:Mat):Bool {
		for (i in 0...16)
			if (Math.abs(a[i] - b[i]) > 1e-4)
				return false;
		return true;
	}

	// ---- Models ----

	function addModel(name:String, parentModel:Int, pos:HPosition):HModel {
		final m = new HModel();
		m.name = name;
		m.parent = parentModel;
		m.position = pos;
		m.geometry = -1;
		d.models.push(m);
		return m;
	}

	static function identityPosition():HPosition {
		final p = new HPosition();
		p.x = p.y = p.z = 0;
		p.qx = p.qy = p.qz = 0;
		p.sx = p.sy = p.sz = 1;
		return p;
	}

	function emitModels() {
		final scenes = g.root.scenes;
		var rootName:Null<String> = null;
		if (scenes != null && scenes.length > 0) {
			final s = sceneIndex != null ? sceneIndex : (g.root.scene != null ? g.root.scene : 0);
			rootName = scenes[s].name;
		}
		if (rootName == null) {
			final base = name.split("/").pop().split("\\").pop();
			final dot = base.lastIndexOf(".");
			rootName = dot > 0 ? base.substr(0, dot) : base;
		}
		// Node names first, so a node keeps its own name before a made-up one takes it. A skinned
		// mesh's node is no object of its own (its mesh is its skeleton's model), so it takes none.
		inline function named(i:Int)
			return inScene[i] && (!skinnedNode[i] || skeletonOf[i] >= 0);
		for (i in 0...nodes.length)
			if (named(i) && nodes[i].name != null && nodes[i].name != "")
				nodeName[i] = makeName(nodes[i].name, "node" + i);
		for (i in 0...nodes.length)
			if (named(i) && nodeName[i] == null)
				nodeName[i] = makeName(null, "node" + i);
		// One top node that is a plain node: it is the root (Heaps' model is one object). Otherwise
		// a root of the scene's or the file's name holds the top nodes.
		if (sceneRoots.length == 1 && skeletonOf[sceneRoots[0]] < 0 && !skinnedNode[sceneRoots[0]]) {
			visit(sceneRoots[0], -1, null);
			return;
		}
		addModel(makeName(rootName, "root"), -1, identityPosition());
		for (sk in skeletons)
			if (sk.placement < 0)
				emitSkeleton(sk, 0);
		for (r in sceneRoots)
			visit(r, 0, null);
	}

	function visit(i:Int, parentModel:Int, folded:Null<Mat>) {
		final node = nodes[i];
		if (skeletonOf[i] >= 0) {
			// A joint: not a model of its own. A mesh on it, and what hangs from it, follow it.
			final sk = skeletons[skeletonOf[i]];
			// A skeleton hanging from this joint: its skin model follows the joint, as a mesh does.
			for (inner in placedHere(i)) {
				emitSkeleton(inner, sk.model);
				d.models[inner.model].follow = nodeName[i];
			}
			if (node.mesh != null && !skinnedNode[i]) {
				final m = addModel(makeName(nodeName[i] + "_mesh", "mesh"), sk.model, identityPosition());
				m.follow = nodeName[i];
				setMesh(m, node.mesh, false);
			}
			if (node.children != null)
				for (c in node.children)
					if (skeletonOf[c] >= 0)
						visit(c, parentModel, null);
					else {
						final mi = d.models.length;
						visit(c, sk.model, null);
						if (mi < d.models.length)
							d.models[mi].follow = nodeName[i];
					}
			return;
		}
		if (skinnedNode[i] && (node.children == null || node.children.length == 0) && placedHere(i).length == 0)
			return; // its mesh is in its skeleton's model; its own transform does not count
		if (skinnedNode[i]) {
			for (sk in placedHere(i))
				emitSkeleton(sk, parentModel);
			// Its children are put under its parent, its transform folded into theirs.
			if (node.children != null) {
				final f = folded == null ? restLocal(i) : Mat.mul(folded, restLocal(i));
				for (c in node.children) {
					fold[c] = f;
					visit(c, parentModel, f);
				}
			}
			return;
		}
		var local = restLocal(i);
		if (folded != null)
			local = Mat.mul(folded, local);
		final m = addModel(nodeName[i], parentModel, local.toHeapsSpace().toPosition());
		final mi = d.models.length - 1;
		nodeModel[i] = mi;
		if (node.camera != null)
			setCamera(m, node.camera);
		if (node.mesh != null)
			setMesh(m, node.mesh, world(i).det3() < 0);
		for (sk in placedHere(i))
			emitSkeleton(sk, mi);
		if (node.children != null)
			for (c in node.children)
				visit(c, mi, null);
	}

	function placedHere(i:Int):Array<Skeleton> {
		return [for (sk in skeletons) if (sk.placement == i) sk];
	}

	function setCamera(m:HModel, index:Int) {
		final cams = g.root.cameras;
		if (cams == null || index < 0 || index >= cams.length)
			fail('a node uses camera $index, which does not exist.');
		final c = cams[index];
		if (c.type == "perspective" && c.perspective != null)
			m.props = [CameraFOVY(c.perspective.yfov * 180 / Math.PI)];
		else
			warn('An orthographic camera is kept as a node only.');
	}

	function emitSkeleton(sk:Skeleton, parentModel:Int) {
		// Named after its mesh's node (the name a person looks for), else its skin, else the first
		// of its meshes' nodes.
		var skinName:Null<String> = null;
		if (sk.meshNodes.length == 1)
			skinName = nodes[sk.meshNodes[0]].name;
		if (skinName == null)
			skinName = g.root.skins[sk.skins[0]].name;
		if (skinName == null && sk.meshNodes.length > 0)
			skinName = nodes[sk.meshNodes[0]].name;
		final m = addModel(makeName(skinName, "skin" + sk.skins[0]), parentModel, identityPosition());
		sk.model = d.models.length - 1;
		sk.name = m.name;

		final hs = new HSkin();
		hs.name = m.name;
		hs.joints = [];
		final indexOf = new Map<Int, Int>();
		for (n in sk.nodes) {
			final j = new HSkinJoint();
			j.name = nodeName[n];
			j.parent = parent[n] >= 0 && indexOf.exists(parent[n]) ? indexOf.get(parent[n]) : -1;
			j.position = restLocal(n).toHeapsSpace().toPosition();
			final b = sk.bind.get(n);
			if (b == null)
				j.bind = -1;
			else {
				j.bind = b;
				j.transpos = postScalePosition(sk.ibm[b].toHeapsSpace());
			}
			indexOf.set(n, hs.joints.length);
			hs.joints.push(j);
		}
		for (e in sk.extraBinds) {
			final j = new HSkinJoint();
			j.name = makeName(nodeName[e.node] + "_bind", "joint_bind");
			j.parent = indexOf.get(e.node);
			j.position = identityPosition();
			j.bind = e.bind;
			j.transpos = postScalePosition(sk.ibm[e.bind].toHeapsSpace());
			hs.joints.push(j);
		}
		m.skin = hs;

		final parts = [];
		for (i in sk.meshNodes)
			parts.push({mesh: nodes[i].mesh, skin: nodes[i].skin});
		final geo = buildGeometry(parts, sk, false);
		m.geometry = geo.geom;
		m.materials = geo.materials;
	}

	/**
		An inverse bind matrix as Heaps reads a joint's `transpos`: `toMatrix(true)`, rotation, then
		translation, then scale (`C = S T R` with points as columns).
	**/
	static function postScalePosition(c:Mat):HPosition {
		final sx = Math.sqrt(c[0] * c[0] + c[4] * c[4] + c[8] * c[8]);
		final sy = Math.sqrt(c[1] * c[1] + c[5] * c[5] + c[9] * c[9]);
		final sz = Math.sqrt(c[2] * c[2] + c[6] * c[6] + c[10] * c[10]);
		inline function safe(v:Float, s:Float)
			return s == 0 ? 0 : v / s;
		final q = Mat.quatFromRotation(safe(c[0], sx), safe(c[4], sx), safe(c[8], sx), safe(c[1], sy), safe(c[5], sy), safe(c[9], sy), safe(c[2], sz),
			safe(c[6], sz), safe(c[10], sz));
		final p = new HPosition();
		p.x = Mat.clean(safe(c[12], sx));
		p.y = Mat.clean(safe(c[13], sy));
		p.z = Mat.clean(safe(c[14], sz));
		p.qx = Mat.clean(q[0]);
		p.qy = Mat.clean(q[1]);
		p.qz = Mat.clean(q[2]);
		p.sx = Mat.clean(sx);
		p.sy = Mat.clean(sy);
		p.sz = Mat.clean(sz);
		return p;
	}

	function setMesh(m:HModel, mesh:Int, mirrored:Bool) {
		final geo = buildGeometry([{mesh: mesh, skin: -1}], null, mirrored);
		m.geometry = geo.geom;
		m.materials = geo.materials;
	}

	// ---- Materials ----

	function material(index:Null<Int>):Int {
		final key = index == null ? -1 : index;
		final known = materialIndex.get(key);
		if (known != null)
			return known;
		var gm:GMaterial = null;
		if (index != null) {
			final list = g.root.materials;
			if (list == null || index < 0 || index >= list.length)
				fail('a primitive uses material $index, which does not exist.');
			gm = list[index];
		}
		final hm = new HMaterial();
		hm.name = gm == null || gm.name == null || gm.name == "" ? (index == null ? "default" : "material" + index) : asciiName(gm.name);
		final pbr = gm == null ? null : gm.pbrMetallicRoughness;
		final e:ExtraMaterial = {
			name: gm == null || gm.name == null ? hm.name : gm.name,
			baseColor: pbr != null && pbr.baseColorFactor != null ? pbr.baseColorFactor.copy() : [1, 1, 1, 1],
			metallic: pbr != null && pbr.metallicFactor != null ? pbr.metallicFactor : 1,
			roughness: pbr != null && pbr.roughnessFactor != null ? pbr.roughnessFactor : 1,
			alphaMode: gm != null && gm.alphaMode != null ? gm.alphaMode : "OPAQUE",
			alphaCutoff: gm != null && gm.alphaCutoff != null ? gm.alphaCutoff : 0.5,
			doubleSided: gm != null && gm.doubleSided == true,
			unlit: gm != null && gm.extensions != null && Reflect.hasField(gm.extensions, "KHR_materials_unlit"),
			vertexColor: false
		};
		if (pbr != null && pbr.baseColorTexture != null) {
			e.baseColorTexture = texture(pbr.baseColorTexture);
			if (e.baseColorTexture != null)
				hm.diffuseTexture = extraImages[e.baseColorTexture.image].path;
		}
		if (pbr != null && pbr.metallicRoughnessTexture != null)
			e.metallicRoughnessTexture = texture(pbr.metallicRoughnessTexture);
		if (gm != null && gm.normalTexture != null) {
			e.normalTexture = texture(gm.normalTexture);
			e.normalScale = gm.normalTexture.scale == null ? 1 : gm.normalTexture.scale;
			if (e.normalTexture != null)
				hm.normalMap = extraImages[e.normalTexture.image].path;
		}
		if (gm != null && gm.occlusionTexture != null)
			e.occlusionTexture = texture(gm.occlusionTexture);
		if (gm != null && gm.emissiveFactor != null) {
			var strength = 1.0;
			if (gm.extensions != null) {
				final es:Dynamic = Reflect.field(gm.extensions, "KHR_materials_emissive_strength");
				if (es != null && es.emissiveStrength != null)
					strength = es.emissiveStrength;
			}
			e.emissive = [for (v in gm.emissiveFactor) v * strength];
		}
		if (gm != null && gm.emissiveTexture != null)
			e.emissiveTexture = texture(gm.emissiveTexture);
		hm.blendMode = e.alphaMode == "BLEND" ? Alpha : None;
		if (hm.normalMap != null)
			hm.props = [HasExtraTextures];
		final mi = d.materials.length;
		d.materials.push(hm);
		extraMaterials.push(e);
		materialIndex.set(key, mi);
		return mi;
	}

	static function asciiName(s:String):String {
		final buf = new StringBuf();
		for (i in 0...s.length) {
			final c = StringTools.fastCodeAt(s, i);
			buf.addChar(c >= 0x20 && c < 0x7F ? c : "_".code);
		}
		final r = buf.toString();
		return r.length > 200 ? r.substr(0, 200) : r;
	}

	function texture(info:GTextureInfo):Null<ExtraTexture> {
		final list = g.root.textures;
		if (list == null || info.index < 0 || info.index >= list.length)
			fail('a material uses texture ${info.index}, which does not exist.');
		final t = list[info.index];
		var source = t.source;
		if (source == null && t.extensions != null)
			warn('Texture ${info.index} has its image only in an extension (such as WebP or KTX2), which is not read.');
		if (source == null)
			return null;
		if (g.root.images == null || source < 0 || source >= g.root.images.length)
			fail('texture ${info.index} uses image $source, which does not exist.');
		var texCoord = info.texCoord == null ? 0 : info.texCoord;
		if (info.extensions != null) {
			final tt:Dynamic = Reflect.field(info.extensions, "KHR_texture_transform");
			if (tt != null) {
				if (tt.texCoord != null)
					texCoord = tt.texCoord;
				final moved = (tt.offset != null && (tt.offset[0] != 0 || tt.offset[1] != 0))
					|| (tt.scale != null && (tt.scale[0] != 1 || tt.scale[1] != 1))
					|| (tt.rotation != null && tt.rotation != 0);
				if (moved)
					warn('A texture is moved, scaled or turned by KHR_texture_transform, which is ignored.');
			}
		}
		final e:ExtraTexture = {image: source, texCoord: texCoord, wrapS: 10497, wrapT: 10497};
		if (t.sampler != null) {
			final samplers = g.root.samplers;
			if (samplers == null || t.sampler < 0 || t.sampler >= samplers.length)
				fail('texture ${info.index} uses sampler ${t.sampler}, which does not exist.');
			final s = samplers[t.sampler];
			if (s.wrapS != null)
				e.wrapS = s.wrapS;
			if (s.wrapT != null)
				e.wrapT = s.wrapT;
			if (s.magFilter != null)
				e.magFilter = s.magFilter;
			if (s.minFilter != null)
				e.minFilter = s.minFilter;
			if (e.wrapS != e.wrapT)
				warn('Sampler ${t.sampler} wraps across and down differently, which Heaps cannot do; both wrap as ${e.wrapS != 10497 ? "across" : "down"}.');
		}
		return e;
	}

	// ---- Geometry ----

	/**
		glTF forbids an index of the largest value its type holds, which graphics APIs read as
		"primitive restart": such a file is refused, whatever the primitive draws.
	**/
	function checkNoRestart(indices:Int, meshIndex:Int) {
		final restart = switch Accessors.accessor(g, indices).componentType {
			case 5121: 0xFF;
			case 5123: 0xFFFF;
			default: -1; // unsigned int: 0xFFFFFFFF reads as -1
		};
		for (i in Accessors.ints(g, indices))
			if (i == restart)
				fail('mesh $meshIndex has the index ${restart == -1 ? "4294967295" : "" + restart}, the largest its type holds, which glTF forbids (primitive restart).');
	}

	function readPart(prim:GPrimitive, meshIndex:Int, skin:Int, needTangents:Bool):Null<Part> {
		final attrs = prim.attributes;
		final mode = prim.mode == null ? 4 : prim.mode;
		if (prim.indices != null)
			checkNoRestart(prim.indices, meshIndex);
		if (mode < 4) {
			warn('Mesh $meshIndex has points or lines; only triangles are converted, the rest is left out.');
			return null;
		}
		if (mode > 6)
			fail('mesh $meshIndex has a primitive of mode $mode, which glTF does not have.');
		if (!attrs.exists("POSITION")) {
			warn('Mesh $meshIndex has a primitive with no positions; it is left out.');
			return null;
		}
		if (prim.targets != null && prim.targets.length > 0)
			warn('Morph targets (blend shapes) are not converted yet; the meshes are kept in their rest shape.');
		if (prim.extensions != null && Reflect.hasField(prim.extensions, "KHR_draco_mesh_compression"))
			fail('mesh $meshIndex is compressed with Draco, which this converter cannot read.');

		final p = new Part();
		p.pos = Accessors.floats(g, attrs.get("POSITION"));
		if (Accessors.accessor(g, attrs.get("POSITION")).type != "VEC3")
			fail('mesh $meshIndex has positions that are not VEC3.');
		final count = p.count;
		final idx = prim.indices != null ? Accessors.ints(g, prim.indices) : [for (i in 0...count) i];
		for (i in idx)
			if (i < 0 || i >= count)
				fail('mesh $meshIndex has index $i, past its $count vertices.');
		p.tris = triangulate(mode, idx);
		p.material = material(prim.material);
		p.skin = skin;

		inline function vec(nameA:String, size:Int):Null<Array<Float>> {
			if (!attrs.exists(nameA))
				return null;
			final a = Accessors.floats(g, attrs.get(nameA));
			if (a.length != count * size) {
				warn('Mesh $meshIndex has a $nameA of the wrong size; it is left out.');
				return null;
			}
			return a;
		}
		p.normal = vec("NORMAL", 3);
		p.uv = vec("TEXCOORD_0", 2);
		p.uv2 = vec("TEXCOORD_1", 2);
		if (attrs.exists("COLOR_0")) {
			final acc = Accessors.accessor(g, attrs.get("COLOR_0"));
			p.colorSize = acc.type == "VEC4" ? 4 : 3;
			p.color = vec("COLOR_0", p.colorSize);
		}
		if (skin >= 0) {
			if (attrs.exists("JOINTS_0") && attrs.exists("WEIGHTS_0")) {
				final j0 = Accessors.ints(g, attrs.get("JOINTS_0"));
				final w0 = Accessors.floats(g, attrs.get("WEIGHTS_0"));
				final j1 = attrs.exists("JOINTS_1") ? Accessors.ints(g, attrs.get("JOINTS_1")) : null;
				final w1 = attrs.exists("WEIGHTS_1") ? Accessors.floats(g, attrs.get("WEIGHTS_1")) : null;
				p.joints = [];
				p.weights = [];
				final slots = g.root.skins[skin].joints.length;
				for (v in 0...count) {
					final inf = [];
					for (k in 0...4)
						inf.push({j: j0[v * 4 + k], w: w0[v * 4 + k]});
					if (j1 != null && w1 != null)
						for (k in 0...4)
							inf.push({j: j1[v * 4 + k], w: w1[v * 4 + k]});
					inf.sort((a, b) -> a.w < b.w ? 1 : (a.w > b.w ? -1 : 0));
					var sum = 0.0;
					for (k in 0...4)
						sum += inf[k].w;
					for (k in 0...4) {
						final jj = inf[k].j;
						if (inf[k].w > 0 && (jj < 0 || jj >= slots))
							fail('mesh $meshIndex weighs joint slot $jj, past its skin\'s $slots joints.');
						p.joints.push(jj < 0 || jj >= slots ? 0 : jj);
						p.weights.push(sum > 0 ? inf[k].w / sum : (k == 0 ? 1 : 0));
					}
				}
			} else
				warn('Mesh $meshIndex is skinned but has no joints or weights; it follows the first joint.');
		}

		if (p.normal == null)
			flatten(p);
		if (needTangents) {
			final t = vec("TANGENT", 4);
			p.tangent = t != null ? t : makeTangents(p);
		}
		return p;
	}

	static function triangulate(mode:Int, idx:Array<Int>):Array<Int> {
		final t = [];
		switch mode {
			case 4:
				var i = 0;
				while (i + 2 < idx.length) {
					t.push(idx[i]);
					t.push(idx[i + 1]);
					t.push(idx[i + 2]);
					i += 3;
				}
			case 5:
				for (i in 0...idx.length - 2)
					if (i % 2 == 0) {
						t.push(idx[i]);
						t.push(idx[i + 1]);
						t.push(idx[i + 2]);
					} else {
						t.push(idx[i + 1]);
						t.push(idx[i]);
						t.push(idx[i + 2]);
					}
			case 6:
				for (i in 1...idx.length - 1) {
					t.push(idx[0]);
					t.push(idx[i]);
					t.push(idx[i + 1]);
				}
			default:
		}
		return t;
	}

	/** No normals given: each triangle gets its own corners and its face's normal (the specification's flat normals). **/
	static function flatten(p:Part) {
		final n = p.tris.length;
		inline function spread(a:Null<Array<Float>>, size:Int):Null<Array<Float>> {
			if (a == null)
				return null;
			final r = [];
			for (v in p.tris)
				for (k in 0...size)
					r.push(a[v * size + k]);
			return r;
		}
		inline function spreadInts(a:Null<Array<Int>>, size:Int):Null<Array<Int>> {
			if (a == null)
				return null;
			final r = [];
			for (v in p.tris)
				for (k in 0...size)
					r.push(a[v * size + k]);
			return r;
		}
		final pos = spread(p.pos, 3);
		final normal = [];
		var t = 0;
		while (t < n) {
			final ax = pos[t * 3], ay = pos[t * 3 + 1], az = pos[t * 3 + 2];
			final bx = pos[t * 3 + 3] - ax, by = pos[t * 3 + 4] - ay, bz = pos[t * 3 + 5] - az;
			final cx = pos[t * 3 + 6] - ax, cy = pos[t * 3 + 7] - ay, cz = pos[t * 3 + 8] - az;
			var nx = by * cz - bz * cy, ny = bz * cx - bx * cz, nz = bx * cy - by * cx;
			final l = Math.sqrt(nx * nx + ny * ny + nz * nz);
			if (l > 0) {
				nx /= l;
				ny /= l;
				nz /= l;
			} else {
				nx = 0;
				ny = 0;
				nz = 1;
			}
			for (_ in 0...3) {
				normal.push(nx);
				normal.push(ny);
				normal.push(nz);
			}
			t += 3;
		}
		p.uv = spread(p.uv, 2);
		p.uv2 = spread(p.uv2, 2);
		p.color = spread(p.color, p.colorSize);
		p.weights = spread(p.weights, 4);
		p.joints = spreadInts(p.joints, 4);
		p.pos = pos;
		p.normal = normal;
		p.tris = [for (i in 0...n) i];
	}

	/** Tangents from the UVs, summed over each vertex's triangles (w: which way the bitangent goes). **/
	static function makeTangents(p:Part):Array<Float> {
		final count = p.count;
		final tan = [for (_ in 0...count * 3) 0.0];
		final bit = [for (_ in 0...count * 3) 0.0];
		if (p.uv != null) {
			var t = 0;
			while (t + 2 < p.tris.length) {
				final a = p.tris[t], b = p.tris[t + 1], c = p.tris[t + 2];
				final e1x = p.pos[b * 3] - p.pos[a * 3], e1y = p.pos[b * 3 + 1] - p.pos[a * 3 + 1], e1z = p.pos[b * 3 + 2] - p.pos[a * 3 + 2];
				final e2x = p.pos[c * 3] - p.pos[a * 3], e2y = p.pos[c * 3 + 1] - p.pos[a * 3 + 1], e2z = p.pos[c * 3 + 2] - p.pos[a * 3 + 2];
				final du1 = p.uv[b * 2] - p.uv[a * 2], dv1 = p.uv[b * 2 + 1] - p.uv[a * 2 + 1];
				final du2 = p.uv[c * 2] - p.uv[a * 2], dv2 = p.uv[c * 2 + 1] - p.uv[a * 2 + 1];
				final den = du1 * dv2 - du2 * dv1;
				if (den != 0) {
					final r = 1 / den;
					final tx = (e1x * dv2 - e2x * dv1) * r, ty = (e1y * dv2 - e2y * dv1) * r, tz = (e1z * dv2 - e2z * dv1) * r;
					final bx = (e2x * du1 - e1x * du2) * r, by = (e2y * du1 - e1y * du2) * r, bz = (e2z * du1 - e1z * du2) * r;
					for (v in [a, b, c]) {
						tan[v * 3] += tx;
						tan[v * 3 + 1] += ty;
						tan[v * 3 + 2] += tz;
						bit[v * 3] += bx;
						bit[v * 3 + 1] += by;
						bit[v * 3 + 2] += bz;
					}
				}
				t += 3;
			}
		}
		final out = [];
		for (v in 0...count) {
			final nx = p.normal[v * 3], ny = p.normal[v * 3 + 1], nz = p.normal[v * 3 + 2];
			var tx = tan[v * 3], ty = tan[v * 3 + 1], tz = tan[v * 3 + 2];
			// Gram-Schmidt against the normal.
			final dot = nx * tx + ny * ty + nz * tz;
			tx -= nx * dot;
			ty -= ny * dot;
			tz -= nz * dot;
			var l = Math.sqrt(tx * tx + ty * ty + tz * tz);
			if (l < 1e-12) {
				// Any direction across the normal.
				if (Math.abs(nx) < 0.9) {
					tx = 0;
					ty = -nz;
					tz = ny;
				} else {
					tx = nz;
					ty = 0;
					tz = -nx;
				}
				l = Math.sqrt(tx * tx + ty * ty + tz * tz);
			}
			tx /= l;
			ty /= l;
			tz /= l;
			// w: is cross(n, t) the bitangent's way, or against it?
			final cx = ny * tz - nz * ty, cy = nz * tx - nx * tz, cz = nx * ty - ny * tx;
			final w = (cx * bit[v * 3] + cy * bit[v * 3 + 1] + cz * bit[v * 3 + 2]) < 0 ? -1.0 : 1.0;
			out.push(tx);
			out.push(ty);
			out.push(tz);
			out.push(w);
		}
		return out;
	}

	function buildGeometry(parts:Array<{mesh:Int, skin:Int}>, sk:Null<Skeleton>, mirrored:Bool):{geom:Int, materials:Array<Int>} {
		final key = (sk != null ? "skeleton" + skeletons.indexOf(sk) : "mesh" + parts[0].mesh) + (mirrored ? "m" : "");
		final cached = geometryCache.get(key);
		if (cached != null)
			return cached;

		final meshes = g.root.meshes;
		// Normal maps need tangents: decided over every primitive first, so all share one format.
		var needTangents = false;
		for (pt in parts) {
			if (meshes == null || pt.mesh < 0 || pt.mesh >= meshes.length)
				fail('a node uses mesh ${pt.mesh}, which does not exist.');
			for (prim in meshes[pt.mesh].primitives) {
				final mi = material(prim.material);
				if (extraMaterials[mi].normalTexture != null)
					needTangents = true;
			}
		}
		final list:Array<Part> = [];
		for (pt in parts)
			for (prim in meshes[pt.mesh].primitives) {
				final p = readPart(prim, pt.mesh, pt.skin, needTangents);
				if (p != null)
					list.push(p);
			}

		var hasUV = false, hasUV2 = false, hasColor = false;
		for (p in list) {
			if (p.uv != null || extraMaterials[p.material].baseColorTexture != null)
				hasUV = true;
			if (p.uv2 != null)
				hasUV2 = true;
			if (p.color != null) {
				hasColor = true;
				extraMaterials[p.material].vertexColor = true;
			}
		}
		final skinned = sk != null;

		final inputs = [new hxd.BufferFormat.BufferInput("position", DVec3), new hxd.BufferFormat.BufferInput("normal", DVec3)];
		if (needTangents)
			inputs.push(new hxd.BufferFormat.BufferInput("tangent", DVec3));
		if (hasUV)
			inputs.push(new hxd.BufferFormat.BufferInput("uv", DVec2));
		if (hasUV2)
			inputs.push(new hxd.BufferFormat.BufferInput("uv2", DVec2));
		if (hasColor)
			inputs.push(new hxd.BufferFormat.BufferInput("color", DVec3));
		if (skinned) {
			inputs.push(new hxd.BufferFormat.BufferInput("weights", DVec3));
			inputs.push(new hxd.BufferFormat.BufferInput("indexes", DBytes4));
		}

		final geom = new HGeometry();
		geom.vertexFormat = hxd.BufferFormat.make(inputs);
		geom.bounds = new h3d.col.Bounds();
		if (skinned)
			geom.props = [FourBonesByVertex];

		var vertexCount = 0;
		for (p in list)
			vertexCount += p.count;
		geom.vertexCount = vertexCount;

		geom.vertexPosition = out.length;
		for (p in list) {
			final bindOf = skinned ? sk.bindOfSkin.get(p.skin) : null;
			for (v in 0...p.count) {
				final x = p.pos[v * 3], y = p.pos[v * 3 + 1], z = p.pos[v * 3 + 2];
				final hx = Mat.hx(x, y, z), hy = Mat.hy(x, y, z), hz = Mat.hz(x, y, z);
				f(hx);
				f(hy);
				f(hz);
				geom.bounds.addPos(hx, hy, hz);
				var nx = p.normal[v * 3], ny = p.normal[v * 3 + 1], nz = p.normal[v * 3 + 2];
				final nl = Math.sqrt(nx * nx + ny * ny + nz * nz);
				if (nl > 0) {
					nx /= nl;
					ny /= nl;
					nz /= nl;
				}
				f(Mat.hx(nx, ny, nz));
				f(Mat.hy(nx, ny, nz));
				f(Mat.hz(nx, ny, nz));
				if (needTangents) {
					final tx = p.tangent[v * 4], ty = p.tangent[v * 4 + 1], tz = p.tangent[v * 4 + 2], tw = p.tangent[v * 4 + 3];
					// Heaps: a tangent half as long has its bitangent the other way (NormalMap.hx).
					// The axis change mirrors, which turns cross(n, t) round, and Heaps' shader
					// negates w, which turns it back: glTF's w carries over.
					final k = tw < 0 ? 0.5 : 1.0;
					f(Mat.hx(tx, ty, tz) * k);
					f(Mat.hy(tx, ty, tz) * k);
					f(Mat.hz(tx, ty, tz) * k);
				}
				if (hasUV) {
					f(p.uv == null ? 0 : p.uv[v * 2]);
					f(p.uv == null ? 0 : p.uv[v * 2 + 1]);
				}
				if (hasUV2) {
					f(p.uv2 == null ? 0 : p.uv2[v * 2]);
					f(p.uv2 == null ? 0 : p.uv2[v * 2 + 1]);
				}
				if (hasColor) {
					for (k in 0...3)
						f(p.color == null ? 1 : p.color[v * p.colorSize + k]);
				}
				if (skinned) {
					if (p.weights == null) {
						f(1);
						f(0);
						f(0);
						out.writeInt32(bindOf[0]);
					} else {
						f(p.weights[v * 4]);
						f(p.weights[v * 4 + 1]);
						f(p.weights[v * 4 + 2]);
						var packed = 0;
						for (k in 0...4)
							packed |= (bindOf[p.joints[v * 4 + k]] & 0xFF) << (8 * k);
						out.writeInt32(packed);
					}
				}
			}
		}
		if (geom.bounds.isEmpty())
			geom.bounds.addPos(0, 0, 0);

		// Triangles by material, the winding turned for Heaps' mirrored space (and back again for a
		// mirrored instance, whose transform turns it once more).
		final slots:Array<Int> = [];
		final slotTris:Array<Array<Int>> = [];
		var base = 0;
		for (p in list) {
			var s = slots.indexOf(p.material);
			if (s < 0) {
				s = slots.length;
				slots.push(p.material);
				slotTris.push([]);
			}
			final tris = slotTris[s];
			var t = 0;
			while (t + 2 < p.tris.length) {
				tris.push(base + p.tris[t]);
				if (mirrored) {
					tris.push(base + p.tris[t + 1]);
					tris.push(base + p.tris[t + 2]);
				} else {
					tris.push(base + p.tris[t + 2]);
					tris.push(base + p.tris[t + 1]);
				}
				t += 3;
			}
			base += p.count;
		}
		if (slots.length == 0) {
			// Nothing drawable (points or lines only): one empty slot keeps the model valid.
			slots.push(material(null));
			slotTris.push([]);
		}
		geom.indexCounts = [for (t in slotTris) t.length];
		geom.indexPosition = out.length;
		final small = vertexCount <= 0x10000;
		for (t in slotTris)
			for (i in t)
				if (small)
					out.writeUInt16(i);
				else
					out.writeInt32(i);

		final gi = d.geometries.length;
		d.geometries.push(geom);
		final r = {geom: gi, materials: slots};
		geometryCache.set(key, r);
		return r;
	}

	inline function f(v:Float) {
		out.writeFloat(v == 0 ? 0 : v);
	}

	// ---- Animations ----

	function emitAnimations() {
		final anims = g.root.animations;
		if (anims == null)
			return;
		// Every animation carries every joint and every node any animation moves, at rest where it
		// does not move them: Heaps leaves an object where the last animation put it, so a walk then
		// an idle that moves only the arms would keep the walk's legs.
		everMoved = [];
		for (sk in skeletons)
			for (n in sk.nodes)
				everMoved.set(n, true);
		for (a in anims)
			for (c in a.channels)
				if (c.target != null && c.target.node != null && c.target.node >= 0 && c.target.node < nodes.length && inScene[c.target.node]
					&& c.target.path != "weights")
					everMoved.set(c.target.node, true);
		final animNames = new Map<String, Bool>();
		for (ai => a in anims) {
			var n = a.name == null || a.name == "" ? "animation" + ai : asciiName(a.name);
			var k = 2;
			final base = n;
			while (animNames.exists(n))
				n = base + "_" + k++;
			animNames.set(n, true);
			emitAnimation(a, n, ai);
		}
	}

	function emitAnimation(a:hxd.fmt.gltf.Data.Animation, animName:String, ai:Int) {
		final targets = new Map<Int, Array<{path:String, times:Array<Float>, values:Array<Float>, interp:String}>>();
		var duration = 0.0;
		for (c in a.channels) {
			if (c.target == null || c.target.node == null)
				continue;
			final node = c.target.node;
			if (node < 0 || node >= nodes.length)
				fail('animation $ai moves node $node, which does not exist.');
			if (c.target.path == "weights") {
				warn('Morph target weights are animated; that is not converted yet.');
				continue;
			}
			if (c.target.path != "translation" && c.target.path != "rotation" && c.target.path != "scale") {
				warn('Animation $ai animates ${c.target.path}, which is not converted.');
				continue;
			}
			if (!inScene[node])
				continue;
			if (c.sampler < 0 || c.sampler >= a.samplers.length)
				fail('animation $ai has a channel with sampler ${c.sampler}, which does not exist.');
			final s = a.samplers[c.sampler];
			final times = Accessors.floats(g, s.input);
			final values = Accessors.floats(g, s.output);
			final interp = s.interpolation == null ? "LINEAR" : s.interpolation;
			final size = c.target.path == "rotation" ? 4 : 3;
			final per = interp == "CUBICSPLINE" ? 3 : 1;
			if (values.length < times.length * size * per)
				fail('animation $ai has fewer values than times in sampler ${c.sampler}.');
			for (i in 1...times.length)
				if (times[i] < times[i - 1])
					fail('animation $ai has times out of order in sampler ${c.sampler}.');
			if (times.length > 0 && times[times.length - 1] > duration)
				duration = times[times.length - 1];
			var list = targets.get(node);
			if (list == null) {
				list = [];
				targets.set(node, list);
			}
			list.push({path: c.target.path, times: times, values: values, interp: interp});
		}

		var moves = false;
		for (n in targets.keys())
			if (skeletonOf[n] >= 0 || nodeModel[n] >= 0)
				moves = true;
		if (!moves) {
			warn('Animation $ai moves nothing that is converted; it is left out.');
			return;
		}
		final frames = Std.int(Math.max(1, Math.round(duration * sampling) + 1));

		final objects:Array<{name:String, node:Int, single:Bool}> = [];
		final nodeList = [for (n in everMoved.keys()) n];
		nodeList.sort((x, y) -> x - y);
		for (n in nodeList) {
			final single = frames == 1 || !targets.exists(n);
			if (skeletonOf[n] >= 0)
				objects.push({name: nodeName[n], node: n, single: single});
			else if (nodeModel[n] >= 0)
				objects.push({name: d.models[nodeModel[n]].name, node: n, single: single});
			// else: a skinned mesh's node, whose transform glTF says is not used.
		}
		final ha = new HAnimation();
		ha.name = animName;
		ha.frames = frames;
		ha.sampling = sampling;
		ha.speed = 1;
		ha.loop = true;
		ha.objects = [];
		ha.dataPosition = out.length;
		for (o in objects) {
			final ho = new HAnimationObject();
			ho.name = o.name;
			ho.flags = new haxe.EnumFlags();
			ho.flags.set(HasPosition);
			ho.flags.set(HasRotation);
			ho.flags.set(HasScale);
			if (o.single)
				ho.flags.set(SingleFrame);
			ho.props = [];
			ha.objects.push(ho);
		}
		// Heaps reads the objects held still first, then each frame of the ones that move.
		for (o in objects)
			if (o.single)
				writePose(o.node, targets.get(o.node), 0);
		for (fi in 0...frames) {
			final t = Math.min(fi / sampling, duration);
			for (o in objects)
				if (!o.single)
					writePose(o.node, targets.get(o.node), t);
		}
		d.animations.push(ha);
	}

	var everMoved:Map<Int, Bool>;

	/** A node's pose at time `t` (at rest where `channels` say nothing), as HMD's 9 numbers. **/
	function writePose(node:Int, channels:Null<Array<{path:String, times:Array<Float>, values:Array<Float>, interp:String}>>, t:Float) {
		final rest = restTRS(node);
		var tr = rest.t, rot = rest.r, sc = rest.s;
		if (channels != null)
			for (ch in channels) {
				final v = sample(ch.times, ch.values, ch.path == "rotation" ? 4 : 3, ch.interp, t, ch.path == "rotation");
				if (v == null)
					continue;
				switch ch.path {
					case "translation": tr = v;
					case "rotation": rot = v;
					case "scale": sc = v;
					default:
				}
			}
		var local = Mat.fromTRS(tr, normQuat(rot), sc);
		if (fold[node] != null)
			local = Mat.mul(fold[node], local);
		final p = local.toHeapsSpace().toPosition();
		f(p.x);
		f(p.y);
		f(p.z);
		f(p.qx);
		f(p.qy);
		f(p.qz);
		f(p.sx);
		f(p.sy);
		f(p.sz);
	}

	/** A sampler's value at time `t`. **/
	static function sample(times:Array<Float>, values:Array<Float>, n:Int, interp:String, t:Float, isRotation:Bool):Null<Array<Float>> {
		final count = times.length;
		if (count == 0)
			return null;
		final cubic = interp == "CUBICSPLINE";
		inline function at(k:Int):Array<Float> {
			final o = cubic ? (k * 3 + 1) * n : k * n;
			return values.slice(o, o + n);
		}
		if (t <= times[0])
			return at(0);
		if (t >= times[count - 1])
			return at(count - 1);
		var lo = 0, hi = count - 1;
		while (hi - lo > 1) {
			final mid = (lo + hi) >> 1;
			if (times[mid] <= t)
				lo = mid;
			else
				hi = mid;
		}
		final t0 = times[lo], t1 = times[hi];
		final dt = t1 - t0;
		final s = dt <= 0 ? 0.0 : (t - t0) / dt;
		switch interp {
			case "STEP":
				return at(lo);
			case "CUBICSPLINE":
				final p0 = at(lo), p1 = at(hi);
				final m0o = (lo * 3 + 2) * n, m1o = (hi * 3) * n;
				final s2 = s * s, s3 = s2 * s;
				final h00 = 2 * s3 - 3 * s2 + 1, h10 = s3 - 2 * s2 + s, h01 = -2 * s3 + 3 * s2, h11 = s3 - s2;
				final r = [for (k in 0...n) h00 * p0[k] + h10 * dt * values[m0o + k] + h01 * p1[k] + h11 * dt * values[m1o + k]];
				return isRotation ? normQuat(r) : r;
			default:
				final a = at(lo), b = at(hi);
				if (isRotation)
					return slerp(a, b, s);
				return [for (k in 0...n) a[k] + (b[k] - a[k]) * s];
		}
	}

	static function slerp(a:Array<Float>, b:Array<Float>, s:Float):Array<Float> {
		var dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
		var bb = b;
		if (dot < 0) {
			dot = -dot;
			bb = [-b[0], -b[1], -b[2], -b[3]];
		}
		if (dot > 0.9995)
			return normQuat([for (k in 0...4) a[k] + (bb[k] - a[k]) * s]);
		final th = Math.acos(dot);
		final sn = Math.sin(th);
		final wa = Math.sin((1 - s) * th) / sn, wb = Math.sin(s * th) / sn;
		return [for (k in 0...4) a[k] * wa + bb[k] * wb];
	}
}
