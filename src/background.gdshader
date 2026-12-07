shader_type canvas_item;

// A seamless noise texture to break up the tiled lines
uniform sampler2D blend_noise : repeat_enable, hint_default_white;
uniform float tiling_scale = 4.0;
uniform float blend_intensity : hint_range(0.0, 1.0) = 0.3;

// Clip to the galaxy: only draw where a galaxy hex is. Matched to the hex
// TileMapLayer (flat-top, vertical offset, stacked). map_applier.gd sets these
// at runtime from the real layer; the defaults match world.tscn for the editor.
uniform bool clip_to_galaxy = true;
uniform vec2 layer_origin = vec2(0.0, -1.0);  // world position of the tile layer
uniform vec2 tile_size = vec2(48.0, 48.0);
uniform float galaxy_radius = 25.0;             // in hexes, around tile (0, 0)

varying vec2 world_pos;

void vertex() {
    // World (canvas) position, including the Parallax2D offset, so the clip
    // stays on the hexes while the image itself scrolls with parallax.
    world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

// Axial hex distance from the galaxy center for a world position.
float galaxy_hex_distance(vec2 p) {
    // Godot draws each flat-top hex as a regular hex stretched to fill tile_size.
    // Undo the stretch so the standard flat-top pixel-to-axial math applies.
    float s = tile_size.x * 0.5;                             // regular hex size
    vec2 rel = p - layer_origin - tile_size * 0.5;           // tile (0, 0) center at origin
    rel.y *= (sqrt(3.0) * s) / tile_size.y;
    float q = (2.0 / 3.0 * rel.x) / s;
    float r = (-1.0 / 3.0 * rel.x + sqrt(3.0) / 3.0 * rel.y) / s;
    // Cube rounding to the containing hex.
    vec3 cube = vec3(q, -q - r, r);
    vec3 rounded = round(cube);
    vec3 diff = abs(rounded - cube);
    if (diff.x > diff.y && diff.x > diff.z) {
        rounded.x = -rounded.y - rounded.z;
    } else if (diff.y > diff.z) {
        rounded.y = -rounded.x - rounded.z;
    } else {
        rounded.z = -rounded.x - rounded.y;
    }
    return max(max(abs(rounded.x), abs(rounded.y)), abs(rounded.z));
}

void fragment() {
    // Sample the base repeating texture
    vec4 base_color = texture(TEXTURE, UV);

    // Sample the noise mask using scaled UVs
    float noise = texture(blend_noise, UV * tiling_scale).r;

    // Soften or blend the color values based on the noise intensity
    vec3 blended = mix(base_color.rgb, base_color.rgb * noise, blend_intensity);

    float alpha = base_color.a;
    if (clip_to_galaxy && galaxy_hex_distance(world_pos) > galaxy_radius) {
        alpha = 0.0;
    }
    COLOR = vec4(blended, alpha);
}
