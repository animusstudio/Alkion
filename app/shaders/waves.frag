#version 460 core

// The app's background: slow warped noise cut into dots by an ordered 8 x 8
// threshold. It is drawn into an image with one pixel per dot, so it runs a
// few ten thousand times per step and never per screen pixel
// (lib/theme/workout_canvas.dart).

#include <flutter/runtime_effect.glsl>

precision highp float;

// The ink's colour, then the peak opacity of the screen it is on.
uniform vec4 uInk;
// The strength over the height: where it starts to fall, over how much of the
// height, what is left of it below, and whether it eases (1) or not (0).
uniform vec4 uShape;
// The position in the field, the size of a dot's cell in noise units, and the
// height in cells.
uniform vec3 uField;

out vec4 fragColor;

vec2 wrap(vec2 v) {
  return v - floor(v / 289.0) * 289.0;
}

// The permutation polynomial of webgl-noise (Gustavson and Ashima Arts, MIT).
float hash(vec2 cell) {
  vec2 c = wrap(cell);
  float h = (34.0 * c.x + 10.0) * c.x;
  h = floor(h - floor(h / 289.0) * 289.0 + 0.5) + c.y;
  h = (34.0 * h + 10.0) * h;
  return floor(h - floor(h / 289.0) * 289.0 + 0.5);
}

// One of the four diagonal gradients.
float corner(vec2 cell, vec2 d) {
  float h = hash(cell);
  float x = mod(h, 2.0) > 0.5 ? d.x : -d.x;
  float y = mod(floor(h / 2.0), 2.0) > 0.5 ? d.y : -d.y;
  return x + y;
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = p - i;
  vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float top = mix(corner(i, f), corner(i + vec2(1.0, 0.0), f - vec2(1.0, 0.0)), u.x);
  float bottom = mix(corner(i + vec2(0.0, 1.0), f - vec2(0.0, 1.0)),
                     corner(i + vec2(1.0, 1.0), f - vec2(1.0, 1.0)), u.x);
  return mix(top, bottom, u.y);
}

float waves(vec2 p) {
  return abs(noise(p)) + 0.5 * abs(noise(p * 2.1)) + 0.25 * abs(noise(p * 4.3));
}

// One bit of the ordered threshold: 2 for a differing pair, 1 for the row.
float bayer(vec2 cell) {
  vec2 b = mod(cell, 2.0);
  return 2.0 * abs(b.x - b.y) + b.y;
}

void main() {
  vec2 cell = floor(FlutterFragCoord().xy);
  float k = clamp((cell.y / uField.z - uShape.x) / uShape.y, 0.0, 1.0);
  k = mix(k, k * k * (3.0 - 2.0 * k), uShape.w);
  float strength = mix(1.0, uShape.z, k);

  float t = uField.x;
  vec2 p = cell * uField.y;
  float warp = 1.1 * waves(p + vec2(0.6 * t, -0.35 * t));
  float wave = 1.25 * waves(p + vec2(warp - 0.2 * t, warp)) - 0.22;
  wave *= 0.35 + 0.65 * strength;

  float threshold = 16.0 * bayer(cell) + 4.0 * bayer(floor(cell / 2.0)) +
                    bayer(floor(cell / 4.0));
  if (wave <= (threshold + 0.5) / 64.0) {
    fragColor = vec4(0.0);
    return;
  }
  float level = wave > 0.55 ? 1.0 : (wave > 0.3 ? 0.75 : 0.5);
  float alpha = level * strength * uInk.a;
  fragColor = vec4(uInk.rgb * alpha, alpha);
}
