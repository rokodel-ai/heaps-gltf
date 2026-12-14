#!/usr/bin/env node
// The repo's tasks, run from its root:
//
//   node tools/run.mjs fetch     the Khronos test files into test/samples/ (once; ~300 MB)
//   node tools/run.mjs test      build and run every test (a window opens for a moment)
//   node tools/run.mjs cli       build the command-line converter, build/gltf2hmd.hl
//   node tools/run.mjs js        the converter on JavaScript (node) and HashLink: the same bytes for every file
//   node tools/run.mjs web       the test files in a browser, each beside its reference image, and the
//                                runtime check: serves http://127.0.0.1:8137/test/web/gallery.html
//   node tools/run.mjs site [dir] the gallery as static files to publish, in build/site/ (after test)
//   node tools/run.mjs all       fetch if needed, then cli, test and js
//
// `test --verbose` prints a line a file with its time. Exits non-zero when anything fails.

import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const [task = "test", ...rest] = process.argv.slice(2);

function run(cmd, args, env = {}) {
	const r = spawnSync(cmd, args, { cwd: root, stdio: "inherit", shell: process.platform === "win32", env: { ...process.env, ...env } });
	if (r.error) throw r.error;
	return r.status ?? 1;
}

function step(cmd, args, env) {
	const code = run(cmd, args, env);
	if (code !== 0) {
		console.error(`${cmd} ${args.join(" ")} failed (exit ${code})`);
		process.exit(code);
	}
}

function fetched() {
	return ["glTF-Asset-Generator", "glTF-Sample-Assets"].every((r) => existsSync(join(root, "test/samples", r, ".fetched")));
}

function fetch() {
	step("node", ["tools/fetch.mjs"]);
}

function test() {
	if (!fetched())
		console.warn("The Khronos test files are not fetched (node tools/run.mjs fetch): only the unit tests and test/assets run.");
	step("haxe", ["test/test.hxml"]);
	const verbose = rest.includes("--verbose") ? { HEAPS_GLTF_VERBOSE: "1" } : {};
	const code = run("hl", ["build/test.hl"], verbose);
	const report = join(root, "test/out/conformance.md");
	if (existsSync(report)) {
		const rows = readFileSync(report, "utf8").split("\n").filter((l) => l.startsWith("| ") && !l.startsWith("| File"));
		const count = (word) => rows.filter((l) => l.split("|")[2]?.trim().startsWith(word)).length;
		console.log(`\n${rows.length} files: ${count("matches")} match, ${count("refused, as it should be")} refused as they should be, ${count("differs")} differ, ${count("crashed")} crashed. Report: test/out/conformance.md`);
	}
	if (code !== 0) process.exit(code);
}

function cli() {
	step("haxe", ["tools/gltf2hmd.hxml"]);
}

// Every glTF file of the tests (the Khronos files and test/assets).
function gltfFiles() {
	const out = [];
	const walk = (dir) => {
		if (!existsSync(dir)) return;
		for (const name of readdirSync(dir).sort()) {
			const p = `${dir}/${name}`;
			if (statSync(p).isDirectory()) walk(p);
			else if (/\.(gltf|glb)$/i.test(name)) out.push(p);
		}
	};
	walk("test/samples");
	walk("test/assets");
	return out;
}

function js() {
	step("haxe", ["test/same-hl.hxml"]);
	step("haxe", ["test/same-js.hxml"]);
	const files = gltfFiles();
	writeFileSync(join(root, "build/same-list.txt"), files.join("\n"));
	for (const target of ["hl", "js"]) {
		rmSync(join(root, `build/same-${target}`), { recursive: true, force: true });
		mkdirSync(join(root, `build/same-${target}`), { recursive: true });
	}
	let started = Date.now();
	step("hl", ["build/same.hl", "build/same-list.txt", "build/same-hl"]);
	const hlTime = Date.now() - started;
	started = Date.now();
	step("node", ["build/same.js", "build/same-list.txt", "build/same-js"]);
	const jsTime = Date.now() - started;
	// The HMD and the tail's data byte for byte; the tail's JSON as what it says (HashLink writes
	// a field that is null, JavaScript leaves out one that is undefined: read back, the same; and
	// HashLink prints a number to 15 digits, JavaScript to 17; and orders an object's fields its own way).
	const dropNulls = (v) =>
		Array.isArray(v) ? v.map(dropNulls)
		: v && typeof v === "object" ? Object.fromEntries(Object.entries(v).sort(([a], [b]) => (a < b ? -1 : 1)).filter(([, x]) => x !== null).map(([k, x]) => [k, dropNulls(x)]))
		: typeof v === "number" ? Number(v.toPrecision(12))
		: v;
	const canonical = (b) => {
		if (b.length < 12 || b.subarray(b.length - 4).toString("latin1") !== "HGLX") return b.toString("base64");
		const jsonLength = b.readInt32LE(b.length - 12), total = b.readInt32LE(b.length - 8);
		const start = b.length - total;
		const json = JSON.stringify(dropNulls(JSON.parse(b.subarray(start, start + jsonLength).toString("utf8"))));
		return [b.subarray(0, start).toString("base64"), json, b.subarray(start + jsonLength, b.length - 12).toString("base64")].join("|");
	};
	const differ = [];
	for (const [n, file] of files.entries()) {
		const out = (target) => {
			for (const ext of ["hmd", "txt"]) {
				const p = join(root, `build/same-${target}/${n}.${ext}`);
				if (existsSync(p)) return ext + ":" + (ext === "hmd" ? canonical(readFileSync(p)) : readFileSync(p, "utf8"));
			}
			return "nothing";
		};
		if (out("hl") !== out("js")) differ.push(file);
	}
	console.log(`${files.length} files converted on HashLink (${hlTime} ms) and on node (${jsTime} ms): ${differ.length} differ.`);
	for (const f of differ) console.log(`  differs: ${f}`);
	if (differ.length > 0) process.exit(1);
}

