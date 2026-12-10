import * as THREE from '../vendor/three.module.min.js';

const SIMPLEX_NOISE_GLSL = /* glsl */ `
vec4 permute(vec4 x) {
  return mod(((x * 34.0) + 1.0) * x, 289.0);
}
vec4 taylorInvSqrt(vec4 r) {
  return 1.79284291400159 - 0.85373472095314 * r;
}

float snoise(vec3 v) {
  const vec2 C = vec2(1.0 / 6.0, 1.0 / 3.0);
  const vec4 D = vec4(0.0, 0.5, 1.0, 2.0);

  vec3 i  = floor(v + dot(v, C.yyy));
  vec3 x0 = v - i + dot(i, C.xxx);

  vec3 g = step(x0.yzx, x0.xyz);
  vec3 l = 1.0 - g;
  vec3 i1 = min(g.xyz, l.zxy);
  vec3 i2 = max(g.xyz, l.zxy);

  vec3 x1 = x0 - i1 + C.xxx;
  vec3 x2 = x0 - i2 + C.yyy;
  vec3 x3 = x0 - D.yyy;

  i = mod(i, 289.0);
  vec4 p = permute(
    permute(
      permute(i.z + vec4(0.0, i1.z, i2.z, 1.0))
      + i.y + vec4(0.0, i1.y, i2.y, 1.0)
    )
    + i.x + vec4(0.0, i1.x, i2.x, 1.0)
  );

  float n_ = 1.0 / 7.0;
  vec3 ns = n_ * D.wyz - D.xzx;

  vec4 j = p - 49.0 * floor(p * ns.z * ns.z);

  vec4 x_ = floor(j * ns.z);
  vec4 y_ = floor(j - 7.0 * x_);

  vec4 x = x_ * ns.x + ns.yyyy;
  vec4 y = y_ * ns.x + ns.yyyy;
  vec4 h = 1.0 - abs(x) - abs(y);

  vec4 b0 = vec4(x.xy, y.xy);
  vec4 b1 = vec4(x.zw, y.zw);

  vec4 s0 = floor(b0) * 2.0 + 1.0;
  vec4 s1 = floor(b1) * 2.0 + 1.0;
  vec4 sh = -step(h, vec4(0.0));

  vec4 a0 = b0.xzyw + s0.xzyw * sh.xxyy;
  vec4 a1 = b1.xzyw + s1.xzyw * sh.zzww;

  vec3 p0 = vec3(a0.xy, h.x);
  vec3 p1 = vec3(a0.zw, h.y);
  vec3 p2 = vec3(a1.xy, h.z);
  vec3 p3 = vec3(a1.zw, h.w);

  vec4 norm = taylorInvSqrt(vec4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3)));
  p0 *= norm.x;
  p1 *= norm.y;
  p2 *= norm.z;
  p3 *= norm.w;

  vec4 m = max(0.6 - vec4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
  m = m * m;
  return 42.0 * dot(m * m, vec4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
}
`;

const ORB_VERTEX_SHADER = /* glsl */ `
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uPulse;
uniform float uPulseWave;

varying vec3 vWorldNormal;
varying vec3 vWorldPosition;
varying float vDisplacement;
varying float vRipple;

${SIMPLEX_NOISE_GLSL}

float evalDisplacement(vec3 dir) {
  float slow = uTime * 0.28;
  float n1 = snoise(dir * 1.45 + vec3(slow, -slow * 0.65, slow * 0.45));
  float n2 = snoise(dir * 2.65 - vec3(slow * 0.55, slow * 0.85, -slow * 0.4));

  float harmonic = sin(dir.y * 3.8 - uTime * 1.35) * 0.024 * (0.55 + uMid * 1.6);
  float swell = (n1 * 0.095 + n2 * 0.038) * (1.0 + uBass * 1.15 + uPulse * 0.55);

  float lat = (dir.y * 0.5 + 0.5);
  float waveDist = abs(lat - uPulseWave);
  float ripple = exp(-waveDist * waveDist * 42.0) * uPulse * 0.11;

  return swell + harmonic + ripple;
}

void main() {
  vec3 dir = normalize(position);
  float disp = evalDisplacement(dir);
  vDisplacement = disp;

  float lat = (dir.y * 0.5 + 0.5);
  float waveDist = abs(lat - uPulseWave);
  vRipple = exp(-waveDist * waveDist * 36.0) * uPulse;

  // Estimate smooth perturbed normal via orthogonal tangent frame
  vec3 upRef = abs(dir.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
  vec3 tangent = normalize(cross(upRef, dir));
  vec3 bitangent = normalize(cross(dir, tangent));

  float eps = 0.035;
  vec3 p0 = dir * (length(position) + disp);
  vec3 dT = normalize(dir + tangent * eps);
  vec3 dB = normalize(dir + bitangent * eps);
  vec3 pT = dT * (length(position) + evalDisplacement(dT));
  vec3 pB = dB * (length(position) + evalDisplacement(dB));

  vec3 localNormal = normalize(cross(pT - p0, pB - p0));
  if (dot(localNormal, dir) < 0.0) {
    localNormal = -localNormal;
  }

  vec4 worldPos = modelMatrix * vec4(p0, 1.0);
  vWorldPosition = worldPos.xyz;
  vWorldNormal = normalize(mat3(modelMatrix) * localNormal);

  gl_Position = projectionMatrix * viewMatrix * worldPos;
}
`;

