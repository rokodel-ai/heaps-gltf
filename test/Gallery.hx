import haxe.io.Bytes;
import hxd.fmt.gltf.GltfModel;
import js.lib.Promise;

typedef Files = {main:Bytes, files:Map<String, Bytes>};

/**
	What to draw off screen: the model at each of `times` (seconds, every animation playing), as
	`size`² PNGs on `background`.
**/
typedef Capture = {url:String, camera:Null<Array<Float>>, background:Int, size:Int, times:Array<Float>, first:Bool, look:Look, done:Dynamic->Void};

/** How bright the light is: exposure (stops), environment and sun strength. **/
/** `studio`: lit by the studio photograph (`test/web/env/`), not the plain grey; `sunDir`: where the sun shines. **/
typedef Look = {exposure:Float, env:Float, sun:Float, ?filmic:Bool, ?studio:Bool, ?sunDir:Array<Float>};

/**
	The test files in a browser, each beside its reference image: the renderer behind
	`test/web/gallery.html` (`node tools/run.mjs web`). It draws with Heaps' PBR renderer under its
	grey environment and a sun, as glTF's own viewers light a model, and gives the page `window.heapsGltf`:

	- `capture(url, camera, background, size, times, first, look)`: the model drawn off screen at
	  each time, as PNG data URLs (or the refusal); a card's picture is one at time 0;
	- `show(url, camera, background, first, look)`: the model in the live view (orbit with the
	  mouse), its animations, their length and its morph targets;
	- `setLook(name, exposure, env, sun)`: change one of the lights, "still", "animated" or "samples";
	- `setStudio(rotation, name, sunX, sunY, sunZ)`: turn the studio photograph, and point a look's sun;
	- `play(which)`: null for the rest pose, "*" for every animation at once, or one by name;
	- `pause(paused)`, `setTime(seconds)`, `time()`, `setMorph(target, index, weight)`.

	`camera` is the Asset Generator's camera position in glTF space (it looks at the origin), or null
	to frame the model from glTF's front, a little from above, as the render test does.
**/
class Gallery extends hxd.App {
	final files = new Map<String, Promise<Files>>();
	final cache = new Map<String, Files>();
	final jobs:Array<Capture> = [];
	var controller:h3d.scene.CameraController;
	var live:Null<{url:String, obj:h3d.scene.Object, model:GltfModel}> = null;
	var clock:Null<Clock> = null;
	var now = 0.0;
	var paused = false;
	var offscreen:h3d.scene.Scene;

	static function main() {
		h3d.mat.PbrMaterialSetup.set();
		new Gallery();
	}

	override function init() {
		setUp(s3d);
		offscreen = new h3d.scene.Scene();
		setUp(offscreen);
		controller = new h3d.scene.CameraController(s3d);
		final api:Dynamic = {};
		api.capture = (url:String, camera:Null<Array<Float>>, background:Int, size:Int, times:Array<Float>, first:Bool, look:String) -> new Promise((ok, _) -> getFiles(url).then(f -> {
			jobs.push({url: url, camera: camera, background: background, size: size, times: times, first: first == true, look: lookOf(look), done: ok});
			return null;
		}, e -> ok({error: 'could not be fetched: $e'})));
		api.show = (url:String, camera:Null<Array<Float>>, background:Int, first:Bool, look:String) -> getFiles(url).then(f -> show(url, f, camera, background, first, lookOf(look)));
		api.play = (which:Null<String>) -> play(which);
		api.pause = (p:Bool) -> paused = p;
		api.setTime = (t:Float) -> {
			now = t;
			if (clock != null)
				clock.at(now);
		};
		api.time = () -> now;
		api.setMorph = (target:Int, index:Int, w:Float) -> {
			final m = morphs()[target];
			if (m != null)
				m.setWeight(index, w);
		};
		api.setLook = (name:String, exposure:Float, envPower:Float, sunPower:Float) -> {
			final l = lookOf(name);
			l.exposure = exposure;
			l.env = envPower;
			l.sun = sunPower;
			if (liveLook == null)
				return;
			applyLook(s3d, liveLook, live != null && live.model.lights().length > 0);
			engine.backgroundColor = sky(liveBackground, liveLook);
		};
		// For finding a look: the studio photograph's turn (radians) and a look's sun direction.
		api.setStudio = (rotation:Float, name:String, sunX:Float, sunY:Float, sunZ:Float) -> {
			studioRotation = rotation;
			if (studio != null)
				studio.rotation = rotation;
			lookOf(name).sunDir = [sunX, sunY, sunZ];
		};
		js.Lib.global.heapsGltf = api;
		loadStudio();
		js.Browser.document.dispatchEvent(new js.html.Event("heapsgltf-ready"));
	}

