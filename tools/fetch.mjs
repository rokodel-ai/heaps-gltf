// Fetches the Khronos test files into test/samples/ (not in git): a sparse, shallow checkout of two
// repos, each pinned to a commit so a test run means the same files every time.
//
//   node tools/fetch.mjs          fetch what is missing
//   node tools/fetch.mjs --force  fetch again from scratch
//
// - glTF-Asset-Generator (MIT): Output/Positive (one property changed at a time, each with its
//   expected picture) and Output/Negative (broken files a reader must refuse cleanly).
// - glTF-Sample-Assets (a licence per model): the models in SAMPLES below. A model whose
//   metadata.json names a non-commercial or no-derivatives licence is removed after the checkout,
//   and the run says so: nothing here may depend on one.
//
// Needs git on the PATH.
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const samples = join(root, 'test', 'samples');
const force = process.argv.includes('--force');

const REPOS = [
	{
		name: 'glTF-Asset-Generator',
		url: 'https://github.com/KhronosGroup/glTF-Asset-Generator.git',
		commit: '3d99767e9a67fbfe109f0d298c1e8d909bcac9db', // 2026-07-13
		paths: ['Output/Positive', 'Output/Negative'],
	},
	{
		name: 'glTF-Sample-Assets',
		url: 'https://github.com/KhronosGroup/glTF-Sample-Assets.git',
		commit: 'e124e8d8d7330a5372bc2b4d00d39a4a9d7997ea', // 2026-11-20
		paths: null, // filled from SAMPLES
	},
];

/** The sample models the tests read: core glTF 2.0, no extension needed, of a size a test can load. */
export const SAMPLES = [
	'AlphaBlendModeTest',
	'AnimatedCube',
	'AnimatedMorphCube',
	'AnimatedTriangle',
	'Avocado',
	'BoomBox',
	'Box',
	'Box With Spaces',
	'BoxAnimated',
	'BoxInterleaved',
	'BoxTextured',
	'BoxTexturedNonPowerOfTwo',
	'BoxVertexColors',
	'BrainStem',
	'Cameras',
	'CesiumMan',
	'CesiumMilkTruck',
	'CompareAmbientOcclusion',
	'CompareEmissiveStrength',
	'Cube',
	'DirectionalLight',
	'Duck',
	'EmissiveStrengthTest',
	'Fox',
	'InterpolationTest',
	'Lantern',
	'LightsPunctualLamp',
	'MeshoptCubeTest',
	'MeshPrimitiveModes',
	'MetalRoughSpheres',
	'MetalRoughSpheresNoTextures',
	'MorphPrimitivesTest',
	'MorphStressTest',
	'MultipleScenes',
	'MultiUVTest',
	'NegativeScaleTest',
	'NormalTangentMirrorTest',
	'NormalTangentTest',
	'OrientationTest',
	'PointLightIntensityTest',
	'PrimitiveModeNormalsTest',
	'RecursiveSkeletons',
	'RiggedFigure',
	'RiggedSimple',
	'SimpleInstancing',
	'SimpleMaterial',
	'SimpleMeshes',
	'SimpleMorph',
	'SimpleSkin',
	'SimpleSparseAccessor',
	'SimpleTexture',
	'Suzanne',
	'TextureCoordinateTest',
	'TextureEncodingTest',
	'TextureLinearInterpolationTest',
	'TextureSettingsTest',
	'TextureTransformMultiTest',
	'TextureTransformTest',
	'Triangle',
	'TriangleWithoutIndices',
	'TwoSidedPlane',
	'UnlitTest',
	'VertexColorTest',
	'WaterBottle',
];

function git(cwd, ...args) {
	const r = spawnSync('git', args, { cwd, stdio: ['ignore', 'inherit', 'inherit'] });
	if (r.status !== 0) throw new Error(`git ${args.join(' ')} failed in ${cwd}`);
}

const REFUSED = /(^|-)(NC|ND)(-|$)/;

mkdirSync(samples, { recursive: true });
for (const repo of REPOS) {
	const dir = join(samples, repo.name);
	const stamp = join(dir, '.fetched');
	const paths = repo.paths ?? SAMPLES.map((m) => `Models/${m}`);
	// The commit and the folders: a model added to the list fetches again.
	const want = `${repo.commit}\n${paths.join('\n')}`;
	if (!force && existsSync(stamp) && readFileSync(stamp, 'utf8').trim() === want) {
		console.log(`${repo.name}: already at ${repo.commit.slice(0, 8)}`);
		continue;
	}
	rmSync(dir, { recursive: true, force: true });
	mkdirSync(dir, { recursive: true });
	console.log(`${repo.name}: fetching ${paths.length} folders at ${repo.commit.slice(0, 8)}`);
	git(dir, 'init', '-q');
	git(dir, 'remote', 'add', 'origin', repo.url);
	git(dir, 'config', 'core.sparseCheckout', 'true');
	git(dir, 'sparse-checkout', 'init', '--no-cone');
	git(dir, 'sparse-checkout', 'set', '--no-cone', ...paths.map((p) => `/${p}/`));
	git(dir, 'fetch', '-q', '--depth', '1', '--filter=blob:none', 'origin', repo.commit);
	git(dir, 'checkout', '-q', 'FETCH_HEAD');
	rmSync(join(dir, '.git'), { recursive: true, force: true });

	if (repo.name === 'glTF-Sample-Assets') {
		for (const m of SAMPLES) {
			const meta = join(dir, 'Models', m, 'metadata.json');
			if (!existsSync(meta)) {
				console.log(`  ${m}: not in the repo at this commit`);
				continue;
			}
			const legal = JSON.parse(readFileSync(meta, 'utf8')).legal ?? [];
			const bad = legal.map((l) => l.license).filter((l) => REFUSED.test(l ?? ''));
			if (bad.length > 0) {
				console.log(`  ${m}: removed, its licence (${bad.join(', ')}) does not allow use here`);
				rmSync(join(dir, 'Models', m), { recursive: true, force: true });
			}
		}
	}
	writeFileSync(stamp, `${want}\n`);
}
console.log(`Samples are in ${samples}`);