const ORB_FRAGMENT_SHADER = /* glsl */ `
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uPulse;
uniform float uScroll;

varying vec3 vWorldNormal;
varying vec3 vWorldPosition;
varying float vDisplacement;
varying float vRipple;

void main() {
  vec3 N = normalize(vWorldNormal);
  vec3 V = normalize(cameraPosition - vWorldPosition);
  float ndotv = clamp(dot(N, V), 0.0, 1.0);

  // Bespoke acoustic studio palette: deep marine ink, brushed brass, sunlit sea-glass
  vec3 coreObsidian = vec3(0.028, 0.068, 0.118); // #07111E deep marine ink
  vec3 coreIndigo   = vec3(0.055, 0.145, 0.220); // #0E2538 acoustic slate blue
  vec3 irisPrimary  = vec3(0.322, 0.722, 0.690); // #52B8B0 sea-glass teal
  vec3 irisSilk     = vec3(0.680, 0.895, 0.875); // #ADE4DF sunlit sea-glass
  vec3 studioGold   = vec3(0.910, 0.722, 0.400); // #E8B866 brushed studio brass
  vec3 goldHighlight = vec3(1.000, 0.945, 0.840); // #FFF1D6 champagne specular

  // Subtle subsurface obsidian-indigo core gradient
  float depthMix = smoothstep(-0.12, 0.14, vDisplacement);
  vec3 baseColor = mix(coreObsidian, coreIndigo, depthMix * 0.85 + 0.15);

  // Dual studio rim lights for liquid-glass silk sheen
  vec3 keyLightDir = normalize(vec3(0.72, 0.58, 0.42));
  vec3 rimLightDir = normalize(vec3(-0.78, -0.35, 0.52));

  float keyDiff = max(dot(N, keyLightDir), 0.0);
  float rimDiff = max(dot(N, rimLightDir), 0.0);

  vec3 H1 = normalize(keyLightDir + V);
  vec3 H2 = normalize(rimLightDir + V);
  float specKey = pow(max(dot(N, H1), 0.0), 42.0);
  float specRim = pow(max(dot(N, H2), 0.0), 26.0);

  // Liquid silk Fresnel envelope
  float fresnel = pow(1.0 - ndotv, 2.75);
  float sharpRim = pow(1.0 - ndotv, 5.2);

  // Blend iris & warm gold across surface angle and scroll journey
  float warmMask = smoothstep(-0.45, 0.72, N.x * 0.65 - N.y * 0.55 + sin(uTime * 0.22) * 0.18);
  warmMask = mix(warmMask, clamp(warmMask + 0.22, 0.0, 1.0), uScroll);

  vec3 fresnelColor = mix(irisPrimary, studioGold, warmMask * 0.68);
  vec3 silkEdge = mix(irisSilk, goldHighlight, warmMask * 0.58);

  vec3 color = baseColor;
  color += irisPrimary * keyDiff * 0.14;
  color += studioGold * rimDiff * 0.10;

  // Silk glass Fresnel glow
  color += fresnelColor * fresnel * (0.78 + uBass * 0.35);
  color += silkEdge * sharpRim * (0.62 + uMid * 0.3);

  // Crisp studio specular glints
  color += mix(irisSilk, vec3(1.0), 0.55) * specKey * 0.42;
  color += goldHighlight * specRim * 0.24;

  // Acoustic ripple pulse highlight
  color += mix(irisSilk, studioGold, 0.55) * vRipple * 0.75;
  color += irisPrimary * uPulse * fresnel * 0.32;

  // Subtle volumetric liquid glass transparency feel
  float alpha = mix(0.88, 0.99, fresnel);
  gl_FragColor = vec4(color, alpha);
}
`;

const HALO_VERTEX_SHADER = /* glsl */ `
varying vec2 vUv;
void main() {
  vUv = uv;
  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
}
`;

const HALO_FRAGMENT_SHADER = /* glsl */ `
uniform vec3 uColorA;
uniform vec3 uColorB;
uniform float uOpacity;
uniform float uTime;
uniform float uPulse;

varying vec2 vUv;

void main() {
  // Smooth tapered ends along the open arc
  float tipFade = smoothstep(0.0, 0.16, vUv.x) * smoothstep(1.0, 0.84, vUv.x);
  float shimmer = 0.82 + 0.18 * sin(vUv.x * 12.566 - uTime * 1.4);
  vec3 col = mix(uColorA, uColorB, vUv.x);
  float alpha = tipFade * uOpacity * shimmer * (1.0 + uPulse * 0.45);
  gl_FragColor = vec4(col, alpha);
}
`;

const ATMOSPHERE_VERTEX_SHADER = /* glsl */ `
varying vec3 vNormal;
varying vec3 vWorldPos;
void main() {
  vec4 wp = modelMatrix * vec4(position, 1.0);
  vWorldPos = wp.xyz;
  vNormal = normalize(mat3(modelMatrix) * normal);
  gl_Position = projectionMatrix * viewMatrix * wp;
}
`;

