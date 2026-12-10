/**
 * PodLocal — Acoustic Knowledge Core (Three.js r170 Custom GLSL Engine)
 *
 * A scroll-choreographed, audio-reactive 3D acoustic sculpture representing
 * raw podcast soundwaves transforming through Apple Silicon MLX neural compute
 * into an interconnected bilingual knowledge constellation.
 */
import * as THREE from '../vendor/three.module.min.js';

const CORE_VERTEX_SHADER = /* glsl */ `
  uniform float uTime;
  uniform float uBass;
  uniform float uMid;
  uniform float uHigh;
  uniform float uPulse;
  uniform float uMorphSilicon;
  uniform float uMorphGraph;
  uniform vec2 uPointer;

  varying vec3 vNormal;
  varying vec3 vWorldPos;
  varying float vDisplacement;
  varying vec3 vLocalPos;

  // Compact 3D Simplex Noise (Ashima / Gustavson)
  vec4 permute(vec4 x) { return mod(((x * 34.0) + 1.0) * x, 289.0); }
  vec4 taylorInvSqrt(vec4 r) { return 1.79284291400159 - 0.85373472095314 * r; }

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
    vec4 p = permute(permute(permute(
              i.z + vec4(0.0, i1.z, i2.z, 1.0))
            + i.y + vec4(0.0, i1.y, i2.y, 1.0))
            + i.x + vec4(0.0, i1.x, i2.x, 1.0));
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
    p0 *= norm.x; p1 *= norm.y; p2 *= norm.z; p3 *= norm.w;
    vec4 m = max(0.6 - vec4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
    m = m * m;
    return 42.0 * dot(m * m, vec4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
  }

  void main() {
    vec3 pos = position;
    vec3 dir = normalize(pos);
    float t = uTime * 0.42;

    // Multi-octave acoustic harmonic wave
    float n1 = snoise(dir * 1.9 + vec3(t, -t * 0.65, t * 0.45));
    float n2 = snoise(dir * 3.8 - vec3(t * 0.9, t * 1.1, -t * 0.5)) * 0.45;
    float standing = sin(dir.y * 9.0 - uTime * 2.2) * 0.085
                   + cos(dir.x * 7.0 + uTime * 1.6) * 0.06;

    // Silicon crystal faceting harmonic when in Silicon phase
    float siliconFacet = (sin(dir.x * 12.0) * sin(dir.y * 12.0) * sin(dir.z * 12.0)) * 0.14 * uMorphSilicon;

    // Shockwave pulse from click/interaction
    float ripple = sin(dir.y * 14.0 - uTime * 8.0) * uPulse * 0.24;

    float audioEnergy = 0.22 + uBass * 0.36 + uMid * 0.22 + uHigh * 0.14;
    float disp = (n1 * 0.24 + n2 * 0.15 + standing) * (1.0 + audioEnergy * 1.15)
               + siliconFacet + ripple;

    // Shrink core smoothly when morphing into full 3D Knowledge Graph
    float scaleFactor = mix(1.0, 0.72, uMorphGraph);
    vec3 displaced = (pos + normal * disp) * scaleFactor;

    // Subtle pointer attraction
    displaced.x += uPointer.x * 0.08 * (1.0 - uMorphGraph * 0.5);
    displaced.y += uPointer.y * 0.08 * (1.0 - uMorphGraph * 0.5);

    vDisplacement = disp;
    vLocalPos = displaced;
    vec4 worldPosition = modelMatrix * vec4(displaced, 1.0);
    vWorldPos = worldPosition.xyz;
    vNormal = normalize(normalMatrix * normal);

    gl_Position = projectionMatrix * viewMatrix * worldPosition;
  }
`;

