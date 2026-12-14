// The test files beside their reference images. The index (build/gallery-index.json) is written
// by `node tools/run.mjs web` (or `site`, a copy to publish); the drawing is done by Gallery.hx
// (window.heapsGltf).
"use strict";

// The repository's root, two folders up from this page: the index's paths start at it. The page
// works at a server's root (run.mjs web) and below one (GitHub Pages).
const ROOT = new URL("../../", location.href).href;
const at = (path) => (path && path.startsWith("/") ? ROOT + path.slice(1) : path);

// notesSaved: the local server keeps notes (run.mjs web); a published copy has nowhere to.
const state = { tab: "samples", index: null, list: [], cards: new Map(), drawn: 0, asked: 0, notes: {}, notesSaved: false, view: null };
const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...children) => {
	const e = Object.assign(document.createElement(tag), props);
	for (const c of children) if (c != null) e.append(c);
	return e;
};

// A conformance result as one of: matches, refused (as it should be), problem, none.
function kind(status) {
	if (!status) return "none";
	if (status === "matches") return "matches";
	if (status === "refused, as it should be") return "refused";
	return "problem";
}
const label = { matches: "Shape matches", refused: "Refused", problem: "Shape differs", none: "Not tested" };
const why = {
	matches: "The triangles heaps-gltf draws (after skinning and morphing) are where an independent glTF reader puts them. Colours and lighting are not compared.",
	refused: "heaps-gltf refuses this file, as it should: the file breaks the glTF rules or needs something heaps-gltf cannot read.",
	problem: "The triangles heaps-gltf draws are not where an independent glTF reader puts them, or the test crashed.",
	none: "This file is not in the test report. Run node tools/run.mjs test.",
};

const heaps = new Promise((resolve) => {
	if (window.heapsGltf) resolve(window.heapsGltf);
	else document.addEventListener("heapsgltf-ready", () => resolve(window.heapsGltf), { once: true });
});