const ATMOSPHERE_FRAGMENT_SHADER = /* glsl */ `
uniform float uPulse;
uniform float uScroll;
varying vec3 vNormal;
varying vec3 vWorldPos;

void main() {
  vec3 V = normalize(cameraPosition - vWorldPos);
  float rim = pow(clamp(1.0 - abs(dot(normalize(vNormal), V)), 0.0, 1.0), 3.4);
  vec3 iris = vec3(0.322, 0.722, 0.690);
  vec3 gold = vec3(0.910, 0.722, 0.400);
  vec3 col = mix(iris, gold, 0.42 + uScroll * 0.36);
  float alpha = rim * (0.19 + uPulse * 0.14);
  gl_FragColor = vec4(col, alpha);
}
`;

const MOTES_VERTEX_SHADER = /* glsl */ `
attribute vec3 aTarget;
attribute float aScale;
attribute float aPhase;
attribute float aWarmth;

uniform float uTime;
uniform float uMorph;
uniform float uPixelRatio;
uniform float uPulse;

varying float vWarmth;
varying float vAlpha;

void main() {
  // Gentle organic drift in open ambient state
  vec3 drift = vec3(
    sin(uTime * 0.22 + aPhase) * 0.24,
    cos(uTime * 0.19 + aPhase * 1.37) * 0.20,
    sin(uTime * 0.16 + aPhase * 0.71) * 0.18
  );

  // Subtle breathing in constellation state
  vec3 constDrift = vec3(
    sin(uTime * 0.35 + aPhase) * 0.04,
    cos(uTime * 0.31 + aPhase * 1.2) * 0.04,
    sin(uTime * 0.28 + aPhase * 0.9) * 0.03
  );

  float m = smoothstep(0.0, 1.0, uMorph);
  vec3 pos = mix(position + drift, aTarget + constDrift, m);

  // Soft radial swell on pulse
  pos *= 1.0 + uPulse * 0.035;

  vec4 mvPosition = modelViewMatrix * vec4(pos, 1.0);
  float dist = max(-mvPosition.z, 1.5);

  float twinkle = 0.62 + 0.38 * sin(uTime * 1.15 + aPhase * 2.7);
  vWarmth = clamp(aWarmth + m * 0.42, 0.0, 1.0);
  vAlpha = mix(0.42, 0.78, m) * twinkle * smoothstep(22.0, 4.0, dist);

  gl_PointSize = aScale * uPixelRatio * (18.0 / dist) * (1.0 + uPulse * 0.16);
  gl_Position = projectionMatrix * mvPosition;
}
`;

const MOTES_FRAGMENT_SHADER = /* glsl */ `
varying float vWarmth;
varying float vAlpha;

void main() {
  vec2 c = gl_PointCoord - vec2(0.5);
  float r = length(c);
  if (r > 0.5) discard;

  // Silky Gaussian bokeh falloff
  float core = exp(-r * r * 14.0);
  float halo = smoothstep(0.5, 0.0, r) * 0.42;
  float mask = clamp(core + halo, 0.0, 1.0);

  vec3 irisMote = vec3(0.620, 0.865, 0.850); // sunlit sea-glass
  vec3 goldMote = vec3(0.945, 0.765, 0.435); // brushed studio brass
  vec3 col = mix(irisMote, goldMote, vWarmth);

  gl_FragColor = vec4(col, mask * vAlpha);
}
`;

function lerp(a, b, t) {
  return a + (b - a) * t;
}

function clamp(v, min, max) {
  return Math.max(min, Math.min(max, v));
}

export class AcousticSculpture {
  constructor(canvas) {
    this.canvas = canvas;
    this.disposed = false;
    this.rafId = null;
    this.isPaused = false;
    this.audioPlaying = false;
    this.audioCtx = null;
    this.analyser = null;
    this.freqData = null;
    this.masterGain = null;
    this.chimeTimer = null;

    this.time = 0;
    this.lastFrameTime = 0;
    this.pulse = 0;
    this.pulseWave = 0.5;
    this.bass = 0;
    this.mid = 0;

    this.scrollTarget = 0;
    this.scrollCurrent = 0;
    this.pointerTarget = { x: 0, y: 0 };
    this.pointerCurrent = { x: 0, y: 0 };

    this.isMobile = window.innerWidth < 820;
    this.prefersReducedMotion =
      typeof window.matchMedia === 'function' &&
      window.matchMedia('(prefers-reduced-motion: reduce)').matches;

    if (!canvas) return;

    try {
      this._initRenderer();
      this._initScene();
      this._initSculpture();
      this._initHalos();
      this._initNeedles();
      this._initMotes();
      this._bindEvents();
      this._updateScrollTarget();
      this.scrollCurrent = this.scrollTarget;
      this._applyChoreography(1.0);

      if (this.prefersReducedMotion) {
        this._renderFrame(0.016);
      } else {
        this.lastFrameTime = performance.now();
        this._loop(this.lastFrameTime);
      }
    } catch (_err) {
      // Graceful fallback: keep the clean CSS atmosphere if WebGL is unavailable.
      this.renderer = null;
    }
  }

  _initRenderer() {
    this.pixelRatio = Math.min(window.devicePixelRatio || 1, this.isMobile ? 1.5 : 2);
    this.renderer = new THREE.WebGLRenderer({
      canvas: this.canvas,
      antialias: !this.isMobile,
      alpha: true,
      powerPreference: 'high-performance',
    });
    this.renderer.setPixelRatio(this.pixelRatio);
    this.renderer.setSize(window.innerWidth, window.innerHeight, false);
    this.renderer.setClearColor(0x000000, 0);
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.08;
  }