const CORE_FRAGMENT_SHADER = /* glsl */ `
  uniform float uTime;
  uniform float uBass;
  uniform float uMid;
  uniform float uPulse;
  uniform float uMorphSilicon;
  uniform float uMorphGraph;

  varying vec3 vNormal;
  varying vec3 vWorldPos;
  varying float vDisplacement;
  varying vec3 vLocalPos;

  void main() {
    vec3 viewDir = normalize(cameraPosition - vWorldPos);
    vec3 N = normalize(vNormal);
    float ndotv = clamp(dot(N, viewDir), 0.0, 1.0);
    float fresnel = pow(1.0 - ndotv, 2.75);

    // Signature PodLocal Acoustic Studio palette
    vec3 obsidian   = vec3(0.043, 0.047, 0.082); // #0B0C15
    vec3 deepIris   = vec3(0.245, 0.165, 0.780); // deep indigo
    vec3 irisGlow   = vec3(0.560, 0.480, 1.000); // #8F7AFF Acoustic Iris
    vec3 warmBrass  = vec3(0.961, 0.718, 0.192); // #F5B731 Warm Studio Brass
    vec3 cyanSilicon = vec3(0.220, 0.741, 0.973); // #38BDF8 MLX Cyan

    // Elevation-driven color band
    float crest = smoothstep(-0.18, 0.34, vDisplacement);
    vec3 baseCol = mix(obsidian, deepIris * 0.65, crest * 0.85);

    // Topographic acoustic contour lines etched on surface
    float contourFreq = mix(26.0, 38.0, uMorphSilicon);
    float contour = abs(fract(vDisplacement * contourFreq + uTime * 0.25) - 0.5);
    float lineMask = 1.0 - smoothstep(0.0, 0.055, contour);

    // Phase-aware accent shift: Listen (Iris + Brass) -> Distill (Luminous Gold-Cyan Clarity) -> Remember (Warm Brass Constellation)
    vec3 phaseAccent = mix(irisGlow, mix(warmBrass, cyanSilicon, 0.45), uMorphSilicon * 0.78);
    phaseAccent = mix(phaseAccent, warmBrass, uMorphGraph * 0.65);

    // Rim specular + warm brass highlights on highest acoustic peaks
    float peakBrass = smoothstep(0.14, 0.40, vDisplacement) * (0.62 + uBass * 0.65 + uPulse * 0.8);
    vec3 color = baseCol;
    color += phaseAccent * fresnel * (1.28 + uMid * 0.7 + uPulse * 0.9);
    color += warmBrass * peakBrass * (0.45 + fresnel * 0.85);
    color += mix(irisGlow, warmBrass, crest) * lineMask * (0.22 + fresnel * 0.42);

    // Subtle key light reflection from upper-right
    vec3 lightDir = normalize(vec3(0.6, 0.8, 0.5));
    float spec = pow(max(dot(reflect(-lightDir, N), viewDir), 0.0), 28.0);
    color += vec3(0.95, 0.94, 1.0) * spec * 0.38;

    float alpha = mix(0.96, 0.82, uMorphGraph);
    gl_FragColor = vec4(color, alpha);
  }
`;

const PARTICLE_VERTEX_SHADER = /* glsl */ `
  attribute vec3 aPosTurbine;
  attribute vec3 aPosGraph;
  attribute float aSize;
  attribute float aColorMix;
  attribute float aPhase;

  uniform float uTime;
  uniform float uMorphSilicon;
  uniform float uMorphGraph;
  uniform float uBass;
  uniform float uPulse;
  uniform float uPixelRatio;

  varying float vColorMix;
  varying float vAlpha;

  void main() {
    // Smooth GPU-side morphing between 3 spatial formations
    vec3 pWave = position;
    float angle = uTime * 0.14 + aPhase * 0.25;
    float s = sin(angle);
    float c = cos(angle);
    pWave.xz = mat2(c, -s, s, c) * pWave.xz;
    pWave.y += sin(uTime * 0.9 + aPhase * 6.283) * (0.14 + uBass * 0.35);

    vec3 pTurb = aPosTurbine;
    float tAng = uTime * 0.48 + length(pTurb.xy) * 0.35;
    float st = sin(tAng);
    float ct = cos(tAng);
    pTurb.xy = mat2(ct, -st, st, ct) * pTurb.xy;
    pTurb.z += sin(uTime * 2.4 + aPhase * 12.0) * 0.18;

    vec3 pGraph = aPosGraph;
    float gAng = uTime * 0.11;
    pGraph.xz = mat2(cos(gAng), -sin(gAng), sin(gAng), cos(gAng)) * pGraph.xz;
    pGraph.y += cos(uTime * 0.6 + aPhase * 6.283) * 0.12;

    vec3 pos = mix(pWave, pTurb, uMorphSilicon);
    pos = mix(pos, pGraph, uMorphGraph);

    // Shockwave expansion on click
    pos += normalize(pos + vec3(0.0001)) * uPulse * 0.42;

    vec4 mvPosition = modelViewMatrix * vec4(pos, 1.0);
    gl_Position = projectionMatrix * mvPosition;

    float distScale = 240.0 / max(-mvPosition.z, 1.0);
    gl_PointSize = clamp(aSize * uPixelRatio * distScale * (1.0 + uBass * 0.35 + uPulse * 0.4), 1.5, 22.0);

    vColorMix = aColorMix;
    vAlpha = clamp(0.32 + 0.55 * smoothstep(26.0, 4.0, -mvPosition.z), 0.18, 0.95);
  }
`;