// A file's key: its path under the samples folder. Notes and links use it.
const keyOf = (variant) => variant.url.replace(/^.*?\/test\/samples\//, "");

// The background the reference was taken on: the Asset Generator's animations on violet, its
// stills on light grey; the sample models on the page's grey.
function background(item) {
	if (!item.group) return { heaps: 0xff56606a, css: "#56606a", look: "samples" };
	// The Asset Generator's animated pictures are drawn on violet, under a dimmer light.
	if (item.reference && item.reference.endsWith(".gif")) return { heaps: 0xff33334c, css: "#33334c", look: "animated" };
	return { heaps: 0xffc8c7cd, css: "#c8c7cd", look: "still" };
}

// Every item of a tab: one per sample model (its variants within), one per Asset Generator file.
function itemsOf(tab) {
	const ix = state.index;
	if (tab === "samples")
		return ix.samples.map((s) => {
			const v = s.variants.find((x) => kind(x.status) !== "refused") ?? s.variants[0];
			return { tab, group: null, name: s.name, reference: s.reference, camera: null, variants: s.variants, current: v };
		});
	const negative = tab === "negative";
	return ix.generator
		.filter((g) => g.negative === negative)
		.flatMap((g) => g.models.map((m) => ({ tab, group: g.folder, name: m.name, reference: m.reference, camera: m.camera, variants: null, current: m })));
}

function visible(item) {
	const q = $("search").value.trim().toLowerCase();
	if (q && !(item.name.toLowerCase().includes(q) || (item.group ?? "").toLowerCase().includes(q))) return false;
	const want = $("status").value;
	if (!want) return true;
	const all = item.variants ?? [item.current];
	if (want === "warnings") return all.some((v) => v.warnings);
	if (want === "noted") return all.some((v) => state.notes[keyOf(v)]);
	return all.some((v) => kind(v.status) === want);
}

function render() {
	const grid = $("grid");
	grid.replaceChildren();
	state.drawn = 0;
	state.asked = 0;
	state.list = [];
	state.cards.clear();
	let group = null;
	for (const item of itemsOf(state.tab)) {
		if (!visible(item)) continue;
		if (item.group !== group && item.group) {
			group = item.group;
			grid.append(el("h3", { className: "group", textContent: group.replaceAll("_", " ") }));
		}
		const c = card(item);
		state.list.push(item);
		state.cards.set(item, c);
		grid.append(c);
	}
	if (state.list.length === 0) grid.append(el("p", { className: "muted", textContent: "No test file matches the filter." }));
	progress();
}

function progress() {
	$("progress").textContent = state.asked === 0 ? "" : state.drawn < state.asked ? `Drawing ${state.drawn} of ${state.asked}…` : `${state.drawn} drawn`;
}

function card(item) {
	const k = kind(item.current.status);
	const bg = background(item).css;
	const ours = el("div", { className: "box" }, el("div", { className: "note muted", textContent: "Waiting…" }));
	ours.style.background = bg;
	const refBox = el("div", { className: "box" }, item.reference ? el("img", { src: item.reference, alt: `${item.name}, reference`, loading: "lazy" }) : el("div", { className: "note muted", textContent: "No reference image" }));
	const c = el(
		"button",
		{ className: "card", type: "button", title: item.current.notes ?? "" },
		el("div", { className: "card-head" }, el("span", { className: "card-name", textContent: item.name }), el("span", { className: `badge ${k}`, textContent: label[k], title: why[k] })),
		el("div", { className: "thumbs" }, el("figure", { className: "thumb" }, el("figcaption", { textContent: "Reference" }), refBox), el("figure", { className: "thumb" }, el("figcaption", { textContent: "heaps-gltf" }), ours)),
	);
	if (item.variants && item.variants.length > 1) {
		const row = el("div", { className: "variants" });
		for (const v of item.variants) {
			const b = el("span", { className: `variant ${kind(v.status)}${v === item.current ? " current" : ""}`, textContent: v.variant.replace(/^glTF-?/, "") || "glTF", title: `${v.variant}: ${v.status ?? "not tested"}` });
			b.addEventListener("click", (e) => {
				e.stopPropagation();
				open(item, v);
			});
			row.append(b);
		}
		c.append(row);
	}
	const note = el("div", { className: "card-note" });
	const warn = el("div", { className: "card-warn" });
	c.append(note, warn);
	showNote(item, note);
	c.addEventListener("click", () => open(item, item.current));

	// Drawn when it comes into view.
	const io = new IntersectionObserver((entries) => {
		if (!entries.some((e) => e.isIntersecting)) return;
		io.disconnect();
		state.asked++;
		progress();
		heaps.then((h) => h.capture(item.current.url, item.camera, background(item).heaps, 192, [0], !!item.group, background(item).look)).then((r) => {
			state.drawn++;
			progress();
			if (r.error) ours.replaceChildren(el("div", { className: "note error", textContent: r.error }));
			else ours.replaceChildren(el("img", { src: r.pngs[0], alt: `${item.name}, drawn by heaps-gltf` }));
			const notes = [];
			if (r.animations && r.animations.length) notes.push("Animated: select the card to play it beside the reference.");
			if (r.warnings && r.warnings.length) notes.push(r.warnings.length === 1 ? "1 warning" : `${r.warnings.length} warnings`);
			warn.textContent = notes.join(" · ");
		});
	});
	io.observe(c);
	return c;
}

function showNote(item, noteEl) {
	const texts = (item.variants ?? [item.current]).map((v) => state.notes[keyOf(v)]?.text).filter(Boolean);
	noteEl.textContent = texts.length ? `Note: ${texts.join(" / ")}` : "";
}

// ---- The viewer ----

async function decodeGif(url) {
	if (!("ImageDecoder" in window)) return null;
	const data = await (await fetch(url)).arrayBuffer();
	const dec = new ImageDecoder({ data, type: "image/gif" });
	await dec.tracks.ready;
	const n = dec.tracks.selectedTrack.frameCount;
	const frames = [];
	if (n > 1)
		for (let i = 0; i < n; i++) {
			const { image } = await dec.decode({ frameIndex: i });
			frames.push(await createImageBitmap(image));
			image.close();
		}
	dec.close();
	return frames.length > 1 ? frames : null;
}

async function open(item, variant) {
	const cardEl = state.cards.get(item);
	document.querySelectorAll(".card.selected").forEach((e) => e.classList.remove("selected"));
	if (cardEl) {
		cardEl.classList.add("selected");
		cardEl.querySelectorAll(".variant").forEach((e) => e.classList.toggle("current", e.textContent === (variant.variant?.replace(/^glTF-?/, "") || "glTF")));
	}
	const view = { item, variant, frames: null, duration: 0, refDuration: 0, shown: -1, paused: false };
	state.view = view;
	const key = keyOf(variant);
	history.replaceState(null, "", `#${encodeURIComponent(key)}`);
	$("v-link").href = `#${encodeURIComponent(key)}`;
	$("v-name").textContent = item.variants ? `${item.name} (${variant.variant})` : `${item.group ? item.group.replaceAll("_", " ") + ": " : ""}${item.name}`;
	const k = kind(variant.status);
	const result = $("v-result");
	result.className = k === "matches" ? "matches" : k === "problem" ? "problem" : "muted";
	result.textContent = variant.status ? `${label[k]}${variant.notes ? ` (${variant.notes})` : ""}` : "Not in the test report.";
	result.title = why[k];

	const bg = background(item).css;
	document.querySelectorAll(".pair .frame").forEach((f) => (f.style.background = bg));
	const ref = $("v-ref");
	const refAnim = $("v-ref-anim");
	refAnim.hidden = true;
	ref.hidden = false;
	if (item.reference) ref.src = item.reference;
	else ref.removeAttribute("src");

	const notes = $("v-notes");
	notes.disabled = false;
	notes.value = state.notes[key]?.text ?? "";
	$("v-saved").textContent = "";

	const controls = $("v-controls");
	const warnings = $("v-warnings");
	controls.replaceChildren(el("span", { className: "muted", textContent: "Loading…" }));
	warnings.replaceChildren();
	$("v-time").hidden = true;

	const h = await heaps;
	// The Asset Generator's viewer plays a file's first animation; the sample viewer every one.
	const r = await h.show(variant.url, item.camera, background(item).heaps, !!item.group, background(item).look);
	if (state.view !== view) return;
	controls.replaceChildren();
	if (r.error) {
		controls.append(el("p", { className: "muted", textContent: `Not drawn: ${r.error}` }));
		return;
	}
	view.duration = view.refDuration = r.duration;
	if (r.animations.length > 0) {
		const options = [];
		const all = r.animations.length > 1 ? el("option", { value: "*", textContent: "All at once" }) : null;
		if (all) options.push(all);
		for (const a of r.animations) options.push(el("option", { value: a, textContent: a }));
		if (all && !item.group) all.selected = true;
		else options[all ? 1 : 0].selected = true;
		options.push(el("option", { value: "", textContent: "None (rest pose)" }));
		const select = el("select", { id: "v-anim" }, ...options);
		select.addEventListener("change", () => {
			view.duration = h.play(select.value || null);
			$("v-time").hidden = view.duration <= 0;
		});
		controls.append(el("div", { className: "row" }, el("label", { htmlFor: "v-anim", textContent: "Animation" }), select));
		$("v-time").hidden = r.duration <= 0;
		setPaused(false);
		// The Asset Generator's GIF reference is shown a frame at a time, at the live model's time. A
		// sample model's GIF is a screen recording on its own clock (CesiumMan's is 12.5 s of a 2 s
		// walk), so it plays by itself, at its own speed.
		if (item.group && item.reference && item.reference.endsWith(".gif"))
			decodeGif(item.reference).then((frames) => {
				if (state.view !== view || !frames) return;
				view.frames = frames;
				refAnim.width = frames[0].width;
				refAnim.height = frames[0].height;
				refAnim.hidden = false;
				ref.hidden = true;
			});
	}
	r.morphs.forEach((m, t) => {
		m.names.forEach((name, i) => {
			const out = el("output", { textContent: m.weights[i].toFixed(2) });
			const input = el("input", { type: "range", min: 0, max: 1, step: 0.01, value: m.weights[i], ariaLabel: name });
			input.addEventListener("input", () => {
				out.textContent = Number(input.value).toFixed(2);
				h.setMorph(t, i, Number(input.value));
			});
			controls.append(el("label", { className: "slider" }, el("span", { textContent: name, title: name }), input, out));
		});
	});
	if (r.morphs.length > 0 && r.animations.length > 0)
		controls.append(el("p", { className: "muted", textContent: "A playing animation sets the weights; choose None to set them by hand." }));
	for (const w of r.warnings) warnings.append(el("li", { textContent: w }));
}

function setPaused(p) {
	if (!state.view) return;
	state.view.paused = p;
	window.heapsGltf?.pause(p);
	$("v-play").textContent = p ? "Play" : "Pause";
}

// Each frame: the time slider and the reference's frame follow the live model's clock.
function tick() {
	requestAnimationFrame(tick);
	const view = state.view;
	if (!view || view.duration <= 0 || !window.heapsGltf) return;
	const t = window.heapsGltf.time();
	if (document.activeElement !== $("v-slider")) $("v-slider").value = String(t / view.duration);
	$("v-clock").textContent = `${t.toFixed(2)} s`;
	if (view.frames) {
		// The generator's GIFs go round once: frame i is at i / n of the animation's length.
		const n = view.frames.length;
		const i = Math.min(n - 1, Math.floor((t / view.refDuration) * n + 1e-6));
		if (i !== view.shown) {
			view.shown = i;
			$("v-ref-anim").getContext("2d").drawImage(view.frames[i], 0, 0);
		}
	}
}

function step(by) {
	const view = state.view;
	if (!view || state.list.length === 0) return;
	const i = state.list.indexOf(view.item);
	const next = state.list[(i + by + state.list.length) % state.list.length];
	open(next, next.current);
	state.cards.get(next)?.scrollIntoView({ block: "nearest" });
}

// ---- Notes ----

let saveTimer = 0;
function saveNote() {
	const view = state.view;
	if (!view) return;
	const key = keyOf(view.variant);
	const text = $("v-notes").value;
	if (text.trim()) state.notes[key] = { text, updated: new Date().toISOString() };
	else delete state.notes[key];
	const noteEl = state.cards.get(view.item)?.querySelector(".card-note");
	if (noteEl) showNote(view.item, noteEl);
	clearTimeout(saveTimer);
	$("v-saved").textContent = "(not saved yet)";
	saveTimer = setTimeout(async () => {
		const res = await fetch(`${ROOT}review-notes`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ key, text }) });
		$("v-saved").textContent = res.ok ? "(saved)" : "(could not be saved)";
	}, 400);
}

