package hxd.fmt.gltf;

/**
	glTF's point and spot lights on Heaps' PBR renderer. Heaps' own fade as 1 / (d² + 1), which a
	light under a metre from a surface (a lamp, a candle) makes many times dimmer than glTF's
	1 / d²; and its spot light does not fade with distance at all. These are Heaps' lights, so they
	are culled, shadowed and listed as Heaps' are, with a shader of their own for surfaces lit one
	light at a time (the opaque ones). Transparent surfaces, lit together in the forward pass, still
	get Heaps' own falloff.
**/
class GltfPointLight extends h3d.scene.pbr.PointLight {
	final physical = new PhysicalPointLight();

	public function new(?parent) {
		super(parent);
		shader = physical;
	}

	override function sync(ctx) {
		super.sync(ctx);
		physical.lightColor.load(pbr.lightColor);
		physical.lightPos.load(pbr.lightPos);
		physical.invLightRange4 = pbr.invLightRange4;
		physical.occlusionFactor = pbr.occlusionFactor;
	}
}

class GltfSpotLight extends h3d.scene.pbr.SpotLight {
	final physical = new PhysicalSpotLight();

	public function new(?parent) {
		super(parent);
		shader = physical;
	}

	override function sync(ctx) {
		super.sync(ctx);
		physical.lightColor.load(pbr.lightColor);
		physical.lightPos.load(pbr.lightPos);
		physical.spotDir.load(pbr.spotDir);
		physical.cosOuter = pbr.angle;
		physical.cosInner = pbr.fallOff;
		physical.invLightRange4 = pbr.invLightRange4;
		physical.occlusionFactor = pbr.occlusionFactor;
	}
}

/** glTF's point light: intensity / d², windowed to nothing at its range. **/
class PhysicalPointLight extends h3d.shader.pbr.Light {
	static var SRC = {
		@param var lightPos:Vec3;
		@param var invLightRange4:Float;
		function fragment() {
			var delta = lightPos - transformedPosition;
			var d2 = max(delta.dot(delta), 1e-4);
			var window = saturate(1 - d2 * d2 * invLightRange4);
			pbrLightDirection = delta.normalize();
			pbrLightColor = lightColor * (window * window / d2);
			pbrOcclusionFactor = occlusionFactor;
		}
	};
}

/** glTF's spot light: the point light's fade, times the cone's, smooth from inner to outer edge. **/
class PhysicalSpotLight extends h3d.shader.pbr.Light {
	static var SRC = {
		@param var lightPos:Vec3;
		@param var spotDir:Vec3;
		@param var invLightRange4:Float;
		@param var cosOuter:Float;
		@param var cosInner:Float;
		function fragment() {
			var delta = lightPos - transformedPosition;
			var d2 = max(delta.dot(delta), 1e-4);
			var window = saturate(1 - d2 * d2 * invLightRange4);
			var dir = delta.normalize();
			var cone = saturate((dot(-dir, spotDir.normalize()) - cosOuter) / max(cosInner - cosOuter, 0.001));
			pbrLightDirection = dir;
			pbrLightColor = lightColor * (window * window / d2 * cone * cone);
			pbrOcclusionFactor = occlusionFactor;
		}
	};
}