const PARTICLE_FRAGMENT_SHADER = /* glsl */ `
  uniform float uMorphSilicon;
  uniform float uMorphGraph;

  varying float vColorMix;
  varying float vAlpha;

  void main() {
    vec2 uv = gl_PointCoord - 0.5;
    float d = length(uv);
    if (d > 0.5) discard;

    float glow = pow(1.0 - d * 2.0, 2.2);

    vec3 iris   = vec3(0.588, 0.510, 1.000); // #9682FF
    vec3 brass  = vec3(0.961, 0.718, 0.192); // #F5B731
    vec3 cyan   = vec3(0.220, 0.741, 0.973); // #38BDF8
    vec3 emerald = vec3(0.290, 0.871, 0.502); // #4ADE80

    vec3 speakerCol = mix(iris, brass, smoothstep(0.35, 0.75, vColorMix));
    vec3 siliconCol = mix(cyan, iris, vColorMix);
    vec3 graphCol   = mix(brass, emerald, smoothstep(0.45, 0.95, vColorMix));

    vec3 col = mix(speakerCol, siliconCol, uMorphSilicon * 0.85);
    col = mix(col, graphCol, uMorphGraph * 0.65);

    gl_FragColor = vec4(col * 1.25, glow * vAlpha);
  }
`;

export class AcousticCoreScene {
  constructor(canvas) {
    this.canvas = canvas;
    this.reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    this.isMobile = window.innerWidth < 768;

    this.pointer = new THREE.Vector2(0, 0);
    this.pointerTarget = new THREE.Vector2(0, 0);
    this.scrollProgress = 0;
    this.targetScroll = 0;

    // Manual mode override: null (scroll-driven) | 'wave' | 'silicon' | 'graph'
    this.modeOverride = null;
    this.morphSilicon = 0;
    this.morphGraph = 0;
    this.pulse = 0;

    // Audio engine state
    this.audioActive = false;
    this.audioCtx = null;
    this.analyser = null;
    this.freqData = null;
    this.audioEl = null;
    this.synthNodes = null;
    this.bass = 0;
    this.mid = 0;
    this.high = 0;

    this.rafId = null;
    this.clock = new THREE.Clock();
    this.disposed = false;

    this._initRenderer();
    this._initScene();
    this._buildCore();
    this._buildRingsAndSpectrometer();
    this._buildParticleConstellation();
    this._buildKnowledgeGraphHubs();
    this._bindEvents();
    this._animate();
  }

  _initRenderer() {
    this.renderer = new THREE.WebGLRenderer({
      canvas: this.canvas,
      antialias: !this.isMobile,
      alpha: true,
      powerPreference: 'high-performance',
    });
    this.pixelRatio = Math.min(window.devicePixelRatio || 1, this.isMobile ? 1.5 : 2);
    this.renderer.setPixelRatio(this.pixelRatio);
    this.renderer.setSize(window.innerWidth, window.innerHeight, false);
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.15;
  }

  _initScene() {
    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(44, window.innerWidth / window.innerHeight, 0.1, 100);
    this.camera.position.set(0, 0.1, this.isMobile ? 9.6 : 7.8);

    this.rootGroup = new THREE.Group();
    this.scene.add(this.rootGroup);

    // Subtle ambient + studio rim lights for non-shader metallic accents
    const ambient = new THREE.AmbientLight(0x8e84ff, 0.6);
    const keyLight = new THREE.PointLight(0xf5b731, 18, 25);
    keyLight.position.set(4.5, 4.0, 5.0);
    const fillLight = new THREE.PointLight(0x5b3df5, 22, 28);
    fillLight.position.set(-5.0, -2.5, 4.0);
    this.scene.add(ambient, keyLight, fillLight);
  }

  _buildCore() {
    const detail = this.isMobile ? 28 : 52;
    const coreGeo = new THREE.IcosahedronGeometry(1.58, detail);

    this.coreUniforms = {
      uTime: { value: 0 },
      uBass: { value: 0 },
      uMid: { value: 0 },
      uHigh: { value: 0 },
      uPulse: { value: 0 },
      uMorphSilicon: { value: 0 },
      uMorphGraph: { value: 0 },
      uPointer: { value: new THREE.Vector2(0, 0) },
    };

    const coreMat = new THREE.ShaderMaterial({
      vertexShader: CORE_VERTEX_SHADER,
      fragmentShader: CORE_FRAGMENT_SHADER,
      uniforms: this.coreUniforms,
      transparent: true,
    });

    this.coreMesh = new THREE.Mesh(coreGeo, coreMat);
    this.rootGroup.add(this.coreMesh);

    // Translucent geodesic resonance cage
    const cageGeo = new THREE.IcosahedronGeometry(2.02, 2);
    const cageMat = new THREE.MeshBasicMaterial({
      color: 0x9e8cff,
      wireframe: true,
      transparent: true,
      opacity: 0.12,
      blending: THREE.AdditiveBlending,
      depthWrite: false,
    });
    this.cageMesh = new THREE.Mesh(cageGeo, cageMat);
    this.rootGroup.add(this.cageMesh);
  }