// ---- Review pictures ----

// For a review away from the page: each file of a tab (or those named) drawn at 0, 1/4, 1/2 and
// 3/4 of its animation, written to test/out/review/<name>_<k>.png with a list in <json>.
// From the console: await reviewCapture("positive", null, "positive.json").
window.reviewCapture = async (tab, names, json) => {
	const h = await heaps;
	const out = [];
	for (const item of itemsOf(tab)) {
		if (names && !names.includes(item.name)) continue;
		const { heaps: bg, look } = background(item);
		const first = !!item.group;
		const a = await h.capture(item.current.url, item.camera, bg, 400, [0], first, look);
		if (a.error) {
			out.push({ name: item.name, error: a.error });
			continue;
		}
		const times = a.duration > 0 ? [0, 0.25, 0.5, 0.75].map((f) => f * a.duration) : [0];
		const r = times.length > 1 ? await h.capture(item.current.url, item.camera, bg, 400, times, first, look) : a;
		await Promise.all(r.pngs.map((p, i) => fetch(`${ROOT}review-capture/${item.name}_${i}.png`, { method: "POST", body: p })));
		out.push({ name: item.name, group: item.group, ref: item.reference, duration: r.duration, n: r.pngs.length, warnings: r.warnings, animations: r.animations });
	}
	const text = JSON.stringify(out);
	await fetch(`${ROOT}review-capture/${json}`, { method: "POST", body: `data:image/png;base64,${btoa(String.fromCharCode(...new TextEncoder().encode(text)))}` });
	return out.filter((o) => o.error).map((o) => `${o.name}: ${o.error.slice(0, 200)}`);
};