// What the gallery shows: each sample model with its variants and screenshot, each Asset Generator
// file with its reference image and camera, and every file's line of test/out/conformance.md.
// A sample's screenshot folder can hold pictures of a failure or a diagram besides the model's own:
// screenshot.* first, then any not named for a failure.
function pickShot(shots) {
	const own = shots.find((f) => /^screenshot\./i.test(f));
	if (own) return own;
	return shots.find((f) => !/fail|incorrect|wrong|back-side|non-ignored|sample_/i.test(f)) ?? shots[0];
}

function galleryIndex() {
	const results = new Map();
	const report = join(root, "test/out/conformance.md");
	if (existsSync(report))
		for (const line of readFileSync(report, "utf8").split("\n")) {
			const cells = line.split("|").map((c) => c.trim());
			if (cells.length < 4 || cells[1] === "File" || cells[1].startsWith("---") || cells[1].includes("(maxBones")) continue;
			results.set(cells[1], { status: cells[2], notes: cells[3] });
		}
	const plain = /^(\d+ triangles|\d+ animations|skins drawn in \d+ parts)$/;
	const result = (key) => {
		const r = results.get(key);
		if (!r) return { status: null, notes: null, warnings: false };
		return { ...r, warnings: r.status === "matches" && r.notes.split("; ").some((n) => n && !plain.test(n)) };
	};
	const url = (p) => encodeURI(`/${p}`);
	const models = "test/samples/glTF-Sample-Assets/Models";
	const samples = [];
	if (existsSync(join(root, models)))
		for (const name of readdirSync(join(root, models)).sort((a, b) => a.localeCompare(b))) {
			const dir = `${models}/${name}`;
			if (!statSync(join(root, dir)).isDirectory()) continue;
			const shots = existsSync(join(root, dir, "screenshot")) ? readdirSync(join(root, dir, "screenshot")).filter((f) => /\.(png|jpe?g|gif)$/i.test(f)) : [];
			const variants = [];
			for (const v of readdirSync(join(root, dir)).sort()) {
				if (!v.startsWith("glTF") || !statSync(join(root, dir, v)).isDirectory()) continue;
				const file = readdirSync(join(root, dir, v)).find((f) => /\.(gltf|glb)$/i.test(f));
				if (file) variants.push({ variant: v, url: url(`${dir}/${v}/${file}`), ...result(`${v}/${file}`) });
			}
			if (variants.length > 0) samples.push({ name, reference: shots.length ? url(`${dir}/screenshot/${pickShot(shots)}`) : null, variants });
		}
	const generator = [];
	for (const side of ["Positive", "Negative"]) {
		const base = `test/samples/glTF-Asset-Generator/Output/${side}`;
		const manifest = join(root, base, "Manifest.json");
		if (!existsSync(manifest)) continue;
		for (const g of JSON.parse(readFileSync(manifest, "utf8")))
			generator.push({
				folder: g.folder,
				negative: side === "Negative",
				models: g.models.map((m) => ({
					name: m.fileName.replace(/\.(gltf|glb)$/i, ""),
					url: url(`${base}/${g.folder}/${m.fileName}`),
					reference: m.sampleImageName ? url(`${base}/${g.folder}/${m.sampleImageName}`) : null,
					camera: m.camera?.translation ?? null,
					loadable: side === "Positive" && m.loadable !== false,
					...result(`${g.folder}/${m.fileName}`),
				})),
			});
	}
	return { samples, generator };
}

function buildGallery() {
	step("haxe", ["test/gallery.hxml"]);
	mkdirSync(join(root, "build"), { recursive: true });
	writeFileSync(join(root, "build/gallery-index.json"), JSON.stringify(galleryIndex()));
}

