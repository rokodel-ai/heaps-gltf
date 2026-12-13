package hxd.fmt.gltf;

#if !macro
/**
	Wrapping across and down apart, where a Heaps texture wraps both ways alike: the texture
	repeats, and the coordinates are clamped or mirrored here, one direction at a time.
**/
class UVWrap extends hxsl.Shader {
	static var SRC = {
		var calculatedUV:Vec2;
		@const var clampU:Bool;
		@const var clampV:Bool;
		@const var mirrorU:Bool;
		@const var mirrorV:Bool;
		/** Half a texel, so a clamped edge does not blend with the opposite one. **/
		@param var halfTexel:Vec2;

		function mirror(x:Float):Float {
			var t = x - 2.0 * floor(x * 0.5);
			return t > 1.0 ? 2.0 - t : t;
		}

		function fragment() {
			var u = calculatedUV.x;
			var v = calculatedUV.y;
			// A mipmap level's texel is larger: how many of the image's texels this pixel covers,
			// doubled for the next level down that the filter blends in, keeps it off the other edge.
			var texels = calculatedUV / (2.0 * halfTexel);
			var cover = max(length(dFdx(texels)), length(dFdy(texels)));
			var margin = min(halfTexel * max(2.0 * cover, 1.0), vec2(0.5));
			if (clampU)
				u = clamp(u, margin.x, 1.0 - margin.x);
			if (mirrorU)
				u = mirror(u);
			if (clampV)
				v = clamp(v, margin.y, 1.0 - margin.y);
			if (mirrorV)
				v = mirror(v);
			calculatedUV = vec2(u, v);
		}
	};
}

/**
	glTF's vertex colours (linear) multiplied in as the renderer's colours are: sRGB for Heaps'
	default renderer, which draws without gamma; gamma 2 for its PBR one, which squares them.
**/
class VertexColorSRGB extends hxsl.Shader {
	static var SRC = {
		@input var input:{
			var color:Vec3;
		};
		var pixelColor:Vec4;
		@const var pbr:Bool;

		function fragment() {
			var c = max(input.color, vec3(0.0));
			pixelColor.rgb *= pbr ? sqrt(c) : pow(c, vec3(1.0 / 2.2));
		}
	};
}

/** The same, for colours with alpha (a VEC4 COLOR_0 whose alpha is not all 1): it multiplies the alpha. **/
class VertexColorAlphaSRGB extends hxsl.Shader {
	static var SRC = {
		@input var input:{
			var color:Vec4;
		};
		var pixelColor:Vec4;
		@const var pbr:Bool;

		function fragment() {
			var c = max(input.color.rgb, vec3(0.0));
			pixelColor.rgb *= pbr ? sqrt(c) : pow(c, vec3(1.0 / 2.2));
			pixelColor.a *= clamp(input.color.a, 0.0, 1.0);
		}
	};
}

/**
	A normal map at a strength (glTF's normalTexture.scale) other than 1: Heaps' NormalMap with
	the map's x and y scaled.
**/
class ScaledNormalMap extends hxsl.Shader {
	static var SRC = {
		@global var global:{
			@perObject var modelView:Mat4;
		};
		@input var input:{
			var uv:Vec2;
			var normal:Vec3;
			var tangent:Vec3;
		};
		@param var texture:Sampler2D;
		@param var scale:Float;
		var calculatedUV:Vec2;
		var transformedNormal:Vec3;
		@var var transformedTangent:Vec4;

		function __init__vertex() {
			transformedTangent = vec4(input.tangent * global.modelView.mat3(), input.tangent.dot(input.tangent) > 0.5 ? 1. : -1.);
			calculatedUV = input.uv;
		}

		function fragment() {
			var n = transformedNormal;
			var nf = unpackNormal(texture.get(calculatedUV));
			nf.xy *= scale;
			var tanX = transformedTangent.xyz.normalize();
			var tanY = n.cross(tanX) * -transformedTangent.w;
			transformedNormal = (nf.x * tanX + nf.y * tanY + nf.z * n).normalize();
		}
	};
}

/**
	A face's own normal, made where it is drawn: glTF's flat normals for a geometry given without
	normals, right also once skinning or morph targets have moved its corners. It faces the camera,
	so the back of a double-sided face is lit as the side it shows.
**/
class FlatNormal extends hxsl.Shader {
	static var SRC = {
		@global var camera:{
			var position:Vec3;
		};
		var pixelTransformedPosition:Vec3;
		var transformedNormal:Vec3;

		function __init__fragment() {
			// An __init__ block takes no local variables: HXSL orders its statements by what they set.
			transformedNormal = normalize(cross(dFdx(pixelTransformedPosition), dFdy(pixelTransformedPosition)));
			if (dot(transformedNormal, camera.position - pixelTransformedPosition) < 0.0)
				transformedNormal *= -1.0;
		}
	};
}

/** glTF's emission as a colour, added after lighting. **/
class Emissive extends hxsl.Shader {
	static var SRC = {
		var pixelColor:Vec4;
		@param var color:Vec3;

		function fragment() {
			pixelColor.rgb += color;
		}
	};
}

