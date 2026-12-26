#version 460 core

// Draws a still or a film of an exercise. The files hold only the light (in
// blue) and the share of the worked muscle (red minus blue). This adds the
// colours and a fine pattern in the pixels of the screen. One program for
// both: as a paint over a still, and as a filter over a film.

#include <flutter/runtime_effect.glsl>

precision highp float;

// The size of the drawing in pixels of the screen. As a filter the engine
// sets it, and the first sampler.
uniform vec2 uSize;
// The part of the picture to show: left, top, width and height in shares.
uniform vec4 uPart;
// The colour of the worked muscle.
uniform vec3 uAccent;
// The strength of the pattern, the lift of the light (1 is none), the
// strength of the sharpening, and the pixels of the screen per unit.
uniform vec4 uTone;
// 1 as a filter over a film, 0 as a paint over a still.
uniform float uFilm;
uniform sampler2D uPicture;
uniform sampler2D uNoise;

out vec4 fragColor;

const vec3 INK = vec3(0.9411765, 0.9411765, 0.9607843);

vec3 at(vec2 share) {
  if (share.x < 0.0 || share.y < 0.0 || share.x > 1.0 || share.y > 1.0) {
    return vec3(0.0);
  }
#ifdef IMPELLER_TARGET_OPENGLES
  // What a filter gets is upside down there.
  if (uFilm > 0.5) share.y = 1.0 - share.y;
#endif
  return texture(uPicture, share).rgb;
}

// Some phones hand over a film with its black at 16 instead of 0. At least
// one corner of every picture is black, so the darkest tells which it is.
float black = 0.0;

vec3 stored(vec2 pixel) {
  vec3 x = at(uPart.xy + pixel / uSize * uPart.zw);
  return black > 0.03 ? (x - 0.0627) * 1.1644 : x;
}

float light(vec2 pixel) {
  return pow(clamp((stored(pixel).b - 0.025) / 0.655, 0.0, 1.0), 1.3333333);
}

float noise(vec2 cell) {
  return texture(uNoise, (mod(cell, 64.0) + 0.5) / 64.0).r * 255.0 / 256.0;
}

float pick(float a, float b, float x, float t) {
  return (x - a) / (b - a) > t ? b : a;
}

float inkStep(float x, float t) {
  if (x < 0.15) return pick(0.0, 0.15, x, t);
  if (x < 0.32) return pick(0.15, 0.32, x, t);
  if (x < 0.54) return pick(0.32, 0.54, x, t);
  if (x < 0.77) return pick(0.54, 0.77, x, t);
  return pick(0.77, 1.0, x, t);
}

float accentStep(float x, float t) {
  if (x < 0.42) return pick(0.20, 0.42, x, t);
  if (x < 0.70) return pick(0.42, 0.70, x, t);
  return pick(0.70, 1.0, x, t);
}

void main() {
  vec2 p = FlutterFragCoord().xy * uTone.w;
  if (uFilm > 0.5) {
    float s = 0.004;
    black = min(
      min(at(vec2(s, s)).b, at(vec2(1.0 - s, s)).b),
      min(at(vec2(s, 1.0 - s)).b, at(vec2(1.0 - s, 1.0 - s)).b)
    );
  }
  float l = light(p);
  if (uTone.z > 0.0) {
    float r = 2.26 / 960.0 * uSize.x / uPart.z;
    float d = r * 0.7071068;
    float around = light(p + vec2(r, 0.0)) + light(p - vec2(r, 0.0)) +
        light(p + vec2(0.0, r)) + light(p - vec2(0.0, r)) +
        light(p + vec2(d, d)) + light(p - vec2(d, d)) +
        light(p + vec2(d, -d)) + light(p - vec2(d, -d));
    l = clamp(l + uTone.z * (l - around / 8.0), 0.0, 1.0);
  }
  l = 1.0 - pow(1.0 - l, uTone.y);
  vec3 x = stored(p);
  float share = clamp((x.r - x.b) / 0.27, 0.0, 1.0);
  vec2 cell = floor(p);
  float t = noise(cell);
  bool accent = share > 0.03 + 0.94 * noise(cell + vec2(17.0, 41.0));
  float v = mix(l, accent ? accentStep(l, t) : inkStep(l, t), uTone.x);
  float glow = 0.14 * clamp((l - 0.80) / 0.20, 0.0, 1.0);
  vec3 colour = accent ? mix(uAccent, vec3(1.0), glow) : INK;
  fragColor = vec4(clamp(v * colour, 0.0, 1.0), 1.0);
}