  _initScene() {
    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(
      38,
      window.innerWidth / Math.max(window.innerHeight, 1),
      0.1,
      60
    );
    this.camera.position.set(0, 0, 8.6);

    // Root rig moved smoothly across viewport negative space during scroll
    this.rig = new THREE.Group();
    this.scene.add(this.rig);

    // Subtle studio lights for the metallic-glass acoustic needles
    const ambient = new THREE.AmbientLight(0xd2e8f2, 0.72);
    const keyLight = new THREE.DirectionalLight(0xfff1d6, 1.38);
    keyLight.position.set(5, 4, 6);
    const rimLight = new THREE.DirectionalLight(0x52b8b0, 1.05);
    rimLight.position.set(-5, -3, 3);
    this.scene.add(ambient, keyLight, rimLight);
  }

  _initSculpture() {
    const detail = this.isMobile ? 32 : 64;
    this.orbGeo = new THREE.IcosahedronGeometry(1.72, detail);
    this.orbUniforms = {
      uTime: { value: 0 },
      uBass: { value: 0 },
      uMid: { value: 0 },
      uPulse: { value: 0 },
      uPulseWave: { value: 0.5 },
      uScroll: { value: 0 },
    };

    this.orbMat = new THREE.ShaderMaterial({
      vertexShader: ORB_VERTEX_SHADER,
      fragmentShader: ORB_FRAGMENT_SHADER,
      uniforms: this.orbUniforms,
      transparent: true,
      depthWrite: true,
    });

    this.orbMesh = new THREE.Mesh(this.orbGeo, this.orbMat);
    this.rig.add(this.orbMesh);

    // Soft atmospheric rim shell hugging the orb
    this.atmoGeo = new THREE.SphereGeometry(2.04, 32, 32);
    this.atmoUniforms = {
      uPulse: { value: 0 },
      uScroll: { value: 0 },
    };
    this.atmoMat = new THREE.ShaderMaterial({
      vertexShader: ATMOSPHERE_VERTEX_SHADER,
      fragmentShader: ATMOSPHERE_FRAGMENT_SHADER,
      uniforms: this.atmoUniforms,
      transparent: true,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
      side: THREE.BackSide,
    });
    this.atmoMesh = new THREE.Mesh(this.atmoGeo, this.atmoMat);
    this.rig.add(this.atmoMesh);
  }

  _initHalos() {
    this.haloGroup = new THREE.Group();
    this.rig.add(this.haloGroup);

    // Halo 1: Warm Studio Gold open ribbon arc
    this.haloGoldGeo = new THREE.TorusGeometry(2.26, 0.011, 12, 160, Math.PI * 1.42);
    this.haloGoldMat = new THREE.ShaderMaterial({
      vertexShader: HALO_VERTEX_SHADER,
      fragmentShader: HALO_FRAGMENT_SHADER,
      uniforms: {
        uColorA: { value: new THREE.Color('#E8B866') },
        uColorB: { value: new THREE.Color('#FFF0CF') },
        uOpacity: { value: 0.64 },
        uTime: { value: 0 },
        uPulse: { value: 0 },
      },
      transparent: true,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });
    this.haloGold = new THREE.Mesh(this.haloGoldGeo, this.haloGoldMat);
    this.haloGold.rotation.set(1.12, 0.34, 0.45);
    this.haloGroup.add(this.haloGold);

    // Halo 2: Acoustic Iris refined counter-arc
    this.haloIrisGeo = new THREE.TorusGeometry(2.58, 0.0085, 12, 160, Math.PI * 1.28);
    this.haloIrisMat = new THREE.ShaderMaterial({
      vertexShader: HALO_VERTEX_SHADER,
      fragmentShader: HALO_FRAGMENT_SHADER,
      uniforms: {
        uColorA: { value: new THREE.Color('#52B8B0') },
        uColorB: { value: new THREE.Color('#C4EFEA') },
        uOpacity: { value: 0.46 },
        uTime: { value: 0 },
        uPulse: { value: 0 },
      },
      transparent: true,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });
    this.haloIris = new THREE.Mesh(this.haloIrisGeo, this.haloIrisMat);
    this.haloIris.rotation.set(-0.96, 0.58, -0.72);
    this.haloGroup.add(this.haloIris);
  }

  _initNeedles() {
    this.needleCount = 96;
    this.needleRadius = 2.38;
    this.needleGeo = new THREE.CylinderGeometry(0.007, 0.007, 0.28, 6);
    this.needleMat = new THREE.MeshStandardMaterial({
      color: 0xffffff,
      roughness: 0.25,
      metalness: 0.65,
      transparent: true,
      opacity: 0.58,
      emissive: new THREE.Color('#133348'),
      emissiveIntensity: 0.45,
    });

    this.needles = new THREE.InstancedMesh(this.needleGeo, this.needleMat, this.needleCount);
    this.needleGroup = new THREE.Group();
    this.needleGroup.rotation.set(0.42, -0.22, 0.14);
    this.needleGroup.add(this.needles);
    this.rig.add(this.needleGroup);

    this._dummy = new THREE.Object3D();
    const irisColor = new THREE.Color('#78CFC7');
    const goldColor = new THREE.Color('#E8B866');
    const tempColor = new THREE.Color();

    for (let i = 0; i < this.needleCount; i++) {
      const t = i / this.needleCount;
      const blend = 0.5 + 0.5 * Math.sin(t * Math.PI * 2.0 - 0.6);
      tempColor.copy(irisColor).lerp(goldColor, blend * 0.72);
      this.needles.setColorAt(i, tempColor);
    }
    if (this.needles.instanceColor) {
      this.needles.instanceColor.needsUpdate = true;
    }
    this._updateNeedles(0);
  }