	/** Measured against the Asset Generator's references, in the middle of the picture: its still
		pictures (Material_01, a white plate, comes out as bright) and its animated ones, drawn under
		a dimmer light (Animation_Node_00's orange). The sample models take the still one. **/
	final looks:Map<String, Look> = [
		"still" => {exposure: 0, env: 1.3, sun: 2.6},
		"animated" => {exposure: 0, env: 1.1, sun: 0.85},
		// The sample models' pictures come from viewers that tone map (Khronos' own: ACES) under a
		// studio photograph, so a bright surface is not clipped to white and a metal has something to
		// reflect. The sun comes from the upper left and the front: from the side alone, a panel
		// facing the camera went dark. Compared side by side: Duck's shading, the colours of
		// TextureCoordinateTest and BoxVertexColors (no metallic value, so metal, lit by the studio).
		"samples" => {exposure: -0.3, env: 0.8, sun: 2.0, filmic: true, studio: true, sunDir: [-0.45, 0.6, -0.65]},
	];

	/** The studio photograph as an environment, once it has loaded; captures wait for it. **/
	var studio:Null<h3d.scene.pbr.Environment> = null;

	var studioLoading = true;

	/** How far the studio photograph is turned about the vertical, in radians: of four quarter
		turns, half way round lit the samples most like their pictures. **/
	var studioRotation = Math.PI;

	/** Each scene's plain grey environment. **/
	final neutral:Map<h3d.scene.Scene, h3d.scene.pbr.Environment> = [];

	function loadStudio() {
		js.Browser.window.fetch("env/studio_small_09_1k.hdr").then(r -> {
			if (!r.ok)
				throw 'status ${r.status}';
			return r.arrayBuffer();
		}).then(buf -> {
			final pixels = hxd.res.Any.fromBytes("studio.hdr", Bytes.ofData(buf)).toImage().getPixels();
			final env = new h3d.scene.pbr.Environment(h3d.mat.Texture.fromPixels(pixels), 64, 256, 10);
			env.compute();
			env.rotation = studioRotation;
			studio = env;
			studioLoading = false;
			if (liveLook != null)
				applyLook(s3d, liveLook, live != null && live.model.lights().length > 0);
		}).catchError(e -> {
			js.Browser.console.warn('The studio light could not be loaded ($e): the plain grey one is used.');
			studioLoading = false;
		});
	}

	function lookOf(name:Null<String>):Look {
		return looks.exists(name) ? looks.get(name) : looks.get("still");
	}

	var liveLook:Null<Look>;

	/** The sky is the background colour; one light from above and the front, beside the environment's. **/
	function setUp(scene:h3d.scene.Scene) {
		final r = Std.downcast(scene.renderer, h3d.scene.pbr.Renderer);
		if (r != null) {
			r.skyMode = Background;
			r.env = neutralEnv();
			neutral.set(scene, r.env);
		}
		new h3d.scene.pbr.DirLight(new h3d.Vector(SUN[0], SUN[1], SUN[2]), scene);
		applyLook(scene, lookOf("still"));
	}

	/** Heaps' own environment is green below the horizon, which tints every model: this one is grey,
		brightest overhead, a floor's grey below. **/
	static function neutralEnv():h3d.scene.pbr.Environment {
		// One for each scene: the power is the environment's.
		final w = 128, h = 64;
		final px = hxd.Pixels.alloc(w, h, RGBA);
		for (y in 0...h) {
			// Row 0 looks straight up, the last row straight down.
			final up = Math.sin((0.5 - (y + 0.5) / h) * Math.PI);
			// A studio: bright overhead, a mid grey horizon (what a metal facing the camera shows), a darker floor.
			final l = up >= 0 ? 150 + 105 * Math.pow(up, 0.6) : 150 - 60 * Math.sqrt(-up);
			final v = Std.int(l);
			for (x in 0...w)
				px.setPixel(x, y, 0xff000000 | (v << 16) | (v << 8) | v);
		}
		final env = new h3d.scene.pbr.Environment(h3d.mat.Texture.fromPixels(px), 32, 128, 8);
		env.compute();
		return env;
	}

