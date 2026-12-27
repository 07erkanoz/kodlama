// Yankı'nın ışık küresi: içinde akan renkler, sesle dalgalanan kenar, cam
// gibi bir parlama ve çevresine yayılan ışık. Her şey [uLevel] (sesin
// yüksekliği) ve durumların yumuşak ağırlıklarıyla (dinliyor, konuşuyor,
// çalışıyor) oynar.
#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform float uTime;
uniform float uLevel;
uniform float uListen;
uniform float uSpeak;
uniform float uWork;
uniform float uScale; // kürenin yarıçapı, kısa kenarın oranı

out vec4 fragColor;

float hash(vec3 p) {
  p = fract(p * 0.3183099 + 0.1);
  p *= 17.0;
  return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x) {
  vec3 i = floor(x);
  vec3 f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(
    mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
        mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
    mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
        mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y),
    f.z);
}

float fbm(vec3 p) {
  float a = 0.5;
  float s = 0.0;
  for (int i = 0; i < 4; i++) {
    s += a * noise(p);
    p = p * 2.03 + vec3(1.7, 9.2, 3.1);
    a *= 0.5;
  }
  return s;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float m = min(uSize.x, uSize.y);
  vec2 uv = (frag - 0.5 * uSize) / m;
  float t = uTime;
  float lvl = clamp(uLevel, 0.0, 1.4);
  float idle = clamp(1.0 - uListen - uSpeak - uWork, 0.0, 1.0);

  // Renkler: dinlerken serin mavi-turkuaz, konuşurken turkuaz-pembe ve
  // beyaz, çalışırken mor.
  vec3 deep = vec3(0.02, 0.06, 0.20);
  vec3 cyan = vec3(0.15, 0.80, 1.00);
  vec3 blue = vec3(0.20, 0.36, 1.00);
  vec3 violet = vec3(0.58, 0.32, 1.00);
  vec3 pink = vec3(1.00, 0.36, 0.72);
  vec3 cA = mix(blue, violet, uWork);
  vec3 cB = mix(cyan, pink, 0.55 * uSpeak) ;
  cB = mix(cB, vec3(0.85, 0.45, 1.0), uWork);
  vec3 cC = mix(violet, cyan, uListen * 0.6);

  // Kenar: nefes alır, sesle dalgalanır.
  float breathe = 0.018 * sin(t * 1.2) * (0.6 + idle);
  float R = uScale * (1.0 + breathe + 0.07 * lvl * (uSpeak + 0.5 * uListen));
  float d = length(uv);
  vec2 dir = d > 1e-4 ? uv / d : vec2(1.0, 0.0);
  float sp = t * (0.25 + 0.5 * uWork + 0.35 * lvl);
  float wob = fbm(vec3(dir * 1.4, sp)) - 0.5;
  float wob2 = noise(vec3(dir * 3.5, t * 1.7)) - 0.5;
  float amp = 0.06 + 0.22 * lvl * uSpeak + 0.12 * lvl * uListen + 0.05 * uWork;
  float edge = R * (1.0 + wob * amp + wob2 * amp * 0.35);
  float sd = d - edge;
  float px = 1.5 / m;

  vec3 col = vec3(0.0);
  float orbA = 0.0;

  // İç: küre yüzeyinde akan, kendi içine kıvrılan renkler.
  if (sd < px) {
    float r = clamp(d / edge, 0.0, 1.0);
    float z = sqrt(max(1.0 - r * r, 0.0));
    vec3 n = vec3(uv / edge, z);
    float rot = t * (0.10 + 0.45 * uWork);
    float cr = cos(rot), sr = sin(rot);
    vec3 q = vec3(cr * n.x - sr * n.z, n.y, sr * n.x + cr * n.z);
    float flow = t * (0.10 + 0.20 * uWork + 0.18 * lvl);
    vec3 w = vec3(fbm(q * 1.1 + vec3(0.0, 0.0, flow)),
                  fbm(q * 1.1 + vec3(5.2, 1.3, -flow)),
                  fbm(q * 1.1 + vec3(2.1, 7.7, flow * 0.7)));
    float f = fbm(q * 1.3 + 2.0 * w + vec3(0.0, flow * 1.3, 0.0));
    float g = fbm(q * 1.7 - 1.5 * w + vec3(flow, 0.0, 0.0));

    // Koyu cam: içinde yumuşak bir renk sisi ve ortada hafif bir çekirdek.
    vec3 inner = deep * 0.9;
    inner += mix(cA, cC, smoothstep(0.3, 0.7, g)) * 0.30 * smoothstep(0.25, 0.75, f);
    inner += mix(cA, cB, 0.5) * 0.22 * z * z * (0.6 + 0.4 * lvl);
    // İçinde akan ışık şeritleri: sesle parlar, çalışırken hızlanır.
    float r1 = exp(-abs(f - 0.50) * 16.0);
    float r2 = exp(-abs(g - 0.53) * 20.0);
    float r3 = exp(-abs(w.x - 0.50) * 22.0);
    inner += cB * r1 * (0.50 + 0.45 * lvl);
    inner += cC * r2 * (0.35 + 0.35 * lvl);
    inner += mix(cA, vec3(1.0), 0.2) * r3 * 0.30 * (0.5 + lvl);

    // Işık: ortası derin, kenarı parlak (fresnel), üstte cam parlaması.
    float fres = pow(1.0 - z, 2.2);
    inner += mix(cB, vec3(1.0), 0.25) * fres * (0.65 + 0.35 * lvl);
    vec3 L = normalize(vec3(-0.45, -0.55, 0.70));
    float spec = pow(max(dot(n, L), 0.0), 40.0);
    inner += vec3(1.0) * spec * 0.55;
    float soft = pow(max(dot(n, L), 0.0), 6.0);
    inner += cB * soft * 0.12;
    // Sesle içeriden aydınlanır.
    inner *= 0.85 + 0.30 * lvl + 0.15 * (1.0 - idle);
    inner *= 0.8 + 0.2 * smoothstep(0.0, 1.0, 1.0 - idle);

    float a = 1.0 - smoothstep(-px, px, sd);
    col = mix(col, inner, a);
    orbA = a;
  }

  // Dış ışık: kenardan yumuşakça sönen hale.
  float out_ = max(sd, 0.0);
  vec3 halo = mix(cA, cB, 0.5 + 0.5 * sin(atan(uv.y, uv.x) * 2.0 + t * 0.6));
  float glow = exp(-out_ / (R * (0.16 + 0.10 * lvl))) * (0.22 + 0.28 * lvl + 0.08 * uWork);
  glow += exp(-out_ / (R * 0.030)) * (0.30 + 0.25 * lvl);
  vec3 dis = halo * glow * step(-px, sd);

  // Konuşurken dışa yayılan halkalar.
  for (int k = 0; k < 3; k++) {
    float ph = fract(t * 0.45 + float(k) / 3.0);
    float rr = edge + ph * R * 0.42;
    float x = (d - rr) / (R * 0.010);
    float ring = exp(-x * x);
    dis += cB * ring * (1.0 - ph) * (1.0 - ph) * uSpeak * (0.15 + 0.45 * lvl) * step(0.0, sd);
  }

  // Dıştaki her ışık, figürün içine çizilmiş dairenin kenarına varmadan
  // söner: kare çerçeve hiçbir zeminde belli olmaz.
  col += dis * (1.0 - smoothstep(0.36, 0.495, d));

  // Yumuşak ton eşleme: parlaklar beyaza patlamasın.
  col = 1.0 - exp(-col * 1.25);
  // Saydam zemin: küre opak, ışık zeminin üstüne eklenir (önceden çarpılmış
  // alfa); figürün karesi hangi zeminde olursa olsun belli olmaz.
  float alpha = max(orbA, max(col.r, max(col.g, col.b)));
  fragColor = vec4(col, alpha);
}