  _buildRingsAndSpectrometer() {
    this.ringGroup = new THREE.Group();
    this.rootGroup.add(this.ringGroup);

    // 3 precision sculpted orbital rings (Brass + Acoustic Iris + Cyan)
    const ringSpecs = [
      { radius: 2.52, tube: 0.011, color: 0xf5b731, opacity: 0.58, rot: [1.15, 0.28, 0.1] },
      { radius: 2.98, tube: 0.0085, color: 0x9e8cff, opacity: 0.42, rot: [-0.88, 0.62, 0.35] },
      { radius: 3.45, tube: 0.007, color: 0x38bdf8, opacity: 0.28, rot: [0.45, -1.05, 0.72] },
    ];

    this.orbitalRings = ringSpecs.map((spec) => {
      const geo = new THREE.TorusGeometry(spec.radius, spec.tube, 12, 160);
      const mat = new THREE.MeshBasicMaterial({
        color: spec.color,
        transparent: true,
        opacity: spec.opacity,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
      });
      const mesh = new THREE.Mesh(geo, mat);
      mesh.rotation.set(...spec.rot);
      this.ringGroup.add(mesh);
      return mesh;
    });

    // 144-bar 3D Radial Acoustic Spectrometer (InstancedMesh)
    this.barCount = this.isMobile ? 96 : 144;
    const barGeo = new THREE.BoxGeometry(0.022, 0.36, 0.022);
    const barMat = new THREE.MeshBasicMaterial({
      color: 0xffffff,
      transparent: true,
      opacity: 0.85,
      blending: THREE.AdditiveBlending,
      depthWrite: false,
    });
    this.specBars = new THREE.InstancedMesh(barGeo, barMat, this.barCount);
    this.specGroup = new THREE.Group();
    this.specGroup.rotation.set(1.15, 0.28, 0.1);
    this.specGroup.add(this.specBars);
    this.ringGroup.add(this.specGroup);

    this._barDummy = new THREE.Object3D();
    const irisColor = new THREE.Color(0x9e8cff);
    const brassColor = new THREE.Color(0xf5b731);
    const cyanColor = new THREE.Color(0x38bdf8);

    for (let i = 0; i < this.barCount; i++) {
      const t = i / this.barCount;
      const c = t < 0.5
        ? irisColor.clone().lerp(brassColor, t * 2)
        : brassColor.clone().lerp(cyanColor, (t - 0.5) * 2);
      this.specBars.setColorAt(i, c);
    }
    this.specBars.instanceColor.needsUpdate = true;
  }