	/** The sky colour that comes out as the background colour asked for: the PBR renderer squares a
		sky colour, multiplies it by e^exposure, tone maps it (a clamp, or the filmic curve) and takes
		the square root, so the colour given is that undone. **/
	function sky(color:Int, look:Look):Int {
		final e = Math.exp(look.exposure);
		function ch(shift:Int) {
			final t = ((color >> shift) & 0xff) / 255;
			// The value before tone mapping that comes out as t*t (the tone map's gamma 2 undone).
			var hdr = t * t;
			if (look.filmic == true) {
				var lo = 0.0, hi = 64.0;
				for (_ in 0...40) {
					final mid = (lo + hi) / 2;
					if (filmic(mid) < t * t)
						lo = mid;
					else
						hi = mid;
				}
				hdr = lo;
			}
			final c = Math.sqrt(hdr / e);
			return Std.int(Math.min(255, Math.round(c * 255))) << shift;
		}
		return (color & 0xff000000) | ch(16) | ch(8) | ch(0);
	}

	/** Heaps' filmic tone map (ACES, fitted), with its default constants. **/
	static function filmic(x:Float):Float {
		return Math.min(1, Math.max(0, (x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)));
	}

	var liveBackground = 0xff000000;

	/** The sun of the Asset Generator's looks: from above and the front, a little from the right. **/
	static final SUN = [-0.5, 0.4, -1.0];

	/** The environment under a model's own lights: what glTF's viewers show is mostly those lights. **/
	static final OWN_LIGHTS_ENV = 0.25;

	/**
		`ownLights`: the model brings its lights (KHR_lights_punctual): the gallery's sun is off and its
		environment dimmed.
	**/
	function applyLook(scene:h3d.scene.Scene, look:Look, ownLights = false) {
		final r = Std.downcast(scene.renderer, h3d.scene.pbr.Renderer);
		if (r != null) {
			r.exposure = look.exposure;
			r.toneMode = look.filmic == true ? Filmic : Linear;
			r.env = look.studio == true && studio != null ? studio : neutral.get(scene);
			if (r.env != null)
				r.env.power = ownLights ? look.env * OWN_LIGHTS_ENV : look.env;
		}
		for (c in scene)
			if (Std.isOfType(c, h3d.scene.pbr.DirLight)) {
				final sun:h3d.scene.pbr.DirLight = cast c;
				sun.power = ownLights ? 0 : look.sun;
				final d = look.sunDir ?? SUN;
				sun.setDirection(new h3d.Vector(d[0], d[1], d[2]));
			}
	}

	function convert(url:String, f:Files):GltfModel {
		return GltfModel.fromBytes(url.split("/").pop(), f.main, p -> f.files.get(p));
	}

	// ---- The live view ----

	/** `first`: play the first animation, as the Asset Generator's viewer does; else every one. **/
	function show(url:String, f:Files, camera:Null<Array<Float>>, background:Int, first:Bool, look:Look):Dynamic {
		if (live != null) {
			live.obj.remove();
			live = null;
			clock = null;
		}
		liveBackground = background;
		liveLook = look;
		engine.backgroundColor = sky(background, look);
		var model:GltfModel;
		try {
			model = convert(url, f);
		} catch (e:haxe.Exception) {
			applyLook(s3d, look);
			return {error: e.message};
		}
		applyLook(s3d, look, model.lights().length > 0);
		final obj = model.makeObject();
		s3d.addChild(obj);
		live = {url: url, obj: obj, model: model};
		frame(s3d.camera, obj, camera);
		// The controller's own near plane is at least 0.1: a model a few centimetres across (BoomBox)
		// would be cut away whole. The planes are frame's, for the model's size, and so is the zoom.
		final cam = s3d.camera;
		final dist = cam.pos.sub(cam.target).length();
		cam.zNear = dist * 0.005;
		cam.zFar = dist * 100;
		controller.lockZPlanes = true;
		controller.minDistance = dist * 0.02;
		controller.loadFromCamera();
		final names = model.animationNames();
		now = 0;
		paused = false;
		if (names.length > 0)
			play(first ? names[0] : "*");
		return {
			warnings: model.warnings.concat(hxd.fmt.gltf.GltfModel.GltfLibrary.warnings.splice(0, hxd.fmt.gltf.GltfModel.GltfLibrary.warnings.length)),
			animations: names,
			duration: clock == null ? 0 : clock.duration,
			morphs: [for (m in morphs()) {names: m.targetNames, weights: m.weights}]
		};
	}