  _initMotes() {
    const count = 1400;
    const positions = new Float32Array(count * 3);
    const targets = new Float32Array(count * 3);
    const scales = new Float32Array(count);
    const phases = new Float32Array(count);
    const warmth = new Float32Array(count);

    const goldenAngle = Math.PI * (3 - Math.sqrt(5));

    for (let i = 0; i < count; i++) {
      const i3 = i * 3;

      // Ambient airy shell around the viewport
      const u = Math.random();
      const v = Math.random();
      const theta = u * Math.PI * 2;
      const phi = Math.acos(2 * v - 1);
      const radius = 2.8 + Math.pow(Math.random(), 0.75) * 6.8;

      positions[i3] = radius * Math.sin(phi) * Math.cos(theta) * 1.25;
      positions[i3 + 1] = radius * Math.cos(phi) * 0.85;
      positions[i3 + 2] = radius * Math.sin(phi) * Math.sin(theta) * 0.75 - 1.2;

      // Warm golden memory constellation (graceful harmonic Fibonacci spiral disk)
      const frac = i / count;
      const ringR = 1.9 + Math.sqrt(frac) * 4.4;
      const angle = i * goldenAngle;
      const elevation = Math.sin(frac * Math.PI * 3.0) * 0.65;

      targets[i3] = Math.cos(angle) * ringR * 1.18;
      targets[i3 + 1] = Math.sin(angle) * ringR * 0.72 + elevation * 0.35;
      targets[i3 + 2] = Math.cos(angle * 2.0) * 0.9 - 1.0;

      scales[i] = 0.75 + Math.pow(Math.random(), 2.2) * 2.6;
      phases[i] = Math.random() * Math.PI * 2;
      warmth[i] = Math.random() * 0.75;
    }

    this.motesGeo = new THREE.BufferGeometry();
    this.motesGeo.setAttribute('position', new THREE.BufferAttribute(positions, 3));
    this.motesGeo.setAttribute('aTarget', new THREE.BufferAttribute(targets, 3));
    this.motesGeo.setAttribute('aScale', new THREE.BufferAttribute(scales, 1));
    this.motesGeo.setAttribute('aPhase', new THREE.BufferAttribute(phases, 1));
    this.motesGeo.setAttribute('aWarmth', new THREE.BufferAttribute(warmth, 1));

    this.motesUniforms = {
      uTime: { value: 0 },
      uMorph: { value: 0 },
      uPixelRatio: { value: this.pixelRatio },
      uPulse: { value: 0 },
    };

    this.motesMat = new THREE.ShaderMaterial({
      vertexShader: MOTES_VERTEX_SHADER,
      fragmentShader: MOTES_FRAGMENT_SHADER,
      uniforms: this.motesUniforms,
      transparent: true,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });

    this.motes = new THREE.Points(this.motesGeo, this.motesMat);
    this.scene.add(this.motes);
  }

  _bindEvents() {
    this._onResize = () => {
      if (this.disposed || !this.renderer) return;
      this.isMobile = window.innerWidth < 820;
      this.pixelRatio = Math.min(window.devicePixelRatio || 1, this.isMobile ? 1.5 : 2);
      this.camera.aspect = window.innerWidth / Math.max(window.innerHeight, 1);
      this.camera.updateProjectionMatrix();
      this.renderer.setPixelRatio(this.pixelRatio);
      this.renderer.setSize(window.innerWidth, window.innerHeight, false);
      if (this.motesUniforms) {
        this.motesUniforms.uPixelRatio.value = this.pixelRatio;
      }
      if (this.prefersReducedMotion) {
        this._applyChoreography(1.0);
        this._renderFrame(0.016);
      }
    };

    this._onScroll = () => {
      this._updateScrollTarget();
      if (this.prefersReducedMotion && !this.disposed && this.renderer) {
        this.scrollCurrent = this.scrollTarget;
        this._applyChoreography(1.0);
        this._renderFrame(0.016);
      }
    };

    this._onPointerMove = (e) => {
      const nx = (e.clientX / Math.max(window.innerWidth, 1)) * 2 - 1;
      const ny = -(e.clientY / Math.max(window.innerHeight, 1)) * 2 + 1;
      this.pointerTarget.x = clamp(nx, -1, 1);
      this.pointerTarget.y = clamp(ny, -1, 1);
    };

    this._onVisibility = () => {
      if (document.hidden) {
        this.isPaused = true;
        if (this.rafId !== null) {
          cancelAnimationFrame(this.rafId);
          this.rafId = null;
        }
      } else {
        this.isPaused = false;
        if (!this.disposed && !this.prefersReducedMotion && this.renderer && this.rafId === null) {
          this.lastFrameTime = performance.now();
          this._loop(this.lastFrameTime);
        }
      }
    };

    window.addEventListener('resize', this._onResize, { passive: true });
    window.addEventListener('scroll', this._onScroll, { passive: true });
    window.addEventListener('pointermove', this._onPointerMove, { passive: true });
    document.addEventListener('visibilitychange', this._onVisibility);
  }