/** glTF's emission with a texture, on the first or the second texture coordinates. **/
class EmissiveTexture extends hxsl.Shader {
	static var SRC = {
		@input var input:{
			var uv:Vec2;
			var uv2:Vec2;
		};
		var pixelColor:Vec4;
		var emissiveUV:Vec2;
		@param var color:Vec3;
		@const var useUV2:Bool;
		@param var texture:Sampler2D;

		function vertex() {
			emissiveUV = useUV2 ? input.uv2 : input.uv;
		}

		function fragment() {
			pixelColor.rgb += color * texture.get(emissiveUV).rgb;
		}
	};
}

/**
	glTF's emission in Heaps' PBR renderer, a pass of its own added to the lit picture: the colour
	of emission (linear) times the texture's (sRGB, made linear as the renderer does: squared).
**/
class EmissionPbr extends hxsl.Shader {
	static var SRC = {
		@input var input:{
			var uv:Vec2;
			var uv2:Vec2;
		};
		var pixelColor:Vec4;
		var emissionUV:Vec2;
		@param var color:Vec3;
		@const var hasTexture:Bool;
		@const var useUV2:Bool;
		@param var texture:Sampler2D;

		function vertex() {
			if (hasTexture)
				emissionUV = useUV2 ? input.uv2 : input.uv;
		}

		function fragment() {
			var e = color;
			if (hasTexture) {
				var t = texture.get(emissionUV).rgb;
				e *= t * t;
			}
			pixelColor = vec4(e, 1.0);
		}
	};
}

/**
	glTF's alpha mode MASK: a pixel whose alpha (colour, texture and vertex colour) is under the
	cutoff is not drawn. The alpha is worked out here, not read from the pixel's colour: a discard
	that reads the colour makes every shader that wrote it before needed, and Heaps' shadow pass
	inherits the main pass's shaders, the shadow receiver among them, which needs the shadow map
	that pass is drawing.
**/
class AlphaCutoff extends hxsl.Shader {
	static var SRC = {
		@input var input:{
			var color:Vec4;
		};
		var calculatedUV:Vec2;
		@const var hasTexture:Bool;
		@const var hasVertexAlpha:Bool;
		@param var texture:Sampler2D;
		@param var alpha:Float;
		@param var cutoff:Float;

		function fragment() {
			var a = alpha;
			if (hasTexture)
				a *= texture.get(calculatedUV).a;
			if (hasVertexAlpha)
				a *= input.color.a;
			if (a < cutoff)
				discard;
		}
	};
}

/**
	glTF's metal, roughness and occlusion for Heaps' PBR renderer, in place of its own values
	shader. Emission there is a strength over the base colour.
**/
class PbrProps extends hxsl.Shader {
	static var SRC = {
		var output:{
			metalness:Float,
			roughness:Float,
			occlusion:Float,
			emissive:Float,
			custom1:Float,
			custom2:Float,
		};
		@param var metalnessValue:Float;
		@param var roughnessValue:Float;
		@param var emissiveValue:Float;

		var metalness:Float;
		var roughness:Float;
		var occlusion:Float;
		var emissive:Float;
		var custom1:Float;
		var custom2:Float;

		function __init__() {
			metalness = metalnessValue;
			roughness = roughnessValue;
			occlusion = 1.0;
			emissive = emissiveValue;
			custom1 = 0.0;
			custom2 = 0.0;
		}

		function fragment() {
			output.metalness = metalness;
			output.roughness = roughness;
			output.occlusion = occlusion;
			output.emissive = emissive;
			output.custom1 = custom1;
			output.custom2 = custom2;
		}
	};
}

/**
	PbrProps with glTF's textures: metal-roughness (blue metal, green roughness) times the factors,
	occlusion (red) by its strength, as glTF packs them.
**/
class PbrPropsTextured extends hxsl.Shader {
	static var SRC = {
		@input var input:{
			var uv:Vec2;
			var uv2:Vec2;
		};
		var output:{
			metalness:Float,
			roughness:Float,
			occlusion:Float,
			emissive:Float,
			custom1:Float,
			custom2:Float,
		};
		var propsUV:Vec2;
		var occlusionUV:Vec2;
		@param var metalnessValue:Float;
		@param var roughnessValue:Float;
		@param var emissiveValue:Float;
		@const var hasMetalRough:Bool;
		@param var metalRoughTexture:Sampler2D;
		@const var hasOcclusion:Bool;
		@const var occlusionOnUV2:Bool;
		@param var occlusionTexture:Sampler2D;
		@param var occlusionStrength:Float;

		var metalness:Float;
		var roughness:Float;
		var occlusion:Float;
		var emissive:Float;
		var custom1:Float;
		var custom2:Float;

		function vertex() {
			propsUV = input.uv;
			occlusionUV = occlusionOnUV2 ? input.uv2 : input.uv;
		}

		// The values in variables too: forward lighting (a see-through material) reads those.
		function __init__fragment() {
			metalness = metalnessValue;
			roughness = roughnessValue;
			if (hasMetalRough) {
				var mr = metalRoughTexture.get(propsUV);
				metalness *= mr.b;
				roughness *= mr.g;
			}
			occlusion = 1.0;
			if (hasOcclusion)
				occlusion = 1.0 + occlusionStrength * (occlusionTexture.get(occlusionUV).r - 1.0);
			emissive = emissiveValue;
			custom1 = 0.0;
			custom2 = 0.0;
		}

		function fragment() {
			output.metalness = metalness;
			output.roughness = roughness;
			output.occlusion = occlusion;
			output.emissive = emissive;
			output.custom1 = custom1;
			output.custom2 = custom2;
		}
	};
}
#end