	function morphs():Array<hxd.fmt.gltf.Morph.MorphModel> {
		if (live == null)
			return [];
		final out = [];
		function walk(o:h3d.scene.Object) {
			final m = GltfModel.morphOf(o);
			if (m != null && out.indexOf(m) < 0)
				out.push(m);
			for (c in o)
				walk(c);
		}
		walk(live.obj);
		return out;
	}

	/** Null: the rest pose (the object made again). "*": every animation. Else the one named. **/
	function play(which:Null<String>):Float {
		if (live == null)
			return 0;
		final obj = live.model.makeObject();
		s3d.addChild(obj);
		live.obj.remove();
		live.obj = obj;
		final names = live.model.animationNames();
		clock = which == null ? null : new Clock(live.model, obj, which == "*" ? names : [which]);
		if (clock != null)
			clock.at(now);
		return clock == null ? 0 : clock.duration;
	}

	override function update(dt:Float) {
		if (clock == null || paused)
			return;
		now += dt;
		if (clock.duration > 0)
			now %= clock.duration;
		clock.at(now);
	}

	/** A glTF camera position looking at the origin, or the model's bounds seen from its front. **/
	static function frame(cam:h3d.Camera, obj:h3d.scene.Object, camera:Null<Array<Float>>) {
		cam.up.set(0, 0, 1);
		if (camera != null) {
			// glTF (x, y, z) is Heaps (z, -x, y). The generator's viewer sees 0.8 radians up and down.
			cam.fovY = 0.8 * 180 / Math.PI;
			cam.pos.set(camera[2], -camera[0], camera[1]);
			cam.target.set(0, 0, 0);
			final d = cam.pos.length();
			cam.zNear = d * 0.01;
			cam.zFar = d * 100;
			return;
		}
		final b = obj.getBounds();
		final c = b.getCenter();
		final radius = Math.max(b.getSize().length() / 2, 1e-6);
		cam.fovY = 30;
		final dist = radius / Math.tan(cam.fovY * Math.PI / 360) * 1.05;
		final dir = new h3d.Vector(1, 0, 0.25);
		dir.normalize();
		cam.target.set(c.x, c.y, c.z);
		cam.pos.set(c.x + dir.x * dist, c.y + dir.y * dist, c.z + dir.z * dist);
		cam.zNear = dist * 0.01;
		cam.zFar = dist * 10;
	}

	// ---- Captures: one model at a time, off screen ----

	/** The capture being made: its model is drawn once its images have decoded. **/
	var current:Null<{job:Capture, model:GltfModel, obj:h3d.scene.Object, frames:Int}> = null;

	override function render(e:h3d.Engine) {
		// The studio environment is the live view's and the captures': set it back for the live view.
		if (liveLook != null)
			applyLook(s3d, liveLook, live != null && live.model.lights().length > 0);
		if (current == null && jobs.length > 0 && !studioLoading) {
			final job = jobs.shift();
			try {
				// Queued once its files were in: they are in the cache.
				final model = convert(job.url, cache.get(job.url));
				final obj = model.makeObject();
				offscreen.addChild(obj);
				current = {job: job, model: model, obj: obj, frames: 0};
			} catch (err:haxe.Exception) {
				job.done({error: err.message});
			}
		}
		if (current != null) {
			// A browser decodes images after they are given: wait for them (3 s at most).
			final loading = [for (t in current.model.library.texturesMade()) if (t.flags.has(Loading)) t].length > 0;
			if (!loading || ++current.frames > 180) {
				final c = current;
				current = null;
				var result:Dynamic;
				try {
					result = draw(e, c.job, c.model, c.obj);
				} catch (err:haxe.Exception) {
					result = {error: err.message};
				}
				c.obj.remove();
				c.job.done(result);
			}
		}
		super.render(e);
	}