  _updateScrollTarget() {
    const doc = document.documentElement;
    const maxScroll = Math.max(doc.scrollHeight - window.innerHeight, 1);
    this.scrollTarget = clamp(window.scrollY / maxScroll, 0, 1);
  }

  _sampleKeyframes(s) {
    // 5 smooth architectural keyframes framing the sculpture in open negative space
    if (this.isMobile) {
      const kf = [
        { p: 0.0, x: 0.0, y: 0.55, z: -1.45, scale: 0.68 },
        { p: 0.28, x: 0.0, y: 0.25, z: -2.0, scale: 0.60 },
        { p: 0.55, x: 0.0, y: 0.0, z: -2.15, scale: 0.58 },
        { p: 0.80, x: 0.0, y: -0.2, z: -2.35, scale: 0.56 },
        { p: 1.0, x: 0.0, y: -0.3, z: -2.5, scale: 0.54 },
      ];
      return this._interpKeyframes(kf, s);
    }

    const kf = [
      // Act 1 Hero: Monumental centered living sculpture behind full-width display typography
      { p: 0.0, x: 0.0, y: 0.08, z: -0.35, scale: 1.06 },
      // Act 2 Beat 1 (text left, phone right): glide gently left-back
      { p: 0.24, x: -2.42, y: 0.12, z: -1.25, scale: 0.78 },
      // Act 2 Beat 2 (reversed: studio panel left, text right): glide softly to right
      { p: 0.46, x: 2.48, y: -0.06, z: -1.18, scale: 0.80 },
      // Act 2 Beat 3 (text left, ask panel right): glide softly to left
      { p: 0.68, x: -2.42, y: -0.1, z: -1.25, scale: 0.80 },
      // Act 3 & 4 Compare / Download / FAQ: serene centered golden memory constellation
      { p: 0.88, x: 0.0, y: -0.24, z: -2.2, scale: 0.70 },
      { p: 1.0, x: 0.0, y: -0.36, z: -2.45, scale: 0.66 },
    ];
    return this._interpKeyframes(kf, s);
  }

  _interpKeyframes(kf, s) {
    if (s <= kf[0].p) return kf[0];
    for (let i = 0; i < kf.length - 1; i++) {
      const a = kf[i];
      const b = kf[i + 1];
      if (s >= a.p && s <= b.p) {
        const raw = (s - a.p) / Math.max(b.p - a.p, 0.0001);
        // Smoothstep easing for silky museum motion
        const t = raw * raw * (3 - 2 * raw);
        return {
          x: lerp(a.x, b.x, t),
          y: lerp(a.y, b.y, t),
          z: lerp(a.z, b.z, t),
          scale: lerp(a.scale, b.scale, t),
        };
      }
    }
    return kf[kf.length - 1];
  }

  _applyChoreography(damp) {
    if (!this.rig) return;
    const pose = this._sampleKeyframes(this.scrollCurrent);
    const px = this.pointerCurrent.x * 0.22;
    const py = this.pointerCurrent.y * 0.16;

    this.rig.position.x = lerp(this.rig.position.x, pose.x + px, damp);
    this.rig.position.y = lerp(this.rig.position.y, pose.y + py, damp);
    this.rig.position.z = lerp(this.rig.position.z, pose.z, damp);

    const curScale = lerp(this.rig.scale.x, pose.scale, damp);
    this.rig.scale.setScalar(curScale);

    // Softly gather motes into warm golden constellation as user scrolls through acts
    const morph = clamp((this.scrollCurrent - 0.18) / 0.68, 0, 1);
    if (this.motesUniforms) {
      this.motesUniforms.uMorph.value = morph;
    }
    if (this.orbUniforms) {
      this.orbUniforms.uScroll.value = this.scrollCurrent;
    }
    if (this.atmoUniforms) {
      this.atmoUniforms.uScroll.value = this.scrollCurrent;
    }
  }

  _updateAudioLevels() {
    if (this.audioPlaying && this.analyser && this.freqData) {
      this.analyser.getByteFrequencyData(this.freqData);
      let bassSum = 0;
      for (let i = 1; i <= 10; i++) bassSum += this.freqData[i];
      let midSum = 0;
      for (let i = 11; i <= 36; i++) midSum += this.freqData[i];

      const targetBass = (bassSum / (10 * 255)) * 1.15;
      const targetMid = (midSum / (26 * 255)) * 1.15;
      this.bass = lerp(this.bass, targetBass, 0.14);
      this.mid = lerp(this.mid, targetMid, 0.14);
    } else {
      // Calm procedural acoustic breathing
      const procBass = 0.12 + 0.08 * Math.sin(this.time * 0.9) + 0.04 * Math.sin(this.time * 1.7);
      const procMid = 0.1 + 0.07 * Math.cos(this.time * 1.15);
      this.bass = lerp(this.bass, procBass, 0.08);
      this.mid = lerp(this.mid, procMid, 0.08);
    }
  }