  _buildParticleConstellation() {
    const count = this.isMobile ? 1600 : 3200;
    const posWave = new Float32Array(count * 3);
    const posTurbine = new Float32Array(count * 3);
    const posGraph = new Float32Array(count * 3);
    const sizes = new Float32Array(count);
    const colorMix = new Float32Array(count);
    const phases = new Float32Array(count);

    // Pre-generate 18 knowledge hub centers for Formation 2
    this.hubPositions = [];
    const goldenAngle = Math.PI * (3 - Math.sqrt(5));
    for (let h = 0; h < 18; h++) {
      const y = 1 - (h / 17) * 2;
      const r = Math.sqrt(Math.max(0, 1 - y * y));
      const theta = goldenAngle * h;
      const radius = 2.6 + (h % 3) * 0.72;
      this.hubPositions.push(
        new THREE.Vector3(Math.cos(theta) * r * radius, y * radius * 0.82, Math.sin(theta) * r * radius)
      );
    }

    for (let i = 0; i < count; i++) {
      const i3 = i * 3;
      const frac = i / count;

      // Formation 0: Twin-Speaker Logarithmic Acoustic Helix + ambient stardust
      const arm = i % 2;
      const spiralTheta = frac * Math.PI * 10 + arm * Math.PI;
      const spiralR = 2.15 + Math.pow(frac, 0.75) * 4.8 + (Math.random() - 0.5) * 0.65;
      const spreadY = (Math.random() - 0.5) * (1.2 + frac * 2.2) + Math.sin(spiralTheta * 1.5) * 0.48;
      posWave[i3] = Math.cos(spiralTheta) * spiralR;
      posWave[i3 + 1] = spreadY;
      posWave[i3 + 2] = Math.sin(spiralTheta) * spiralR;

      // Formation 1: Apple Silicon Neural Engine Hex-Matrix / Velocity Tunnel
      const ringIdx = Math.floor(Math.random() * 12);
      const hexSteps = 6;
      const side = Math.floor(Math.random() * hexSteps);
      const edgeT = Math.random();
      const a0 = (side / hexSteps) * Math.PI * 2;
      const a1 = ((side + 1) / hexSteps) * Math.PI * 2;
      const hexR = 1.65 + ringIdx * 0.36;
      const hx = THREE.MathUtils.lerp(Math.cos(a0), Math.cos(a1), edgeT) * hexR;
      const hy = THREE.MathUtils.lerp(Math.sin(a0), Math.sin(a1), edgeT) * hexR;
      const hz = (Math.random() - 0.5) * 6.5;
      posTurbine[i3] = hx;
      posTurbine[i3 + 1] = hy;
      posTurbine[i3 + 2] = hz;

      // Formation 2: 3D Semantic Knowledge Constellation (clusters around 18 hubs)
      const hub = this.hubPositions[i % this.hubPositions.length];
      const u = Math.random();
      const v = Math.random();
      const theta = u * 2.0 * Math.PI;
      const phi = Math.acos(2.0 * v - 1.0);
      const localR = Math.pow(Math.random(), 1.6) * 1.15;
      posGraph[i3] = hub.x + Math.sin(phi) * Math.cos(theta) * localR;
      posGraph[i3 + 1] = hub.y + Math.sin(phi) * Math.sin(theta) * localR;
      posGraph[i3 + 2] = hub.z + Math.cos(phi) * localR;

      sizes[i] = 0.75 + Math.pow(Math.random(), 2.2) * 2.4;
      colorMix[i] = arm === 0 ? Math.random() * 0.45 : 0.55 + Math.random() * 0.45;
      phases[i] = Math.random();
    }

    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(posWave, 3));
    geo.setAttribute('aPosTurbine', new THREE.BufferAttribute(posTurbine, 3));
    geo.setAttribute('aPosGraph', new THREE.BufferAttribute(posGraph, 3));
    geo.setAttribute('aSize', new THREE.BufferAttribute(sizes, 1));
    geo.setAttribute('aColorMix', new THREE.BufferAttribute(colorMix, 1));
    geo.setAttribute('aPhase', new THREE.BufferAttribute(phases, 1));

    this.particleUniforms = {
      uTime: { value: 0 },
      uMorphSilicon: { value: 0 },
      uMorphGraph: { value: 0 },
      uBass: { value: 0 },
      uPulse: { value: 0 },
      uPixelRatio: { value: this.pixelRatio },
    };

    const mat = new THREE.ShaderMaterial({
      vertexShader: PARTICLE_VERTEX_SHADER,
      fragmentShader: PARTICLE_FRAGMENT_SHADER,
      uniforms: this.particleUniforms,
      transparent: true,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });

    this.particles = new THREE.Points(geo, mat);
    this.rootGroup.add(this.particles);
  }

  _buildKnowledgeGraphHubs() {
    this.graphGroup = new THREE.Group();
    this.rootGroup.add(this.graphGroup);

    // Connect nearby hubs with semantic knowledge filaments
    const lineCoords = [];
    for (let i = 0; i < this.hubPositions.length; i++) {
      for (let j = i + 1; j < this.hubPositions.length; j++) {
        const d = this.hubPositions[i].distanceTo(this.hubPositions[j]);
        if (d < 3.45) {
          lineCoords.push(
            this.hubPositions[i].x, this.hubPositions[i].y, this.hubPositions[i].z,
            this.hubPositions[j].x, this.hubPositions[j].y, this.hubPositions[j].z
          );
        }
      }
    }

    const lineGeo = new THREE.BufferGeometry();
    lineGeo.setAttribute('position', new THREE.Float32BufferAttribute(lineCoords, 3));
    this.graphLineMat = new THREE.LineBasicMaterial({
      color: 0xf5b731,
      transparent: true,
      opacity: 0.0,
      blending: THREE.AdditiveBlending,
      depthWrite: false,
    });
    this.graphLines = new THREE.LineSegments(lineGeo, this.graphLineMat);
    this.graphGroup.add(this.graphLines);

    // Glowing hub nodes
    const nodeGeo = new THREE.SphereGeometry(0.085, 16, 16);
    this.graphNodes = this.hubPositions.map((pos, idx) => {
      const mat = new THREE.MeshBasicMaterial({
        color: idx % 3 === 0 ? 0xf5b731 : (idx % 3 === 1 ? 0x9e8cff : 0x4ade80),
        transparent: true,
        opacity: 0.0,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
      });
      const mesh = new THREE.Mesh(nodeGeo, mat);
      mesh.position.copy(pos);
      this.graphGroup.add(mesh);
      return mesh;
    });
  }

  _bindEvents() {
    this._onResize = () => {
      this.isMobile = window.innerWidth < 768;
      this.pixelRatio = Math.min(window.devicePixelRatio || 1, this.isMobile ? 1.5 : 2);
      this.camera.aspect = window.innerWidth / window.innerHeight;
      this.camera.updateProjectionMatrix();
      this.renderer.setPixelRatio(this.pixelRatio);
      this.renderer.setSize(window.innerWidth, window.innerHeight, false);
      this.particleUniforms.uPixelRatio.value = this.pixelRatio;
    };

    this._onPointerMove = (e) => {
      const x = (e.clientX / window.innerWidth) * 2 - 1;
      const y = -(e.clientY / window.innerHeight) * 2 + 1;
      this.pointerTarget.set(x, y);
    };

    this._onScroll = () => {
      const maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
      this.targetScroll = Math.min(1, Math.max(0, window.scrollY / maxScroll));
    };

    this._onVisibility = () => {
      if (!document.hidden && !this.disposed) {
        this.clock.getDelta();
      }
    };

    window.addEventListener('resize', this._onResize, { passive: true });
    window.addEventListener('pointermove', this._onPointerMove, { passive: true });
    window.addEventListener('scroll', this._onScroll, { passive: true });
    document.addEventListener('visibilitychange', this._onVisibility);
    this._onScroll();
  }

  triggerPulse(strength = 1.0) {
    this.pulse = Math.min(1.4, this.pulse + strength);
  }

  setModeOverride(mode) {
    this.modeOverride = mode; // null | 'wave' | 'silicon' | 'graph'
    this.triggerPulse(0.75);
  }

  /**
   * Toggle interactive studio audio reactivity.
   * Uses real Web Audio harmonic synthesis + optional demo WAV stream routed into FFT AnalyserNode.
   */
  async toggleAudio() {
    if (this.audioActive) {
      this.stopAudio();
      return false;
    }

    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    if (!AudioCtx) return false;

    if (!this.audioCtx) {
      this.audioCtx = new AudioCtx();
    }
    if (this.audioCtx.state === 'suspended') {
      await this.audioCtx.resume();
    }

    this.analyser = this.audioCtx.createAnalyser();
    this.analyser.fftSize = 256;
    this.analyser.smoothingTimeConstant = 0.82;
    this.freqData = new Uint8Array(this.analyser.frequencyBinCount);

    // Master gain with gentle fade-in
    const masterGain = this.audioCtx.createGain();
    masterGain.gain.setValueAtTime(0.0001, this.audioCtx.currentTime);
    masterGain.gain.exponentialRampToValueAtTime(0.24, this.audioCtx.currentTime + 0.8);

    // Warm acoustic studio filter
    const filter = this.audioCtx.createBiquadFilter();
    filter.type = 'lowpass';
    filter.frequency.value = 1100;
    filter.Q.value = 2.2;

    // Gentle LFO breathing on filter cutoff (mimics spoken cadence / acoustic warmth)
    const lfo = this.audioCtx.createOscillator();
    const lfoGain = this.audioCtx.createGain();
    lfo.frequency.value = 0.42;
    lfoGain.gain.value = 540;
    lfo.connect(lfoGain);
    lfoGain.connect(filter.frequency);
    lfo.start();

    // Rich harmonic studio triad + sub bass (D minor 9th ambient texture)
    const freqs = [73.42, 146.83, 220.0, 261.63, 329.63, 440.0];
    const oscs = freqs.map((f, idx) => {
      const osc = this.audioCtx.createOscillator();
      const oscGain = this.audioCtx.createGain();
      osc.type = idx === 0 ? 'sine' : (idx % 2 === 0 ? 'triangle' : 'sine');
      osc.frequency.value = f;
      osc.detune.value = (idx - 2.5) * 4.5;
      oscGain.gain.value = idx === 0 ? 0.34 : 0.12 / (1 + idx * 0.18);
      osc.connect(oscGain);
      oscGain.connect(filter);
      osc.start();
      return { osc, oscGain };
    });

    // Subtle rhythmic pulse modulation so the 3D equalizer dances organically
    const pulseLfo = this.audioCtx.createOscillator();
    const pulseGain = this.audioCtx.createGain();
    pulseLfo.frequency.value = 1.85;
    pulseGain.gain.value = 0.06;
    pulseLfo.connect(pulseGain);
    pulseGain.connect(masterGain.gain);
    pulseLfo.start();

    filter.connect(masterGain);
    masterGain.connect(this.analyser);
    this.analyser.connect(this.audioCtx.destination);

    this.synthNodes = { masterGain, filter, lfo, pulseLfo, oscs };
    this.audioActive = true;
    this.triggerPulse(1.0);
    return true;
  }

  stopAudio() {
    if (!this.audioActive) return;
    this.audioActive = false;
    if (this.synthNodes && this.audioCtx) {
      const { masterGain, lfo, pulseLfo, oscs } = this.synthNodes;
      const now = this.audioCtx.currentTime;
      try {
        masterGain.gain.cancelScheduledValues(now);
        masterGain.gain.setTargetAtTime(0.0001, now, 0.12);
        setTimeout(() => {
          try {
            lfo.stop();
            pulseLfo.stop();
            oscs.forEach(({ osc }) => osc.stop());
          } catch (_) {}
        }, 350);
      } catch (_) {}
    }
    this.synthNodes = null;
  }

  _sampleAudio(t) {
    if (this.audioActive && this.analyser && this.freqData) {
      this.analyser.getByteFrequencyData(this.freqData);
      let b = 0, m = 0, h = 0;
      for (let i = 0; i < 12; i++) b += this.freqData[i];
      for (let i = 12; i < 48; i++) m += this.freqData[i];
      for (let i = 48; i < 96; i++) h += this.freqData[i];
      const targetBass = (b / (12 * 255)) * 1.45;
      const targetMid = (m / (36 * 255)) * 1.5;
      const targetHigh = (h / (48 * 255)) * 1.6;
      this.bass += (targetBass - this.bass) * 0.22;
      this.mid += (targetMid - this.mid) * 0.22;
      this.high += (targetHigh - this.high) * 0.22;
      return;
    }

    // Smooth procedural acoustic cadence when muted so the core breathes organically
    const pBass = 0.24 + 0.16 * Math.sin(t * 1.45) * Math.sin(t * 0.55) + 0.08 * Math.cos(t * 2.7);
    const pMid = 0.22 + 0.14 * Math.sin(t * 2.1 + 1.1);
    const pHigh = 0.16 + 0.11 * Math.cos(t * 3.1 + 0.4);
    this.bass += (pBass - this.bass) * 0.08;
    this.mid += (pMid - this.mid) * 0.08;
    this.high += (pHigh - this.high) * 0.08;
  }

  _updateSpectrometer(t) {
    const radius = 2.52;
    const dummy = this._barDummy;
    const count = this.barCount;
    const scaleFade = 1.0 - this.morphGraph * 0.45;

    for (let i = 0; i < count; i++) {
      const angle = (i / count) * Math.PI * 2;
      let amp;
      if (this.audioActive && this.freqData) {
        const bin = Math.floor((i / count) * 80);
        amp = (this.freqData[bin] / 255) * 2.8 + 0.18;
      } else {
        amp = 0.28
          + 0.42 * Math.abs(Math.sin(angle * 4.0 - t * 1.9))
          + 0.26 * Math.abs(Math.cos(angle * 7.0 + t * 1.3))
          + this.pulse * 0.8;
      }

      const h = Math.max(0.15, amp * scaleFade);
      const r = radius + h * 0.16;
      dummy.position.set(Math.cos(angle) * r, Math.sin(angle) * r, 0);
      dummy.rotation.set(0, 0, angle - Math.PI / 2);
      dummy.scale.set(1, h, 1);
      dummy.updateMatrix();
      this.specBars.setMatrixAt(i, dummy.matrix);
    }
    this.specBars.instanceMatrix.needsUpdate = true;
  }

  _animate() {
    if (this.disposed) return;
    this.rafId = requestAnimationFrame(() => this._animate());

    if (document.hidden) return;

    const dt = Math.min(this.clock.getDelta(), 0.05);
    const elapsed = this.clock.elapsedTime;
    const speed = this.reducedMotion ? 0.18 : 1.0;
    const t = elapsed * speed;

    // Smooth pointer & scroll interpolation
    this.pointer.lerp(this.pointerTarget, 0.06);
    this.scrollProgress += (this.targetScroll - this.scrollProgress) * 0.075;
    this.pulse *= Math.pow(0.08, dt);

    // Determine target morph weights (either manual override in Hero or scroll-choreographed)
    let targetSilicon = 0;
    let targetGraph = 0;
    if (this.modeOverride === 'wave') {
      targetSilicon = 0;
      targetGraph = 0;
    } else if (this.modeOverride === 'silicon') {
      targetSilicon = 1;
      targetGraph = 0;
    } else if (this.modeOverride === 'graph') {
      targetSilicon = 0;
      targetGraph = 1;
    } else {
      // Scroll choreography across page chapters:
      // 0.00 - 0.18: Wave Core (Hero)
      // 0.22 - 0.48: Silicon Neural Matrix (Apple Silicon 75x RT)
      // 0.52 - 0.82: 3D Semantic Knowledge Constellation (Live Studio & AI/PKM)
      // 0.85 - 1.00: Grand Finale returning to luminous hybrid core
      const s = this.scrollProgress;
      targetSilicon = THREE.MathUtils.smoothstep(s, 0.16, 0.30) * (1.0 - THREE.MathUtils.smoothstep(s, 0.46, 0.60));
      targetGraph = THREE.MathUtils.smoothstep(s, 0.48, 0.64) * (1.0 - THREE.MathUtils.smoothstep(s, 0.86, 0.98));
    }

    this.morphSilicon += (targetSilicon - this.morphSilicon) * 0.065;
    this.morphGraph += (targetGraph - this.morphGraph) * 0.065;

    this._sampleAudio(t);

    // Update Core shader uniforms
    this.coreUniforms.uTime.value = t;
    this.coreUniforms.uBass.value = this.bass;
    this.coreUniforms.uMid.value = this.mid;
    this.coreUniforms.uHigh.value = this.high;
    this.coreUniforms.uPulse.value = this.pulse;
    this.coreUniforms.uMorphSilicon.value = this.morphSilicon;
    this.coreUniforms.uMorphGraph.value = this.morphGraph;
    this.coreUniforms.uPointer.value.copy(this.pointer);

    // Update Particle shader uniforms
    this.particleUniforms.uTime.value = t;
    this.particleUniforms.uMorphSilicon.value = this.morphSilicon;
    this.particleUniforms.uMorphGraph.value = this.morphGraph;
    this.particleUniforms.uBass.value = this.bass;
    this.particleUniforms.uPulse.value = this.pulse;

    // Update 3D spectrometer bars
    this._updateSpectrometer(t);

    // Rotate acoustic core, cage & orbital rings
    this.coreMesh.rotation.y = t * 0.18 + this.pointer.x * 0.32;
    this.coreMesh.rotation.x = t * 0.09 - this.pointer.y * 0.22;

    this.cageMesh.rotation.y = -t * 0.12 + this.pointer.x * 0.25;
    this.cageMesh.rotation.z = t * 0.08;
    const cageScale = 1.0 + this.bass * 0.08 + this.pulse * 0.12 - this.morphGraph * 0.2;
    this.cageMesh.scale.setScalar(cageScale);

    this.orbitalRings[0].rotation.z = t * 0.22;
    this.orbitalRings[1].rotation.x = -0.88 + t * 0.16;
    this.orbitalRings[2].rotation.y = -1.05 - t * 0.21;
    this.specGroup.rotation.z = t * 0.22;

    // Knowledge Graph hub visibility & subtle orbit
    this.graphGroup.rotation.y = t * 0.11;
    this.graphGroup.rotation.x = Math.sin(t * 0.25) * 0.08;
    const graphOpacity = THREE.MathUtils.clamp(this.morphGraph * 0.85, 0, 0.85);
    this.graphLineMat.opacity = graphOpacity * 0.34;
    for (let i = 0; i < this.graphNodes.length; i++) {
      this.graphNodes[i].material.opacity = graphOpacity;
      const pulseNode = 0.85 + 0.25 * Math.sin(t * 2.4 + i);
      this.graphNodes[i].scale.setScalar(pulseNode * (0.4 + graphOpacity * 0.8));
    }

    // Scroll-choreographed sculptural framing (shifts gently right on Hero desktop so typography stays razor-clean)
    const desktopOffset = this.isMobile ? 0 : 1.75;
    const scrollWaveX = Math.cos(this.scrollProgress * Math.PI * 2.2) * desktopOffset;
    const targetX = this.modeOverride ? desktopOffset : scrollWaveX;
    this.rootGroup.position.x += (targetX - this.rootGroup.position.x) * 0.05;
    this.rootGroup.position.y += (this.pointer.y * 0.25 - this.rootGroup.position.y) * 0.05;

    // Gentle camera breathing & parallax
    const baseZ = this.isMobile ? 9.6 : 7.8;
    const targetCamZ = baseZ - this.morphSilicon * 0.75 + this.morphGraph * 0.85;
    this.camera.position.z += (targetCamZ - this.camera.position.z) * 0.05;
    this.camera.position.x += (this.pointer.x * 0.42 - this.camera.position.x) * 0.04;
    this.camera.position.y += (0.1 + this.pointer.y * 0.28 - this.camera.position.y) * 0.04;
    this.camera.lookAt(this.rootGroup.position.x * 0.32, 0, 0);

    this.renderer.render(this.scene, this.camera);
  }

  dispose() {
    this.disposed = true;
    this.stopAudio();
    if (this.rafId) cancelAnimationFrame(this.rafId);
    window.removeEventListener('resize', this._onResize);
    window.removeEventListener('pointermove', this._onPointerMove);
    window.removeEventListener('scroll', this._onScroll);
    document.removeEventListener('visibilitychange', this._onVisibility);
    this.renderer.dispose();
  }
}