// ---- Start ----

async function main() {
	const index = await (await fetch(`${ROOT}build/gallery-index.json`)).json();
	for (const s of index.samples) {
		s.reference = at(s.reference);
		for (const v of s.variants) v.url = at(v.url);
	}
	for (const g of index.generator)
		for (const m of g.models) {
			m.url = at(m.url);
			m.reference = at(m.reference);
		}
	state.index = index;
	// A published copy (run.mjs site) has no server to keep notes.
	const notes = index.published ? null : await fetch(`${ROOT}review-notes`).then((r) => (r.ok && r.headers.get("content-type")?.includes("json") ? r.json() : null), () => null);
	state.notes = notes ?? {};
	state.notesSaved = notes != null;
	if (!state.notesSaved) {
		document.querySelector(".notes").style.display = "none";
		document.querySelector('#status option[value="noted"]').remove();
	}
	const tabs = [
		["samples", "Sample models"],
		["positive", "Asset Generator"],
		["negative", "Must be refused"],
	];
	const nav = $("tabs");
	const buttons = {};
	const select = (id) => {
		state.tab = id;
		for (const [t, b] of Object.entries(buttons)) b.ariaSelected = String(t === id);
		render();
	};
	for (const [id, name] of tabs) {
		const b = el("button", { type: "button", role: "tab" }, name, el("span", { className: "count", textContent: itemsOf(id).length }));
		b.addEventListener("click", () => select(id));
		buttons[id] = b;
		nav.append(b);
	}
	$("search").addEventListener("input", render);
	$("status").addEventListener("change", render);
	$("v-prev").addEventListener("click", () => step(-1));
	$("v-next").addEventListener("click", () => step(1));
	$("v-play").addEventListener("click", () => setPaused(!state.view?.paused));
	$("v-slider").addEventListener("input", () => {
		setPaused(true);
		window.heapsGltf?.setTime(Number($("v-slider").value) * state.view.duration);
	});
	$("v-notes").addEventListener("input", saveNote);
	// Both pictures full screen, for a closer look; Esc leaves it.
	const fullScreen = () => {
		if (document.fullscreenElement) document.exitFullscreen();
		else $("v-stage").requestFullscreen();
	};
	$("v-full").addEventListener("click", fullScreen);
	document.addEventListener("keydown", (e) => {
		if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement || e.target instanceof HTMLSelectElement) return;
		if (e.key === "f" || e.key === "F") fullScreen();
		else if (e.key === "ArrowLeft") step(-1);
		else if (e.key === "ArrowRight") step(1);
		else if (e.key === " " && state.view) {
			e.preventDefault();
			setPaused(!state.view.paused);
		}
	});

	// A link to a file opens its tab and the file.
	const follow = () => {
		const want = decodeURIComponent(location.hash.slice(1));
		if (state.view && keyOf(state.view.variant) === want) return;
		let target = null;
		if (want)
			for (const [id] of tabs)
				for (const item of itemsOf(id)) if ((item.variants ?? [item.current]).some((x) => keyOf(x) === want)) target = { id, item };
		if (!target) return false;
		if (state.tab !== target.id || !state.list.some((i) => i.name === target.item.name && i.group === target.item.group)) {
			$("search").value = "";
			$("status").value = "";
			select(target.id);
		}
		const item = state.list.find((i) => i.name === target.item.name && i.group === target.item.group);
		open(item, (item.variants ?? [item.current]).find((x) => keyOf(x) === want));
		state.cards.get(item)?.scrollIntoView({ block: "center" });
		return true;
	};
	if (!follow()) select("samples");
	window.addEventListener("hashchange", follow);
	requestAnimationFrame(tick);
}

main();