  _updateNeedles(time) {
    if (!this.needles) return;
    const count = this.needleCount;
    const hasFFT = this.audioPlaying && this.analyser && this.freqData;

    for (let i = 0; i < count; i++) {
      const angle = (i / count) * Math.PI * 2;
      let amp = 0.0;

      if (hasFFT) {
        const bin = Math.min(Math.floor((i / count) * 48) + 2, this.freqData.length - 1);
        amp = this.freqData[bin] / 255;
      } else {
        const wave1 = Math.sin(angle * 3.0 - time * 1.15) * 0.5 + 0.5;
        const wave2 = Math.cos(angle * 5.0 + time * 0.72) * 0.5 + 0.5;
        amp = wave1 * 0.34 + wave2 * 0.18;
      }

      const pulseBoost = this.pulse * (0.45 + 0.55 * Math.sin(angle * 4.0 + time * 4.0));
      const lenScale = 0.45 + amp * 1.35 + pulseBoost * 0.95;
      const r = this.needleRadius + (lenScale - 0.45) * 0.09 + this.pulse * 0.08;

      this._dummy.position.set(Math.cos(angle) * r, Math.sin(angle) * r, 0);
      this._dummy.rotation.set(0, 0, angle - Math.PI * 0.5);
      this._dummy.scale.set(1, lenScale, 1);
      this._dummy.updateMatrix();
      this.needles.setMatrixAt(i, this._dummy.matrix);
    }

    this.needles.instanceMatrix.needsUpdate = true;
  }

  _renderFrame(dt) {
    if (!this.renderer || this.disposed) return;

    this.time += dt;
    this._updateAudioLevels();

    // Smooth scroll & pointer damping
    this.scrollCurrent = lerp(this.scrollCurrent, this.scrollTarget, 0.065);
    this.pointerCurrent.x = lerp(this.pointerCurrent.x, this.pointerTarget.x, 0.05);
    this.pointerCurrent.y = lerp(this.pointerCurrent.y, this.pointerTarget.y, 0.05);

    // Decay interactive pulse smoothly and sweep ripple across orb
    if (this.pulse > 0.001) {
      this.pulse *= Math.pow(0.24, dt);
      this.pulseWave = (this.pulseWave + dt * 0.85) % 1.25;
    } else {
      this.pulse = 0;
    }

    this._applyChoreography(0.08);

    // Update shader uniforms
    this.orbUniforms.uTime.value = this.time;
    this.orbUniforms.uBass.value = this.bass;
    this.orbUniforms.uMid.value = this.mid;
    this.orbUniforms.uPulse.value = this.pulse;
    this.orbUniforms.uPulseWave.value = this.pulseWave;
    this.atmoUniforms.uPulse.value = this.pulse;

    this.haloGoldMat.uniforms.uTime.value = this.time;
    this.haloGoldMat.uniforms.uPulse.value = this.pulse;
    this.haloIrisMat.uniforms.uTime.value = this.time;
    this.haloIrisMat.uniforms.uPulse.value = this.pulse;

    this.motesUniforms.uTime.value = this.time;
    this.motesUniforms.uPulse.value = this.pulse;

    // Serene rotational motion
    this.orbMesh.rotation.y = this.time * 0.12 + this.scrollCurrent * 1.1;
    this.orbMesh.rotation.x = Math.sin(this.time * 0.16) * 0.12;

    this.haloGold.rotation.z = 0.45 + this.time * 0.11;
    this.haloGold.rotation.x = 1.12 + Math.sin(this.time * 0.24) * 0.08;
    this.haloIris.rotation.z = -0.72 - this.time * 0.085;
    this.haloIris.rotation.y = 0.58 + Math.cos(this.time * 0.21) * 0.09;

    this.needleGroup.rotation.z = 0.14 + this.time * 0.06;
    this.needleGroup.rotation.x = 0.42 + Math.sin(this.time * 0.18) * 0.07;

    this.motes.rotation.y = this.time * 0.018 + this.pointerCurrent.x * 0.04;
    this.motes.rotation.x = this.pointerCurrent.y * 0.03;

    this._updateNeedles(this.time);
    this.renderer.render(this.scene, this.camera);
  }

  _loop(now) {
    if (this.disposed || this.isPaused) return;
    this.rafId = requestAnimationFrame((t) => this._loop(t));
    const dt = Math.min((now - this.lastFrameTime) / 1000, 0.05);
    this.lastFrameTime = now;
    this._renderFrame(dt);
  }

  triggerPulse(strength = 1.0) {
    this.pulse = Math.min(1.6, Math.max(this.pulse, clamp(strength, 0.2, 1.6)));
    this.pulseWave = 0.02;

    if (this.audioPlaying && this.audioCtx && this.masterGain) {
      this._playChimeNote(587.33 * (1 + Math.random() * 0.25), 0.075, 1.4);
    }

    if (this.prefersReducedMotion && this.renderer && !this.disposed) {
      this._renderFrame(0.016);
    }
  }

