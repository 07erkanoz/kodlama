// Çalışma alanının şehir sahnesi. Onaylanan fotoğrafın beş hâli üst üste durur;
// her arsa kendi maskesinde, kendi inşaat aşamasını gösterir.
#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

const vec2 BOY = vec2(1536.0, 1024.0);
const int YER = 6;

uniform vec2 uEkran;
uniform vec3 uKam;            // fotoğrafta bakılan nokta, ölçek
uniform float uZaman;
uniform vec4 uHal[YER];       // aşama 0..3, arsanın doluluğu, taban, tepe
uniform vec4 uRenk[YER];      // ajanın rengi, ne kadar boyanacağı
uniform float uTon[YER];      // fotoğraftaki ışığın kendi tonu

uniform sampler2D uBos;
uniform sampler2D uA;
uniform sampler2D uB;
uniform sampler2D uC;
uniform sampler2D uD;
uniform sampler2D uM0;
uniform sampler2D uM1;

out vec4 fragColor;

float h2(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float ns(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(h2(i), h2(i + vec2(1.0, 0.0)), f.x),
             mix(h2(i + vec2(0.0, 1.0)), h2(i + vec2(1.0, 1.0)), f.x), f.y);
}

float ton(vec3 c) {
  float a = max(c.r, max(c.g, c.b)), d = a - min(c.r, min(c.g, c.b));
  if (d < 0.0001) return 0.0;
  float t = a == c.r ? (c.g - c.b) / d : a == c.g ? 2.0 + (c.b - c.r) / d : 4.0 + (c.r - c.g) / d;
  return fract(t / 6.0 + 1.0);
}

void main() {
  vec2 e = FlutterFragCoord().xy;
  vec2 p = uKam.xy + (e - uEkran * 0.5) / uKam.z;
  // Fotoğrafın dışı: kenardan karanlığa.
  vec2 dis = max(max(-p, p - BOY), 0.0);
  float son = exp(-dot(dis, dis) / 1500.0);
  p = mix(p, abs(p), step(p, vec2(0.0)));
  p = mix(p, 2.0 * BOY - p, step(BOY, p));

  vec2 uv = p / BOY;
  vec3 m0 = texture(uM0, uv).rgb, m1 = texture(uM1, uv).rgb;
  vec3 bos = texture(uBos, uv).rgb;
  vec3 col = bos;
  for (int i = 0; i < YER; i++) {
    float m = i == 0 ? m0.r : i == 1 ? m0.g : i == 2 ? m0.b : i == 3 ? m1.r : i == 4 ? m1.g : m1.b;
    vec4 h = uHal[i];
    if (m < 0.003) continue;
    {
      // İnşaat aşağıdan yukarı büyür: biten aşama alttan başlayıp yükselir.
      float a = floor(h.x), f = h.x - a;
      float yuk = (h.z - p.y) / max(h.z - h.w, 1.0) + 0.10 * (ns(p * 0.045) - 0.5);
      float ust = f <= 0.0 ? 0.0 : 1.0 - smoothstep(f * 1.3 - 0.16, f * 1.3, yuk);
      vec4 k = a < 0.5 ? vec4(1.0 - ust, ust, 0.0, 0.0) : a < 1.5 ? vec4(0.0, 1.0 - ust, ust, 0.0)
             : a < 2.5 ? vec4(0.0, 0.0, 1.0 - ust, ust) : vec4(0.0, 0.0, 0.0, 1.0);
      h = k * h.y;
    }
    if (dot(h, vec4(1.0)) > 0.002) {
      vec3 c = bos * (1.0 - dot(h, vec4(1.0)));
      if (h.x > 0.002) c += h.x * texture(uA, uv).rgb;
      if (h.y > 0.002) c += h.y * texture(uB, uv).rgb;
      if (h.z > 0.002) c += h.z * texture(uC, uv).rgb;
      if (h.w > 0.002) c += h.w * texture(uD, uv).rgb;
      vec4 r = uRenk[i];
      float ust = max(c.r, max(c.g, c.b));
      float doy = ust < 0.004 ? 0.0 : (ust - min(c.r, min(c.g, c.b))) / ust;
      if (r.a > 0.0) {
        // Doğal ışığın rengi ajanınkine döner; teni, ahşabı boyamaz.
        float dt = abs(ton(c) - uTon[i]);
        dt = min(dt, 1.0 - dt);
        float b = r.a * (1.0 - smoothstep(0.09, 0.17, dt));
        b *= 0.86 * smoothstep(0.35, 0.65, doy);
        c = mix(c, mix(r.rgb, vec3(1.0), 0.55 * (1.0 - doy)) * ust * mix(1.0, 1.25, doy), b);
      }
      col += m * (c - bos);
    }
  }

  // Şehirde pencereler tek tek yanıp söner, ıslak yol parıldar.
  {
    vec2 g = floor(p / vec2(9.0, 8.0));
    float k = h2(g + floor(uZaman * 0.12 + h2(g) * 9.0));
    float y = max(col.r, max(col.g, col.b));
    col *= 1.0 + (k > 0.9 ? -0.35 : 0.06 * sin(uZaman * 1.7 + k * 40.0)) * smoothstep(0.35, 0.7, y) * step(p.y, 620.0);
  }
  col = max(col, 0.0);
  // İnce film greni: büyütülen fotoğraf düz görünmesin.
  col += (h2(e + floor(uZaman * 12.0) * 7.13) - 0.5) * 0.020;
  fragColor = vec4(mix(vec3(0.012, 0.012, 0.016), col, son), 1.0);
}