	function draw(engine:h3d.Engine, job:Capture, model:GltfModel, obj:h3d.scene.Object):Dynamic {
		final names = model.animationNames();
		final clock = names.length == 0 ? null : new Clock(model, obj, job.first ? [names[0]] : names);
		// The first frame's pose, for the camera to frame.
		if (clock != null)
			clock.at(0);
		frame(offscreen.camera, obj, job.camera);
		offscreen.camera.screenRatio = 1;
		final size = job.size;
		final target = new h3d.mat.Texture(size, size, [Target]);
		target.depthBuffer = new h3d.mat.Texture(size, size, null, Depth24Stencil8);
		final old = engine.backgroundColor;
		applyLook(offscreen, job.look, model.lights().length > 0);
		engine.backgroundColor = sky(job.background, job.look);
		final pngs = [];
		// A skinned model draws nothing the first time it is drawn (Heaps): draw it once unseen.
		engine.pushTarget(target);
		offscreen.render(engine);
		engine.popTarget();
		for (t in job.times) {
			if (clock != null)
				clock.at(t);
			engine.pushTarget(target);
			engine.clear(sky(job.background, job.look), 1);
			offscreen.render(engine);
			engine.popTarget();
			pngs.push(png(target.capturePixels(), size));
		}
		engine.backgroundColor = old;
		target.depthBuffer.dispose();
		target.dispose();
		return {
			pngs: pngs,
			warnings: model.warnings.concat(hxd.fmt.gltf.GltfModel.GltfLibrary.warnings.splice(0, hxd.fmt.gltf.GltfModel.GltfLibrary.warnings.length)),
			animations: names,
			duration: clock == null ? 0 : clock.duration
		};
	}

	static function png(px:hxd.Pixels, size:Int):String {
		px.convert(RGBA);
		final canvas = js.Browser.document.createCanvasElement();
		canvas.width = size;
		canvas.height = size;
		final ctx = canvas.getContext2d();
		final bytes = px.bytes.getData();
		ctx.putImageData(new js.html.ImageData(new js.lib.Uint8ClampedArray(bytes, 0, size * size * 4), size, size), 0, 0);
		return canvas.toDataURL();
	}

	// ---- Files ----

	/** A model's file and, for a .gltf, the files it names (fetched once). **/
	function getFiles(url:String):Promise<Files> {
		var p = files.get(url);
		if (p == null) {
			p = fetchBytes(url).then(main -> {
				final named = new Map<String, Bytes>();
				final uris:Array<String> = [];
				if (StringTools.endsWith(url.toLowerCase(), ".gltf")) {
					try {
						final json:Dynamic = haxe.Json.parse(main.toString());
						for (list in [json.buffers, json.images])
							if (list != null)
								for (x in (list : Array<Dynamic>))
									if (x.uri != null && !StringTools.startsWith(x.uri, "data:"))
										uris.push(x.uri);
					} catch (e:Dynamic) {}
				}
				final base = url.substr(0, url.lastIndexOf("/") + 1);
				// A file that is missing is left out: the converter says what it lacks.
				return Promise.all([
					for (u in uris)
						fetchBytes(base + u).then(b -> named.set(StringTools.urlDecode(u), b), _ -> null)
				]).then(_ -> {
					final d = {main: main, files: named};
					cache.set(url, d);
					return d;
				});
			});
			files.set(url, p);
		}
		return p;
	}

	static function fetchBytes(url:String):Promise<Bytes> {
		return js.Browser.window.fetch(url).then(r -> {
			if (!r.ok)
				throw 'HTTP ${r.status}';
			return r.arrayBuffer();
		}).then(buf -> Bytes.ofData(buf));
	}
}

/**
	Animations played together on one clock, as glTF's viewers do: each at the same time, the
	clock going round at the longest one's end. A file's time 0 is its first frame.
**/
class Clock {
	final instances:Array<h3d.anim.Animation>;

	public final duration:Float;

	public function new(model:GltfModel, obj:h3d.scene.Object, names:Array<String>) {
		instances = [for (n in names) model.loadAnimation(n).createInstance(obj)];
		var d = 0.0;
		for (a in instances)
			d = Math.max(d, (a.frameCount - 1) / a.sampling);
		duration = d;
	}

	public function at(t:Float) {
		for (a in instances) {
			a.loop = false;
			a.setFrame(Math.min(t * a.sampling, a.frameCount - 1));
			a.sync();
		}
	}
}