  _playChimeNote(freq, volume = 0.06, duration = 2.4) {
    if (!this.audioCtx || !this.masterGain || this.audioCtx.state !== 'running') return;
    const now = this.audioCtx.currentTime;
    const osc = this.audioCtx.createOscillator();
    const gain = this.audioCtx.createGain();
    osc.type = 'sine';
    osc.frequency.setValueAtTime(freq, now);

    gain.gain.setValueAtTime(0.0001, now);
    gain.gain.exponentialRampToValueAtTime(volume, now + 0.08);
    gain.gain.exponentialRampToValueAtTime(0.0001, now + duration);

    osc.connect(gain);
    gain.connect(this.masterGain);
    osc.start(now);
    osc.stop(now + duration + 0.05);
  }

  _setupAudio() {
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    if (!AudioCtx) return false;

    const ctx = new AudioCtx();
    const master = ctx.createGain();
    master.gain.setValueAtTime(0.0001, ctx.currentTime);

    const filter = ctx.createBiquadFilter();
    filter.type = 'lowpass';
    filter.frequency.setValueAtTime(1150, ctx.currentTime);
    filter.Q.setValueAtTime(0.7, ctx.currentTime);

    const analyser = ctx.createAnalyser();
    analyser.fftSize = 256;
    analyser.smoothingTimeConstant = 0.86;

    // Slow gentle LFO breathing on the studio filter
    const lfo = ctx.createOscillator();
    const lfoGain = ctx.createGain();
    lfo.frequency.setValueAtTime(0.14, ctx.currentTime);
    lfoGain.gain.setValueAtTime(340, ctx.currentTime);
    lfo.connect(lfoGain);
    lfoGain.connect(filter.frequency);
    lfo.start();

    // Warm Dmaj9 ambient studio drone (D3, A3, E4, F#4)
    const freqs = [146.83, 220.0, 329.63, 369.99];
    const gains = [0.075, 0.055, 0.032, 0.024];
    this._oscillators = freqs.map((f, idx) => {
      const osc = ctx.createOscillator();
      const g = ctx.createGain();
      osc.type = idx === 0 ? 'sine' : 'triangle';
      osc.frequency.setValueAtTime(f, ctx.currentTime);
      osc.detune.setValueAtTime((idx - 1.5) * 4.5, ctx.currentTime);
      g.gain.setValueAtTime(gains[idx], ctx.currentTime);
      osc.connect(g);
      g.connect(filter);
      osc.start();
      return osc;
    });
    this._lfo = lfo;

    filter.connect(master);
    master.connect(analyser);
    analyser.connect(ctx.destination);

    this.audioCtx = ctx;
    this.masterGain = master;
    this.analyser = analyser;
    this.freqData = new Uint8Array(analyser.frequencyBinCount);
    return true;
  }

  async toggleAudio() {
    if (this.disposed) return false;

    if (!this.audioCtx) {
      const ok = this._setupAudio();
      if (!ok) return false;
    }

    if (!this.audioPlaying) {
      try {
        if (this.audioCtx.state === 'suspended') {
          await this.audioCtx.resume();
        }
        const now = this.audioCtx.currentTime;
        this.masterGain.gain.cancelScheduledValues(now);
        this.masterGain.gain.setValueAtTime(Math.max(this.masterGain.gain.value, 0.0001), now);
        this.masterGain.gain.exponentialRampToValueAtTime(0.42, now + 0.65);

        this.audioPlaying = true;
        this.triggerPulse(0.95);

        // Occasional crystalline harmonic chimes
        const scale = [587.33, 659.25, 739.99, 880.0, 1108.73];
        this._playChimeNote(587.33, 0.065, 2.6);
        this.chimeTimer = window.setInterval(() => {
          if (!this.audioPlaying || document.hidden) return;
          const note = scale[Math.floor(Math.random() * scale.length)];
          this._playChimeNote(note, 0.045, 2.8);
        }, 4200);

        return true;
      } catch (_err) {
        return false;
      }
    } else {
      this.audioPlaying = false;
      if (this.chimeTimer !== null) {
        clearInterval(this.chimeTimer);
        this.chimeTimer = null;
      }
      if (this.audioCtx && this.masterGain) {
        const now = this.audioCtx.currentTime;
        this.masterGain.gain.cancelScheduledValues(now);
        this.masterGain.gain.setValueAtTime(Math.max(this.masterGain.gain.value, 0.0001), now);
        this.masterGain.gain.exponentialRampToValueAtTime(0.0001, now + 0.35);
      }
      return false;
    }
  }

  dispose() {
    this.disposed = true;
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
    if (this.chimeTimer !== null) {
      clearInterval(this.chimeTimer);
      this.chimeTimer = null;
    }

    window.removeEventListener('resize', this._onResize);
    window.removeEventListener('scroll', this._onScroll);
    window.removeEventListener('pointermove', this._onPointerMove);
    document.removeEventListener('visibilitychange', this._onVisibility);

    if (this.audioCtx) {
      this.audioCtx.close().catch(() => {});
      this.audioCtx = null;
    }

    const geometries = [
      this.orbGeo,
      this.atmoGeo,
      this.haloGoldGeo,
      this.haloIrisGeo,
      this.needleGeo,
      this.motesGeo,
    ];
    geometries.forEach((g) => g && g.dispose());

    const materials = [
      this.orbMat,
      this.atmoMat,
      this.haloGoldMat,
      this.haloIrisMat,
      this.needleMat,
      this.motesMat,
    ];
    materials.forEach((m) => m && m.dispose());

    if (this.renderer) {
      this.renderer.dispose();
      this.renderer = null;
    }
  }
}