// The gallery as static files to publish (GitHub Pages): the page, its code and index, the test
// files, and an index.html that opens the gallery. Run after `test`, so it shows the results.
function site() {
	const out = join(root, rest[0] ?? "build/site");
	if (!fetched()) {
		console.error("The Khronos test files are not fetched (node tools/run.mjs fetch).");
		process.exit(1);
	}
	if (!existsSync(join(root, "test/out/conformance.md"))) console.warn("No test report (node tools/run.mjs test): the gallery shows every file as not tested.");
	buildGallery();
	rmSync(out, { recursive: true, force: true });
	const copy = (from, to = from) => cpSync(join(root, from), join(out, to), { recursive: true, filter: (p) => !p.endsWith(".fetched") });
	for (const f of ["gallery.html", "gallery.js", "gallery.css", "env"]) copy(`test/web/${f}`);
	copy("build/gallery.js");
	mkdirSync(join(out, "build"), { recursive: true });
	writeFileSync(join(out, "build/gallery-index.json"), JSON.stringify({ ...galleryIndex(), published: true }));
	copy("test/samples");
	writeFileSync(join(out, "index.html"), '<!DOCTYPE html>\n<meta charset="utf-8">\n<title>heaps-gltf</title>\n<meta http-equiv="refresh" content="0; url=test/web/gallery.html">\n<a href="test/web/gallery.html">The heaps-gltf gallery</a>\n');
	writeFileSync(join(out, ".nojekyll"), "");
	console.log(`The gallery's files: ${out} (open index.html through a web server)`);
}

async function web() {
	step("haxe", ["test/web.hxml"]);
	buildGallery();
	const { createServer } = await import("node:http");
	const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif", ".json": "application/json" };
	const port = Number(process.env.PORT ?? 8137);
	// The reviewer's notes, one per file: test/review-notes.json, written as the page saves them.
	const notesFile = join(root, "test/review-notes.json");
	const readNotes = () => (existsSync(notesFile) ? JSON.parse(readFileSync(notesFile, "utf8")) : {});
	const body = (req) =>
		new Promise((ok, fail) => {
			const parts = [];
			req.on("data", (c) => parts.push(c));
			req.on("end", () => ok(Buffer.concat(parts)));
			req.on("error", fail);
		});
	createServer(async (req, res) => {
		const path = decodeURIComponent(new URL(req.url, "http://x").pathname);
		if (path === "/review-notes") {
			if (req.method === "POST") {
				const { key, text } = JSON.parse((await body(req)).toString("utf8"));
				const notes = readNotes();
				if (typeof text === "string" && text.trim()) notes[key] = { text, updated: new Date().toISOString() };
				else delete notes[key];
				const sorted = Object.fromEntries(Object.keys(notes).sort().map((k) => [k, notes[k]]));
				writeFileSync(notesFile, `${JSON.stringify(sorted, null, "\t")}\n`);
			}
			res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(readNotes()));
			return;
		}
		// Pictures the page draws for a review, written to test/out/review/ (POST, a PNG data URL).
		if (path.startsWith("/review-capture/") && req.method === "POST") {
			const name = path.slice("/review-capture/".length).replace(/[^\w.-]/g, "_");
			const data = (await body(req)).toString("utf8").replace(/^data:image\/png;base64,/, "");
			mkdirSync(join(root, "test/out/review"), { recursive: true });
			writeFileSync(join(root, "test/out/review", name), Buffer.from(data, "base64"));
			res.writeHead(200).end();
			return;
		}
		const file = join(root, path.endsWith("/") ? path + "index.html" : path);
		// Only the repo's own files, and only on this machine.
		if (!file.startsWith(root) || !existsSync(file) || statSync(file).isDirectory()) {
			res.writeHead(404).end();
			return;
		}
		const ext = file.slice(file.lastIndexOf("."));
		res.writeHead(200, { "content-type": types[ext] ?? "application/octet-stream", "cache-control": "no-store" }).end(readFileSync(file));
	}).listen(port, "127.0.0.1", () =>
		console.log(`The test files: http://127.0.0.1:${port}/test/web/gallery.html\nThe runtime check: http://127.0.0.1:${port}/test/web/ (Ctrl+C to stop)`),
	);
}

switch (task) {
	case "web":
		web();
		break;
	case "js":
		js();
		break;
	case "site":
		site();
		break;
	case "fetch":
		fetch();
		break;
	case "test":
		test();
		break;
	case "cli":
		cli();
		break;
	case "all":
		if (!fetched()) fetch();
		cli();
		test();
		js();
		break;
	default:
		console.error(`Unknown task "${task}": fetch, test, cli, js, web, site or all.`);
		process.exit(1);
}
