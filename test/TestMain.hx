/**
	The tests, in a Heaps app (a window opens for a moment): making a model's objects needs an
	engine, and the render tests draw. `node tools/run.mjs test` builds and runs it.
**/
class TestMain extends hxd.App {
	static function main() {
		hxd.res.Resource.LIVE_UPDATE = false;
		new TestMain();
	}

	override function init() {
		// Heaps stops a program whose main loop has not ticked for 30 s; the sample run takes longer.
		hxd.System.allowTimeout = false;
		var code = 0;
		try {
			final runner = new utest.Runner();
			// HEAPS_GLTF_ONLY=RenderTest,UnitTest: only those.
			final only = Sys.getEnv("HEAPS_GLTF_ONLY");
			final cases:Array<utest.Test> = [new UnitTest(), new PipelineTest(), new ConformanceTest(), new RenderTest()];
			for (c in cases)
				if (only == null || only == "" || only.split(",").indexOf(Type.getClassName(Type.getClass(c))) >= 0)
					runner.addCase(c);
			final results = new utest.ui.common.ResultAggregator(runner, true);
			results.onComplete.add(r -> if (!r.stats.isOk) code = 1);
			utest.ui.Report.create(runner);
			runner.run();
		} catch (e:haxe.Exception) {
			Sys.println('The tests stopped: ${e.message}\n${e.stack}');
			code = 2;
		}
		Sys.exit(code);
	}
}
