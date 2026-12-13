#!/usr/bin/env node
// The repo's tasks, run from its root:
//
//   node tools/run.mjs fetch     the Khronos test files into test/samples/ (once; ~300 MB)
//   node tools/run.mjs test      build and run every test (a window opens for a moment)
//   node tools/run.mjs cli       build the command-line converter, build/gltf2hmd.hl
//   node tools/run.mjs all       fetch if needed, then cli and test
//
// `test --verbose` prints a line a file with its time. Exits non-zero when anything fails.

import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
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

switch (task) {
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
		break;
	default:
		console.error(`Unknown task "${task}": fetch, test, cli or all.`);
		process.exit(1);
}
