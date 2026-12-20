// THE BACKROOMS — GPU scene render pass (Rive GPU canvas, Rive 1.9.2)
//
// The script uploads per frame:
//   vertex buffer (slot 0)  world-space quads, one per visible box face:
//       pos (vec4) | normal (vec4) | (mat, flag, 0, 0) (vec4), 64-byte
//       stride, drawn as triangle strips of 4 vertices
//   group 0 binding 0       the per-frame camera / flashlight uniform
//
// The vertex stage applies the perspective projection (near plane 0.05 m).
// The hardware depth buffer (write on, compare less) is what stops walls
// clipping out: the nearest surface always wins, with no sorting in the
// script. The fragment stages then light every pixel.
//
// Two fragment stages, two pipelines from this one module:
//   fsO  opaque surfaces — flashlight 3D spotlight + exponential distance
//        fog + procedural wall / ceiling / floor / pillar / door patterns,
//        depth write ON
//   fsE  self-lit surfaces (breaker LEDs, exit sign, the thing's eyes) —
//        distance-faded emissive colors, additive blend, depth write OFF
//        (still depth-tested, so a wall hides the sign behind it)

// The per-frame uniform. All six slots are vec4 (16-byte aligned) and are
// written from the script with Vector:writeVec4 — a pure-vec4 layout is what
// keeps every value on the byte offset the script writes to.
struct U {
    eye: vec4<f32>,      // 0   (x, y, z, brightness)   camera position + brightness multiplier
    fwd: vec4<f32>,      // 16  (x, y, z, -)   camera forward (unit)
    right: vec4<f32>,    // 32  (x, y, z, -)
    up: vec4<f32>,       // 48  (x, y, z, -)
    p0: vec4<f32>,       // 64  (focal, viewportW, viewportH, time)
    p1: vec4<f32>,       // 80  (flash, flicker, signOn, eyeGlow)
    br: array<vec4<f32>, 6>,        // 96  (bx, by, bz, active) x 6 powered breakers
    glows: array<vec4<f32>, 6>,     // 192 (gx, gy, gz, intensity) x 6 glowsticks (4 thrown + p1 held + p2 held)
    secLights: array<vec4<f32>, 4>, // 288 (sx, sy, sz, seed) x 4 flickering wall security lights
    p2Eye: vec4<f32>,               // 352 (x, y, z, flashOn) partner light origin
    p2Fwd: vec4<f32>,               // 368 (dx, dy, dz, flicker) partner beam dir
    fxMeta: vec4<f32>,              // 384 (f1EmergencyAmt, p2HitDist, myHitDist, 0)
    hospLights: array<vec4<f32>, 8>,// 400 (hx, hy, hz, intensity) x 8 flickering hospital ceiling fixtures
};

@group(0) @binding(0) var<uniform> u: U;
@group(0) @binding(1) var pTexAlbedo: texture_2d<f32>;
@group(0) @binding(2) var pTexNormal: texture_2d<f32>;
@group(0) @binding(3) var pTexRough: texture_2d<f32>;
@group(0) @binding(4) var pSamp: sampler;
@group(0) @binding(5) var medTexAlbedo: texture_2d<f32>;

// material ids — must match MAT in game.luau
const M_FLOOR = 0;
const M_WALL = 1;
const M_CEILING = 2;
const M_PILLAR = 3;
const M_CLOSET = 4;
const M_DOOR = 5;
const M_TILE = 6;
const M_FRAME = 7;
const M_LED = 8;    // 8..11 = the four breaker LEDs
const M_SIGN = 12;  // exit sign
const M_BODY = 13;  // the thing
const M_EYES = 14;  // the thing's eyes
const M_ITEM = 15;  // pickup tools, keys & hardware details
const M_HAND = 16;  // first-person hands, sleeves & tool metals
const M_GLOW = 17;  // thrown glowsticks & active neon beacons
const M_PROP = 18;  // baked RGB static 3D medical props
const M_MOD_COLOR = 19; // per-vertex mod color: flag + UV channels carry RGB

// base albedo per material (matches MATCOLOR in game.luau)
const ALBEDO = array<vec3<f32>, 20>(
    vec3<f32>(0.30, 0.26, 0.21),   // 0  damp carpet
    vec3<f32>(0.62, 0.50, 0.26),   // 1  yellow wallpaper
    vec3<f32>(0.42, 0.42, 0.40),   // 2  dropped ceiling
    vec3<f32>(0.36, 0.34, 0.32),   // 3  concrete pillar
    vec3<f32>(0.30, 0.34, 0.33),   // 4  steel utility locker / cabinet
    vec3<f32>(0.36, 0.25, 0.16),   // 5  door / wood tabletop
    vec3<f32>(0.30, 0.30, 0.28),   // 6  fallen tile
    vec3<f32>(0.22, 0.23, 0.24),   // 7  dark steel frame / legs / racks
    vec3<f32>(0.01, 0.01, 0.01),   // 8  LED (base ~black; fsE lights it)
    vec3<f32>(0.01, 0.01, 0.01),   // 9  LED
    vec3<f32>(0.01, 0.01, 0.01),   // 10 LED
    vec3<f32>(0.01, 0.01, 0.01),   // 11 LED
    vec3<f32>(0.01, 0.01, 0.01),   // 12 exit sign
    vec3<f32>(0.14, 0.13, 0.17),   // 13 the thing
    vec3<f32>(0.02, 0.02, 0.02),   // 14 the thing's eyes
    vec3<f32>(0.85, 0.85, 0.85),   // 15 pickup items / keys / hardware
    vec3<f32>(0.85, 0.85, 0.85),   // 16 hands, sleeves & tool metals
    vec3<f32>(0.28, 0.98, 0.44),   // 17 glowstick emerald base
    vec3<f32>(1.00, 1.00, 1.00),   // 18 baked RGB props (color passed via mf.zw + mf.y)
    vec3<f32>(1.00, 1.00, 1.00),   // 19 mod color
);

// per-material ambient multiplier (matches MATAmb in game.luau)
const MATABS = array<f32, 8>(1.0, 1.25, 0.70, 0.95, 1.0, 1.0, 1.0, 1.0);

// the light (must match the constants in game.luau)
const AMBIENT = 0.055;
const BEAMGAIN = 3.2;
const COS_IN = 0.99144486;     // cos(7.5 deg) — tight tactical beam core
const COS_OUT = 0.93358043;    // cos(21 deg) — clear beam edge
const COS_SPILL = 0.74314483;  // cos(42 deg) — faint outer lens spill
const ATT_IN = 3.5;            // full strength out to here (m)
const ATT_OUT = 25.0;          // long throw distance down halls (m)
const FOGD = 0.13;             // exponential distance fog density

// projection planes (must match NEAR / FARP in game.luau)
const PN = 0.05;
const PF = 38.0;
const PNA = PF / (PF - PN);
const PNB = -(PF * PN) / (PF - PN);

struct VIn {
    @location(0) pos: vec4<f32>,     // world position (w unused)
    @location(1) normal: vec4<f32>,  // world face/smooth normal (w unused)
    @location(2) mf: vec4<f32>,      // x = material id, y = flag, zw = local uv
};

struct VOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) wp: vec3<f32>,      // world position (the fragment lights from it)
    @location(1) normal: vec3<f32>,
    @location(2) mat: f32,
    @location(3) flag: f32,
    @location(4) uv: vec2<f32>,
};

@vertex
fn vs(i: VIn) -> VOut {
    var o: VOut;
    // world -> view (the script's cull uses the same basis: x right, y up,
    // z forward) -> perspective. Clip w and z carry the near/far planes so
    // the hardware depth test compares real distances. Faces whose corners
    // poke past the near plane are clamped, not clipped: the 0.35 m player
    // radius keeps the eye off the walls, so the sliver is never seen.
    let rel = i.pos.xyz - u.eye.xyz;
    let zc = dot(rel, u.fwd.xyz);
    let xc = dot(rel, u.right.xyz);
    let yc = dot(rel, u.up.xyz);
    o.pos = vec4<f32>(xc * (2.0 * u.p0.x / u.p0.y), yc * (2.0 * u.p0.x / u.p0.z), PNA * zc + PNB, zc);
    o.wp = i.pos.xyz;
    o.normal = i.normal.xyz;
    o.mat = i.mf.x;
    o.flag = i.mf.y;
    o.uv = i.mf.zw;
    return o;
}

// deterministic 0..1 hash helpers
fn hash01(n: f32) -> f32 {
    let s = sin(n * 12.9898) * 43758.5453;
    return s - floor(s);
}

fn hash2(p: vec2<f32>) -> f32 {
    let h = dot(p, vec2<f32>(127.1, 311.7));
    return fract(sin(h) * 43758.5453123);
}

// smooth 2D value noise and 3-octave FBM
fn vnoise(p: vec2<f32>) -> f32 {
    let i = floor(p);
    let f = fract(p);
    let u = f * f * (3.0 - 2.0 * f);
    let a = hash2(i);
    let b = hash2(i + vec2<f32>(1.0, 0.0));
    let c = hash2(i + vec2<f32>(0.0, 1.0));
    let d = hash2(i + vec2<f32>(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

fn fbm3(p: vec2<f32>) -> f32 {
    var v = 0.0;
    var amp = 0.5;
    var q = p;
    for (var k = 0; k < 3; k = k + 1) {
        v += amp * vnoise(q);
        q = q * 2.07 + vec2<f32>(13.7, 7.3);
        amp *= 0.5;
    }
    return v;
}

struct SurfTex {
    tint: vec3<f32>,
    bump: vec2<f32>, // tangent-space normal offsets (du, dv)
    specPow: f32,
    specAmp: f32,
    emissive: vec3<f32>,
};

// Multi-layered procedural textures in world space (or local mesh uv for viewmodels/items).
// Returns an RGB multiplier plus surface bump, specular params, and subtle emissive glow.
fn evalSurface(mi: i32, flag: f32, wp: vec3<f32>, n: vec3<f32>, luv: vec2<f32>, hiFade: f32) -> SurfTex {
    var out: SurfTex;
    out.tint = vec3<f32>(1.0);
    out.bump = vec2<f32>(0.0);
    out.specPow = 16.0;
    out.specAmp = 0.0;
    out.emissive = vec3<f32>(0.0);

    // Pick clean 2D surface coordinates (u, v) for any axis-aligned box face;
    // wrap vertical Y modulo FLOOR_H (3.6 m) so Floor 2 keeps baseboards, louvers & AO
    var uv = wp.xz;
    if (abs(n.y) < 0.5) {
        let u = select(wp.x, wp.z, abs(n.x) > 0.5);
        let fy = wp.y - floor(max(wp.y, 0.0) / 3.6) * 3.6;
        uv = vec2<f32>(u, fy);
    }

    if (mi == M_WALL) {
        if (flag >= 0.5) {
            // Level 4 Hospital Research Wing: crisp clinical off-white walls + muted sage-slate lower wainscot
            let u = uv.x;
            let y = uv.y;
            let panelSeam = 1.0 - smoothstep(0.0, 0.014, min(fract(u / 1.2), 1.0 - fract(u / 1.2)));
            let plaster = (vnoise(uv * 16.0) - 0.5) * 0.055 * hiFade;
            let age = fbm3(vec2<f32>(u * 0.65, y * 0.9 + 3.1));
            let upperCol = vec3<f32>(0.72, 0.76, 0.79) * (0.94 + 0.08 * age + plaster) * (1.0 - panelSeam * 0.14);
            let wainscot = 1.0 - smoothstep(1.04, 1.07, y);
            let rail = exp(-pow((y - 1.06) * 70.0, 2.0));
            let base = 1.0 - smoothstep(0.14, 0.17, y);
            let lowCol = vec3<f32>(0.48, 0.58, 0.60) * (0.93 + 0.09 * age);
            var hCol = mix(upperCol, lowCol, wainscot);
            hCol = mix(hCol, vec3<f32>(0.24, 0.28, 0.31), clamp(rail * 0.85 + base * 0.85, 0.0, 1.0));
            if (flag >= 1.5 && flag < 2.5) {
                // Dried crimson blood streak / smear on clinical wall
                let smear = smoothstep(0.46, 0.72, fbm3(vec2<f32>(u * 1.6, y * 0.95)));
                let drip = smoothstep(0.55, 0.85, fbm3(vec2<f32>(u * 5.0, y * 0.35))) * smoothstep(2.1, 0.3, y);
                let bMask = clamp(smear * 0.72 + drip * 0.55, 0.0, 0.92);
                hCol = mix(hCol, vec3<f32>(0.42, 0.035, 0.03), bMask);
            } else if (flag >= 2.5) {
                // Brushed cool clinical steel window framing / divider mullions
                hCol = vec3<f32>(0.52, 0.58, 0.64) * (0.92 + 0.10 * vnoise(uv * 22.0));
                out.specPow = 42.0;
                out.specAmp = 0.48;
            }
            let cornerAO = smoothstep(0.06, 0.30, y) * smoothstep(3.04, 2.76, y);
            hCol *= mix(0.76, 1.0, cornerAO);
            out.tint = hCol / max(ALBEDO[M_WALL], vec3<f32>(0.05));
            out.bump = vec2<f32>(panelSeam * 0.14, rail * 0.35);
            return out;
        }
        let u = uv.x;
        let y = uv.y;

        // Vertical wallpaper strips (0.60 m wide) with subtle sheet variation & seam groove
        let stripId = floor(u / 0.60);
        let stripU = fract(u / 0.60);
        let seam = 1.0 - smoothstep(0.0, 0.022, min(stripU, 1.0 - stripU));
        let stripVar = 0.94 + 0.11 * hash01(stripId * 19.3 + 5.1);

        // Classic Backrooms repeating wallpaper motif: alternating diamond/chevron + vertical stripe
        let cell = fract(vec2<f32>(u / 0.24, y / 0.30)) - 0.5;
        let chev = abs(abs(cell.x) * 1.15 + abs(cell.y) * 0.85 - 0.30);
        let motifLine = 1.0 - smoothstep(0.025, 0.075, chev);
        let centerDot = 1.0 - smoothstep(0.05, 0.11, length(cell * vec2<f32>(1.2, 0.85)));
        let stripeTrack = 1.0 - smoothstep(0.04, 0.10, abs(cell.x));
        let motif = max(motifLine * 0.85, max(centerDot * 0.9, stripeTrack * 0.45));

        // Fine paper grain + low-frequency damp / mildew water-stain blotches
        let damp = smoothstep(0.46, 0.78, fbm3(vec2<f32>(u * 0.55, y * 0.72 + 2.1)));
        let waterCreep = smoothstep(0.65, 0.08, y + (fbm3(vec2<f32>(u * 1.4, 1.7)) - 0.5) * 0.45);
        let grain = (vnoise(uv * 28.0) - 0.5) * 0.10 * hiFade;

        // Ambient occlusion at floor & ceiling corners
        let cornerAO = smoothstep(0.08, 0.36, y) * smoothstep(3.04, 2.74, y);
        let ao = mix(0.62, 1.0, cornerAO);

        // Baseboard molding (bottom ~18 cm above floor y=0.08)
        let isBaseboard = 1.0 - smoothstep(0.24, 0.265, y);
        let moldLip = exp(-pow((y - 0.25) * 85.0, 2.0));

        // Warm yellowed wallpaper shaded by pattern + sickly olive-brown water stains
        let paperCol = vec3<f32>(1.04, 1.01, 0.88) * stripVar * (1.0 - motif * 0.16) * (1.0 - seam * 0.24);
        let stainCol = mix(vec3<f32>(1.0), vec3<f32>(0.58, 0.55, 0.42), damp * 0.65 + waterCreep * 0.45);
        let boardCol = vec3<f32>(0.42, 0.36, 0.28) * (0.90 + 0.15 * vnoise(vec2<f32>(u * 6.0, y * 24.0)));

        var col = paperCol * stainCol * (1.0 + grain) * ao;
        col = mix(col, boardCol * (0.72 + 0.28 * ao), isBaseboard);
        col *= (1.0 - moldLip * 0.25);

        // Tangential bump from wallpaper seam, embossed pattern, and baseboard edge
        let seamGrad = (smoothstep(0.03, 0.0, stripU) - smoothstep(0.97, 1.0, stripU)) * 0.28;
        let motifGradX = sign(cell.x) * motifLine * 0.14 * hiFade;
        let motifGradY = sign(cell.y) * motifLine * 0.10 * hiFade;
        out.tint = col;
        out.bump = vec2<f32>(seamGrad + motifGradX + (vnoise(uv * 22.0) - 0.5) * 0.07 * hiFade, moldLip * 0.45 + motifGradY);
        return out;
    }

    if (mi == M_FLOOR) {
        if (flag >= 2.5) {
            // Level 4 Hospital Linoleum / Terrazzo floor tiles (flag 3=clean, 4=bloodied, 5=broken glass)
            let tc = uv / 0.65;
            let tid = floor(tc);
            let tf = fract(tc);
            let seam = 1.0 - smoothstep(0.0, 0.016, min(min(tf.x, 1.0 - tf.x), min(tf.y, 1.0 - tf.y)));
            let shift = 0.96 + 0.07 * hash2(tid * 4.1);
            let fleck = (vnoise(uv * 22.0) - 0.5) * 0.07 * hiFade;
            let scuff = smoothstep(0.56, 0.82, fbm3(uv * 1.4)) * 0.14;
            var surfCol = vec3<f32>(0.78, 0.81, 0.82) * shift * (1.0 - seam * 0.14) * (1.0 + fleck - scuff);
            out.specPow = 44.0;
            out.specAmp = 0.36;
            if (flag >= 3.5 && flag < 4.5) {
                let bNoise = fbm3(uv * 2.1 + vec2<f32>(2.4, 5.7));
                let blood = smoothstep(0.45, 0.68, bNoise);
                surfCol = mix(surfCol, vec3<f32>(0.34, 0.03, 0.025), blood * 0.90);
                out.specPow = mix(44.0, 72.0, blood);
                out.specAmp = mix(0.36, 0.68, blood);
            } else if (flag >= 4.5) {
                // Jagged twinkling glass shards scattered on hospital tile
                let gc = floor(uv * 11.0);
                let gf = fract(uv * 11.0) - 0.5;
                let hasShard = step(0.60, hash2(gc * 7.3));
                let angle = hash2(gc * 13.1) * 6.28318;
                let rotU = gf.x * cos(angle) - gf.y * sin(angle);
                let rotV = gf.x * sin(angle) + gf.y * cos(angle);
                let shard = step(abs(rotU) * 1.8 + abs(rotV), 0.34) * hasShard;
                surfCol = mix(surfCol, vec3<f32>(0.92, 0.98, 1.00), shard * 0.65);
                out.bump = vec2<f32>(shard * 0.45 * sin(angle), shard * 0.45 * cos(angle));
                out.specPow = mix(44.0, 110.0, shard);
                out.specAmp = mix(0.36, 0.98, shard);
            }
            out.tint = surfCol / max(ALBEDO[M_FLOOR], vec3<f32>(0.05));
            return out;
        }
        if (flag >= 1.5) {
            // Level 3 shallow flooded floor: Puddled-Mud-with-Moss PBR textures + animated standing water ripples
            let t = u.p0.w;
            let tileUv = uv / 5.5;
            let texCol = textureSampleLevel(pTexAlbedo, pSamp, tileUv, 0.0).rgb;
            let rough = textureSampleLevel(pTexRough, pSamp, tileUv, 0.0).r;
            let nSample = textureSampleLevel(pTexNormal, pSamp, tileUv, 0.0).xy * 2.0 - 1.0;

            let waterMask = 1.0 - smoothstep(0.10, 0.34, rough);
            let wetShore = 1.0 - smoothstep(0.24, 0.56, rough);

            let wave1 = sin(uv.x * 5.2 + t * 1.45 + vnoise(uv * 1.7) * 2.5);
            let wave2 = cos(uv.y * 4.8 - t * 1.15 + vnoise(uv * 2.3 + 5.1) * 2.5);
            let rip = (wave1 * wave2) * 0.5 + (vnoise(uv * 4.2 + vec2<f32>(t * 0.18, -t * 0.12)) - 0.5);

            let bankCol = texCol * mix(0.86, 0.56, wetShore);
            let waterCol = mix(texCol * 0.42, vec3<f32>(0.09, 0.14, 0.13), 0.55)
                + vec3<f32>(0.035, 0.055, 0.05) * max(rip, 0.0);
            let surfCol = mix(bankCol, waterCol, waterMask);

            out.tint = surfCol / max(ALBEDO[M_FLOOR], vec3<f32>(0.05));
            let mudBump = nSample * 0.38;
            let waterBump = vec2<f32>(wave1 * 0.14 + rip * 0.08, wave2 * 0.14 - rip * 0.08);
            out.bump = mix(mudBump, waterBump, waterMask) * hiFade;
            out.specPow = mix(22.0, 96.0, waterMask);
            out.specAmp = mix(0.24, 0.92, waterMask);
            return out;
        }
        // Commercial office carpet tiles (0.75 m squares) with alternating fiber nap direction
        let tCoord = uv / 0.75;
        let tId = floor(tCoord);
        let tFrac = fract(tCoord);
        let alt = (i32(tId.x + tId.y) % 2) == 0;
        let tileSeam = 1.0 - smoothstep(0.0, 0.018, min(min(tFrac.x, 1.0 - tFrac.x), min(tFrac.y, 1.0 - tFrac.y)));
        let tileShift = 0.95 + 0.09 * hash2(tId * 3.7);

        // Directional carpet fiber weave (faded cleanly in the distance to avoid shimmer)
        let napCoord = select(vec2<f32>(uv.y, uv.x), uv, alt);
        let rib = sin(napCoord.x * 75.0) * 0.5 + 0.5;
        let fiber = (vnoise(napCoord * vec2<f32>(42.0, 18.0)) - 0.5) * 0.24 + (rib - 0.5) * 0.10;

        // Irregular damp water puddles + dark moldy stains across the floor
        let puddleField = fbm3(uv * 0.48 + vec2<f32>(4.2, 9.1));
        let wet = smoothstep(0.50, 0.72, puddleField);
        let grime = fbm3(uv * 1.85);

        var col = vec3<f32>(tileShift * (1.0 - tileSeam * 0.14));
        col *= (1.0 + fiber * hiFade) * (0.86 + 0.28 * grime);
        // Darken & slightly cool/green-tint damp soaked patches
        col = mix(col, col * vec3<f32>(0.48, 0.50, 0.44), wet * 0.80);

        let seamGx = (smoothstep(0.02, 0.0, tFrac.x) - smoothstep(0.98, 1.0, tFrac.x)) * 0.12;
        let seamGz = (smoothstep(0.02, 0.0, tFrac.y) - smoothstep(0.98, 1.0, tFrac.y)) * 0.12;
        out.tint = col;
        out.bump = vec2<f32>(seamGx, seamGz) + vec2<f32>(rib - 0.5, vnoise(uv * 36.0) - 0.5) * 0.14 * (1.0 - wet * 0.65) * hiFade;
        return out;
    }

    if (mi == M_CEILING) {
        if (flag >= 1.5) {
            // Level 4 Clean white hospital drop-ceiling grid without moldy brown leaks
            let cId = floor(uv);
            let cFrac = fract(uv);
            let edgeDist = min(min(cFrac.x, 1.0 - cFrac.x), min(cFrac.y, 1.0 - cFrac.y));
            let tbar = 1.0 - smoothstep(0.016, 0.030, edgeDist);
            let tileTint = 0.80 + 0.05 * hash2(cId * 5.9);
            let speckle = smoothstep(0.66, 0.88, vnoise(uv * 46.0)) * 0.08 * hiFade;
            var col = vec3<f32>(tileTint * 0.96, tileTint * 1.0, tileTint * 1.03) * (1.0 - speckle);
            col = mix(col, vec3<f32>(0.50, 0.55, 0.59), tbar * 0.85);
            out.tint = col / max(ALBEDO[M_CEILING], vec3<f32>(0.05));
            out.bump = vec2<f32>(0.0, 0.0);
            return out;
        }
        // Acoustic drop-ceiling grid (1.0 m T-bars) with mineral pinholes and sparse organic leak stains
        let cId = floor(uv);
        let cFrac = fract(uv);
        let edgeDist = min(min(cFrac.x, 1.0 - cFrac.x), min(cFrac.y, 1.0 - cFrac.y));
        let tbar = 1.0 - smoothstep(0.018, 0.034, edgeDist);
        let tileTint = 0.94 + 0.10 * hash2(cId * 7.3);

        // Acoustic perforated speckle
        let speckle = smoothstep(0.62, 0.85, vnoise(uv * 48.0)) * 0.22 * hiFade;

        // Occasional irregular brown water-leak stains (~15% of tiles, ragged outline)
        let hasLeak = step(0.85, hash2(cId * 1.73 + vec2<f32>(11.0, 23.0)));
        let warp = (fbm3(uv * 3.8) - 0.5) * 0.22;
        let leakOff = (vec2<f32>(hash2(cId), hash2(cId + 5.0)) - 0.5) * 0.30;
        let leakR = length(cFrac - 0.5 + leakOff) + warp;
        let stainRing = smoothstep(0.34, 0.20, leakR) * smoothstep(0.05, 0.18, leakR) * hasLeak;
        let stainCore = smoothstep(0.22, 0.0, leakR) * hasLeak;

        var col = vec3<f32>(tileTint) * (1.0 - speckle);
        col = mix(col, vec3<f32>(0.68, 0.58, 0.40), stainCore * 0.50 + stainRing * 0.68);
        // Slightly brighter metallic T-bar grid frame
        col = mix(col, vec3<f32>(0.66, 0.66, 0.64), tbar * 0.85);

        let lipGx = (smoothstep(0.035, 0.015, cFrac.x) - smoothstep(0.965, 0.985, cFrac.x)) * 0.25;
        let lipGz = (smoothstep(0.035, 0.015, cFrac.y) - smoothstep(0.965, 0.985, cFrac.y)) * 0.25;
        out.tint = col;
        out.bump = vec2<f32>(lipGx, lipGz) + (vec2<f32>(vnoise(uv * 40.0), vnoise(uv * 40.0 + 7.1)) - 0.5) * 0.10 * hiFade;
        return out;
    }

    if (mi == M_PILLAR) {
        // Rough poured concrete with vertical drip streaks, form joints, and base dampness
        let u = uv.x;
        let y = uv.y;
        let formSeam = 1.0 - smoothstep(0.0, 0.025, abs(fract(y / 1.0) - 0.5) * 2.0);
        let concrete = fbm3(vec2<f32>(u * 4.5, y * 4.5));
        let drips = smoothstep(0.54, 0.82, fbm3(vec2<f32>(u * 6.0, y * 0.55)));
        let grit = (vnoise(uv * 34.0) - 0.5) * 0.16 * hiFade;
        let ao = smoothstep(0.08, 0.36, y) * smoothstep(3.04, 2.74, y);

        var col = vec3<f32>(0.84 + 0.34 * concrete + grit) * (1.0 - formSeam * 0.16);
        col *= mix(vec3<f32>(1.0), vec3<f32>(0.64, 0.62, 0.56), drips * 0.55);
        col *= mix(0.65, 1.0, ao);

        out.tint = col;
        out.bump = vec2<f32>(vnoise(uv * 28.0) - 0.5, vnoise(uv * 28.0 + 9.2) - 0.5) * 0.22 * hiFade;
        return out;
    }

    if (mi == M_DOOR) {
        if (flag >= 1.5 && flag < 2.5) {
            // Hospital patient / utility flush steel-clad pale sage-white door
            let u = uv.x;
            let y = uv.y;
            let grain = (vnoise(vec2<f32>(u * 14.0, y * 14.0)) - 0.5) * 0.06 * hiFade;
            let frameEdge = smoothstep(0.08, 0.14, y) * smoothstep(2.48, 2.40, y);
            let kickPlate = 1.0 - smoothstep(0.32, 0.35, y);
            var col = mix(vec3<f32>(0.74, 0.80, 0.81), vec3<f32>(0.48, 0.54, 0.57), kickPlate) * (1.0 + grain);
            out.tint = (col * mix(0.78, 1.0, frameEdge)) / max(ALBEDO[M_DOOR], vec3<f32>(0.05));
            out.specPow = 36.0;
            out.specAmp = 0.28;
            return out;
        } else if (flag >= 2.5 && flag < 3.5) {
            // Heavy Bio-Containment Steel Bulkhead Gate (industrial muted gray + hazard bio stripe)
            let u = uv.x;
            let y = uv.y;
            let rib = 1.0 - smoothstep(0.0, 0.03, abs(fract(y / 0.45) - 0.5));
            let stripe = smoothstep(1.12, 1.15, y) * smoothstep(1.38, 1.35, y);
            let diag = step(0.5, fract(u * 2.2 + y * 2.2));
            let haz = mix(vec3<f32>(0.68, 0.11, 0.09), vec3<f32>(0.84, 0.66, 0.10), diag);
            var col = mix(vec3<f32>(0.40, 0.45, 0.50) * (1.0 - rib * 0.18), haz, stripe * 0.85);
            out.tint = col / max(ALBEDO[M_DOOR], vec3<f32>(0.05));
            out.specPow = 32.0;
            out.specAmp = 0.34;
            return out;
        } else if (flag >= 3.5) {
            // SECURITY Room Reinforced Door
            let y = uv.y;
            let panel = smoothstep(0.18, 0.24, y) * smoothstep(2.38, 2.32, y);
            let col = vec3<f32>(0.32, 0.40, 0.48) * mix(0.76, 1.0, panel);
            out.tint = col / max(ALBEDO[M_DOOR], vec3<f32>(0.05));
            out.specPow = 40.0;
            out.specAmp = 0.40;
            return out;
        }
        // Wooden exit door with vertical grain & dark recessed paneling
        let u = uv.x;
        let y = uv.y;
        let grain = vnoise(vec2<f32>(u * 26.0, y * 3.5));
        let plank = 1.0 - smoothstep(0.0, 0.02, abs(fract(u / 0.25) - 0.5));
        let frameEdge = smoothstep(0.10, 0.16, y) * smoothstep(2.45, 2.38, y);
        var col = vec3<f32>(0.84 + 0.30 * grain) * (1.0 - plank * 0.18) * mix(0.76, 1.0, frameEdge);
        out.tint = col;
        out.bump = vec2<f32>((grain - 0.5) * 0.18 * hiFade, 0.0);
        return out;
    }

    if (mi == M_TILE) {
        // Fallen acoustic ceiling tiles on the floor
        let speckle = smoothstep(0.60, 0.85, vnoise(uv * 42.0)) * 0.24 * hiFade;
        let stain = fbm3(uv * 2.5);
        out.tint = vec3<f32>(0.88 + 0.22 * stain) * (1.0 - speckle);
        return out;
    }

    if (mi == M_CLOSET) {
        if (flag >= 1.5 && flag < 2.5) {
            // Draped hospital white cotton bed sheet / mattress
            let fold = sin(wp.x * 7.5 + wp.z * 6.2) * 0.5 + 0.5;
            let weave = (vnoise(wp.xz * 26.0) - 0.5) * 0.06 * hiFade;
            let col = vec3<f32>(0.84, 0.86, 0.88) * (0.90 + 0.12 * fold + weave);
            out.tint = col / max(ALBEDO[M_CLOSET], vec3<f32>(0.05));
            out.bump = vec2<f32>(cos(wp.x * 7.5) * 0.15, sin(wp.z * 6.2) * 0.15);
            return out;
        } else if (flag >= 2.5) {
            // Sterile brushed white/steel hospital cabinet or medical cart chassis
            let grit = (vnoise(uv * 18.0) - 0.5) * 0.08 * hiFade;
            let col = vec3<f32>(0.68, 0.73, 0.76) * (0.95 + grit);
            out.tint = col / max(ALBEDO[M_CLOSET], vec3<f32>(0.05));
            out.specPow = 46.0;
            out.specAmp = 0.42;
            return out;
        }
        // Brushed industrial steel locker: flag > 0.5 = front door panel with vent louvers
        let u = uv.x;
        let y = uv.y;
        let brush = (vnoise(vec2<f32>(u * 8.0, y * 45.0)) - 0.5) * 0.14 * hiFade;
        let rust = smoothstep(0.55, 0.85, fbm3(uv * 2.2)) * 0.22;
        var col = vec3<f32>(0.96 + brush) * mix(vec3<f32>(1.0), vec3<f32>(0.68, 0.54, 0.42), rust);
        var bumpY = 0.0;
        if (flag > 0.5 && abs(n.y) < 0.5) {
            let inUpperVent = step(1.48, y) * step(y, 1.88);
            let inLowerVent = step(0.28, y) * step(y, 0.54);
            let ventZone = max(inUpperVent, inLowerVent);
            let slat = 1.0 - smoothstep(0.0, 0.18, abs(fract(y / 0.055) - 0.5));
            let louver = ventZone * slat;
            col *= (1.0 - louver * 0.65);
            bumpY = louver * 0.35 * hiFade;
            // Door lip bevel around top/bottom of locker
            let edgeShadow = smoothstep(0.08, 0.20, y) * smoothstep(2.15, 2.02, y);
            col *= mix(0.65, 1.0, edgeShadow);
        }
        out.tint = col;
        out.bump = vec2<f32>(brush * 0.5, bumpY);
        return out;
    }

    if (mi == M_FRAME) {
        // Dark brushed metal rack uprights, bench legs, and door frames
        let sheen = (vnoise(vec2<f32>(uv.x * 28.0, uv.y * 8.0)) - 0.5) * 0.18 * hiFade;
        let rivet = step(0.92, sin(uv.y * 18.0)) * 0.12 * hiFade;
        out.tint = vec3<f32>(0.92 + sheen + rivet);
        out.bump = vec2<f32>(sheen * 0.6, rivet * 0.4);
        return out;
    }

    if (mi == M_ITEM) {
        let fId = i32(round(flag));
        var col = vec3<f32>(0.80, 0.84, 0.88);
        if (fId == 1) {
            // Translucent fluted amber-yellow acetate screwdriver handle with black grip flutes
            let flute = cos(luv.x * 37.69911); // 6 flutes around circumference
            let gripBand = smoothstep(0.14, 0.24, luv.y) * smoothstep(0.92, 0.82, luv.y);
            let stripe = smoothstep(0.55, 0.88, flute) * gripBand;
            col = mix(vec3<f32>(0.98, 0.72, 0.10), vec3<f32>(0.18, 0.16, 0.14), stripe * 0.72);
            col *= (0.90 + 0.14 * vnoise(luv * vec2<f32>(18.0, 24.0)));
            out.bump = vec2<f32>(sin(luv.x * 37.69911) * gripBand * 0.28, 0.0);
            out.specPow = 48.0;
            out.specAmp = 0.55;
        } else if (fId == 2) {
            // Molded red rubberized bolt-cutter grips with diamond knurling
            let k1 = abs(fract(luv.x * 14.0 + luv.y * 18.0) - 0.5);
            let k2 = abs(fract(luv.x * 14.0 - luv.y * 18.0) - 0.5);
            let knurl = smoothstep(0.18, 0.42, k1 * k2 * 4.0);
            let scuff = fbm3(luv * vec2<f32>(10.0, 14.0));
            col = vec3<f32>(0.82, 0.14, 0.12) * (0.82 + 0.24 * knurl) * (0.86 + 0.22 * scuff);
            out.bump = vec2<f32>((k1 - 0.25) * 0.30, (k2 - 0.25) * 0.30);
            out.specPow = 24.0;
            out.specAmp = 0.26;
        } else if (fId == 3) {
            // Glowing glass/ceramic power fuse with coiled filament core
            let coil = smoothstep(0.45, 0.92, sin(luv.y * 56.0 + luv.x * 6.28318));
            let streak = vnoise(vec2<f32>(luv.x * 12.0, luv.y * 32.0));
            col = mix(vec3<f32>(0.16, 0.62, 0.78), vec3<f32>(0.55, 0.96, 1.00), coil * 0.8 + streak * 0.2);
            out.bump = vec2<f32>(0.0, cos(luv.y * 56.0) * 0.18);
            out.specPow = 64.0;
            out.specAmp = 0.75;
            out.emissive = vec3<f32>(0.10, 0.44, 0.54) * (0.55 + 0.45 * coil);
        } else if (fId == 4) {
            // Forged hex crowbar: chipped safety red-orange enamel exposing bare dark steel
            let chip = smoothstep(0.60, 0.76, fbm3(luv * vec2<f32>(9.0, 28.0)));
            let tipWear = smoothstep(0.84, 0.98, luv.y) + smoothstep(0.14, 0.02, luv.y);
            let wear = clamp(chip * 0.65 + tipWear * 0.90, 0.0, 1.0);
            let paintCol = vec3<f32>(0.88, 0.26, 0.09) * (0.88 + 0.22 * vnoise(luv * 18.0));
            let steelCol = vec3<f32>(0.56, 0.60, 0.65) * (0.85 + 0.25 * vnoise(luv * 32.0));
            col = mix(paintCol, steelCol, wear);
            out.bump = vec2<f32>((vnoise(luv * 28.0) - 0.5) * 0.16, wear * 0.14);
            out.specPow = mix(28.0, 56.0, wear);
            out.specAmp = mix(0.32, 0.72, wear);
        } else if (fId == 5) {
            // Antique brass safe key with tarnished recesses
            let tarnish = smoothstep(0.45, 0.78, fbm3(luv * vec2<f32>(12.0, 18.0)));
            let brush = (vnoise(vec2<f32>(luv.x * 16.0, luv.y * 44.0)) - 0.5) * 0.14;
            col = mix(vec3<f32>(0.96, 0.76, 0.24), vec3<f32>(0.56, 0.44, 0.18), tarnish * 0.55) + brush;
            out.bump = vec2<f32>(brush * 0.7, 0.0);
            out.specPow = 54.0;
            out.specAmp = 0.76;
        } else if (fId == 6) {
            // Burnished gold-brass master key
            let brush = (vnoise(vec2<f32>(luv.x * 14.0, luv.y * 48.0)) - 0.5) * 0.12;
            let patina = smoothstep(0.55, 0.85, fbm3(luv * 14.0)) * 0.22;
            col = vec3<f32>(1.00, 0.90, 0.52) * (1.0 - patina) + brush;
            out.bump = vec2<f32>(brush * 0.6, 0.0);
            out.specPow = 64.0;
            out.specAmp = 0.86;
        } else if (fId == 7) {
            // Level 2 Utility Key (brushed steel + teal-tagged fob for Level 3 closet)
            let stripe = step(0.68, luv.y);
            col = mix(vec3<f32>(0.76, 0.82, 0.86), vec3<f32>(0.18, 0.62, 0.68), stripe * 0.85);
            out.specPow = 56.0;
            out.specAmp = 0.78;
        } else if (fId == 8) {
            // Level 2 Pipe Wrench (painted crimson iron handle + machined steel jaw)
            let jaw = smoothstep(0.66, 0.76, luv.y);
            col = mix(vec3<f32>(0.78, 0.16, 0.12), vec3<f32>(0.68, 0.72, 0.76), jaw);
            out.specPow = mix(30.0, 58.0, jaw);
            out.specAmp = mix(0.38, 0.80, jaw);
        } else if (fId == 9) {
            // Level 3 Security Keycard (crisp white plastic + glowing cyan magnetic stripe)
            let band = smoothstep(0.56, 0.62, luv.y) * smoothstep(0.82, 0.76, luv.y);
            let pulse = 0.75 + 0.25 * sin(u.p0.w * 4.5);
            col = mix(vec3<f32>(0.90, 0.93, 0.96), vec3<f32>(0.14, 0.86, 0.98), band);
            out.emissive = vec3<f32>(0.12, 0.65, 0.85) * (band * 0.55 * pulse + 0.14);
            out.specPow = 48.0;
            out.specAmp = 0.62;
        } else if (fId == 10) {
            // Cracked emerald glowstick tube / 5-pack box
            let cap = step(0.84, luv.y) + step(luv.y, 0.14);
            col = mix(vec3<f32>(0.24, 0.96, 0.44), vec3<f32>(0.12, 0.14, 0.14), cap);
            out.emissive = vec3<f32>(0.22, 0.95, 0.42) * (1.0 - cap * 0.85) * 0.85;
            out.specPow = 42.0;
            out.specAmp = 0.55;
        } else if (fId == 11) {
            // Cure Dart Gun glowing serum chamber & cyan tip
            let pulse = 0.80 + 0.20 * sin(u.p0.w * 5.2);
            col = vec3<f32>(0.18, 0.92, 0.98);
            out.emissive = vec3<f32>(0.14, 0.82, 0.92) * (0.85 * pulse);
            out.specPow = 72.0;
            out.specAmp = 0.85;
        } else if (fId == 12) {
            // Jagged glass shard (window breach)
            col = vec3<f32>(0.76, 0.90, 0.98);
            out.specPow = 120.0;
            out.specAmp = 0.95;
            out.emissive = vec3<f32>(0.08, 0.14, 0.18);
        } else if (fId == 13) {
            // Hospital Bio-Clearance Keycard (crisp white + crimson stripe)
            let band = smoothstep(0.56, 0.62, luv.y) * smoothstep(0.82, 0.76, luv.y);
            let pulse = 0.75 + 0.25 * sin(u.p0.w * 4.5);
            col = mix(vec3<f32>(0.94, 0.95, 0.97), vec3<f32>(0.95, 0.16, 0.18), band);
            out.emissive = vec3<f32>(0.85, 0.12, 0.14) * (band * 0.55 * pulse + 0.10);
            out.specPow = 48.0;
            out.specAmp = 0.62;
        }
        out.tint = col;
        return out;
    }

    if (mi == M_HAND) {
        let fId = i32(round(flag));
        var col = vec3<f32>(0.76, 0.55, 0.43); // 0 realistic skin tone
        if (fId == 0) {
            // Subtle skin pores, knuckle/fingertip warm blush, joint crease lines & light grime
            let pores = (vnoise(luv * vec2<f32>(34.0, 48.0)) - 0.5) * 0.065;
            let grime = smoothstep(0.52, 0.82, fbm3(luv * vec2<f32>(7.0, 11.0))) * 0.16;
            let j1 = exp(-pow((luv.y - 0.36) * 14.0, 2.0));
            let j2 = exp(-pow((luv.y - 0.68) * 16.0, 2.0));
            let tipWarm = smoothstep(0.76, 0.98, luv.y);
            let blush = max(j1 * 0.45, max(j2 * 0.55, tipWarm * 0.65));
            let crease = exp(-pow((luv.y - 0.41) * 32.0, 2.0)) + exp(-pow((luv.y - 0.72) * 34.0, 2.0));
            col = mix(vec3<f32>(0.78, 0.58, 0.46), vec3<f32>(0.84, 0.54, 0.44), blush * 0.62);
            col *= (1.0 + pores) * (1.0 - grime) * (1.0 - crease * 0.08);
            out.bump = vec2<f32>((vnoise(luv * 38.0) - 0.5) * 0.12, (vnoise(luv * 38.0 + 5.1) - 0.5) * 0.12 - crease * 0.18);
            out.specPow = 18.0;
            out.specAmp = 0.16;
        } else if (fId == 1) {
            // Dark tactical jacket sleeve weave + stitched ribbed cuff
            let wx = sin(luv.x * 180.0);
            let wy = sin(luv.y * 120.0);
            let weave = (wx * wy) * 0.08 + (vnoise(luv * vec2<f32>(24.0, 18.0)) - 0.5) * 0.10;
            let cuff = smoothstep(0.76, 0.84, luv.y);
            let rib = sin(luv.x * 110.0) * cuff * 0.16;
            let seam = exp(-pow((luv.y - 0.79) * 55.0, 2.0));
            col = vec3<f32>(0.14, 0.16, 0.19) * (1.0 + weave + rib * 0.6) * (1.0 - seam * 0.35);
            out.bump = vec2<f32>(wx * 0.14 + rib * 0.45, wy * 0.14 + seam * 0.30);
            out.specPow = 8.0;
            out.specAmp = 0.05;
        } else if (fId == 2) {
            // Anisotropic brushed steel blades, shanks & collars
            let brush = (vnoise(vec2<f32>(luv.x * 10.0, luv.y * 58.0)) - 0.5) * 0.16;
            let oil = smoothstep(0.55, 0.85, fbm3(luv * 8.0)) * 0.18;
            col = vec3<f32>(0.64, 0.68, 0.72) * (1.0 - oil) + brush;
            out.bump = vec2<f32>(brush * 0.7, 0.0);
            out.specPow = 58.0;
            out.specAmp = 0.82;
        } else if (fId == 3) {
            // Knurled anodized aluminum flashlight barrel + cooling fins
            let inGrip = smoothstep(0.16, 0.22, luv.y) * smoothstep(0.68, 0.62, luv.y);
            let k1 = abs(fract(luv.x * 16.0 + luv.y * 22.0) - 0.5);
            let k2 = abs(fract(luv.x * 16.0 - luv.y * 22.0) - 0.5);
            let knurl = inGrip * (smoothstep(0.15, 0.45, k1 * k2 * 4.0) - 0.5);
            let fins = step(0.70, luv.y) * step(luv.y, 0.86) * sin(luv.y * 130.0) * 0.22;
            col = vec3<f32>(0.18, 0.19, 0.22) * (1.0 + knurl * 0.32 + fins * 0.4);
            out.bump = vec2<f32>(knurl * 0.45, fins * 0.45);
            out.specPow = 38.0;
            out.specAmp = 0.48;
        } else if (fId == 4) {
            // Crimson thumb power switch / tactical accent
            col = vec3<f32>(0.74, 0.15, 0.13) * (0.90 + 0.16 * vnoise(luv * 24.0));
            out.specPow = 28.0;
            out.specAmp = 0.32;
        } else if (fId == 5) {
            // Parabolic flashlight reflector + glass lens
            let rings = sin(luv.y * 44.0) * 0.15;
            col = vec3<f32>(0.90, 0.93, 0.96) * (0.85 + rings);
            out.specPow = 72.0;
            out.specAmp = 0.90;
            if (u.p1.x > 0.5) {
                out.emissive = vec3<f32>(0.95, 0.92, 0.78) * (0.85 * u.p1.y);
            }
        } else if (fId == 6) {
            // Industrial electrical breaker cabinet enamel + yellow/black high-voltage hazard header
            let grit = (vnoise(luv * 24.0) - 0.5) * 0.10;
            let rust = smoothstep(0.58, 0.85, fbm3(luv * 5.0)) * 0.24;
            var baseCol = vec3<f32>(0.29, 0.32, 0.34) * (1.0 + grit) * mix(vec3<f32>(1.0), vec3<f32>(0.68, 0.52, 0.38), rust);
            let hazBand = smoothstep(0.79, 0.82, luv.y) * smoothstep(0.95, 0.92, luv.y) * smoothstep(0.12, 0.16, luv.x) * smoothstep(0.88, 0.84, luv.x);
            let stripe = step(0.5, fract((luv.x * 5.0 + luv.y * 5.0)));
            let hazCol = mix(vec3<f32>(0.10, 0.10, 0.10), vec3<f32>(0.92, 0.72, 0.10), stripe);
            col = mix(baseCol, hazCol, hazBand * 0.90);
            out.bump = vec2<f32>(grit * 0.6, 0.0);
            out.specPow = 28.0;
            out.specAmp = 0.32;
        }
        out.tint = col;
        return out;
    }

    if (mi == M_PROP) {
        let em = select(0.0, 1.0, flag >= 0.5);
        out.tint = textureSampleLevel(medTexAlbedo, pSamp, luv, 0.0).rgb * 0.58;
        out.specPow = 20.0;
        out.specAmp = 0.05;
        out.emissive = out.tint * (0.45 * em);
        return out;
    }

    if (mi == M_MOD_COLOR) {
        out.tint = vec3<f32>(flag, luv.x, luv.y);
        out.specPow = 8.0;
        out.specAmp = 0.0;
        return out;
    }

    return out;
}

// Low flickering warm light around breakers + green glowsticks + flickering Level 3 security lights
fn evalBreakerGlow(wp: vec3<f32>, n: vec3<f32>, twoSided: bool) -> vec3<f32> {
    var glow = vec3<f32>(0.0);
    for (var k = 0; k < 6; k = k + 1) {
        let b = u.br[k];
        if (b.w > 0.01) {
            let bv = b.xyz - wp;
            if (abs(bv.y) < 2.6) {
                let bd = length(bv);
                if (bd < 5.2) {
                    let att = pow(max(1.0 - smoothstep(0.35, 5.2, bd), 0.001), 1.65);
                    let ldir = bv / max(bd, 0.01);
                    let rawDot = dot(n, ldir);
                    let ndl = select(max(rawDot, 0.0), abs(rawDot), twoSided);
                    let flk = 0.88 + 0.12 * sin(u.p0.w * 19.0 + f32(k) * 2.3) * cos(u.p0.w * 6.7 + f32(k));
                    glow += vec3<f32>(1.12, 0.86, 0.50) * (0.72 * b.w * flk * att * (0.42 + 0.58 * ndl));
                }
            }
        }
    }
    for (var k = 0; k < 6; k = k + 1) {
        let g = u.glows[k];
        if (g.w > 0.01) {
            let gv = g.xyz - wp;
            if (abs(gv.y) < 3.0) {
                let gd = length(gv);
                if (gd < 6.4) {
                    let att = pow(max(1.0 - smoothstep(0.25, 6.4, gd), 0.001), 1.55);
                    let ldir = gv / max(gd, 0.01);
                    let rawDot = dot(n, ldir);
                    let ndl = select(max(rawDot, 0.0), abs(rawDot), twoSided);
                    glow += vec3<f32>(0.26, 1.38, 0.56) * (0.95 * g.w * att * (0.35 + 0.65 * ndl));
                }
            }
        }
    }
    for (var k = 0; k < 4; k = k + 1) {
        let s = u.secLights[k];
        if (s.w > 0.01) {
            let sv = s.xyz - wp;
            if (abs(sv.y) < 3.1) {
                let sd = length(sv);
                if (sd < 7.2) {
                    let att = pow(max(1.0 - smoothstep(0.4, 7.2, sd), 0.001), 1.6);
                    let ldir = sv / max(sd, 0.01);
                    let rawDot = dot(n, ldir);
                    let ndl = select(max(rawDot, 0.0), abs(rawDot), twoSided);
                    let st = u.p0.w + s.w * 3.7;
                    let pulse = 0.55 + 0.45 * sin(st * 7.2) * step(-0.35, sin(st * 19.0 + cos(st * 4.3)));
                    glow += vec3<f32>(1.15, 0.25, 0.14) * (0.85 * pulse * att * (0.32 + 0.68 * ndl));
                }
            }
        }
    }
    return glow;
}

fn evalPartnerBeam(wp: vec3<f32>, n: vec3<f32>, attFar: f32, wrapAmt: f32) -> f32 {
    if (u.p2Eye.w < 0.5) {
        return 0.0;
    }
    let pv = wp - u.p2Eye.xyz;
    let pd = max(length(pv), 0.01);
    if (pd > attFar) {
        return 0.0;
    }
    let hitMax = select(attFar, min(attFar, u.fxMeta.y + 1.0), u.fxMeta.y > 0.1);
    if (pd > hitMax) {
        return 0.0;
    }
    let wallFade = 1.0 - smoothstep(max(0.1, hitMax - 0.85), hitMax, pd);
    let pL = pv / pd;
    let dotf = dot(normalize(u.p2Fwd.xyz), pL);
    let core = smoothstep(COS_OUT, COS_IN, dotf);
    let cone = core + 0.3 * (1.0 - core) * smoothstep(COS_SPILL, COS_OUT, dotf);
    let att = 1.0 - smoothstep(ATT_IN, attFar, pd);
    let wrap = clamp((-dot(n, pL) + wrapAmt) / (1.0 + wrapAmt), 0.0, 1.0);
    return BEAMGAIN * 0.95 * cone * att * wallFade * u.p2Fwd.w * (0.22 + 0.78 * wrap);
}

// Level 4 Hospital Wing staggered ceiling strobe lights (cool clinical white fluorescent pools)
fn evalHospLights(wp: vec3<f32>, n: vec3<f32>, twoSided: bool) -> vec3<f32> {
    var glow = vec3<f32>(0.0);
    for (var k = 0; k < 8; k = k + 1) {
        let h = u.hospLights[k];
        if (h.w > 0.01) {
            let hv = h.xyz - wp;
            if (abs(hv.y) < 3.8) {
                let hd = length(hv);
                if (hd < 13.5) {
                    let att = pow(max(1.0 - smoothstep(0.6, 13.5, hd), 0.001), 1.25);
                    let ldir = hv / max(hd, 0.01);
                    let rawDot = dot(n, ldir);
                    let ndl = select(max(rawDot, 0.0), abs(rawDot), twoSided);
                    glow += vec3<f32>(0.90, 0.97, 1.06) * (1.85 * h.w * att * (0.42 + 0.58 * ndl));
                }
            }
        }
    }
    return glow;
}

// Floor 1 permanent dim emergency fluorescent power after all breakers are thrown
fn evalFloor1Emergency(wp: vec3<f32>, n: vec3<f32>, twoSided: bool) -> vec3<f32> {
    let em = u.fxMeta.x;
    if (em <= 0.005 || wp.y > 3.35 || wp.y < -0.5) {
        return vec3<f32>(0.0);
    }
    let cell = fract(wp.xz / 6.0) - 0.5;
    let dCell = length(cell * 6.0);
    let pool = 1.0 - smoothstep(0.6, 3.8, dCell);
    let hum = 0.90 + 0.10 * sin(u.p0.w * 29.0 + floor(wp.x / 6.0) * 3.1 + floor(wp.z / 6.0) * 5.7);
    let ndUp = select(clamp(0.56 + 0.44 * max(n.y, -0.15) + 0.22 * (1.0 - abs(n.y)), 0.34, 1.0), 0.85, twoSided);
    let fill = (0.46 + 0.72 * pool) * em * hum * ndUp;
    return vec3<f32>(0.78, 0.86, 0.74) * fill;
}

@fragment
fn fsO(v: VOut) -> @location(0) vec4<f32> {
    let mi = i32(clamp(v.mat, 0.0, 19.0));
    let dvec = v.wp - u.eye.xyz;
    let d = max(length(dvec), 0.01);
    let L = dvec / d;
    let hiFade = 1.0 - smoothstep(2.5, 9.5, d);

    let surf = evalSurface(mi, v.flag, v.wp, v.normal, v.uv, hiFade);

    // Build bumped world normal: tangent basis for smooth curved meshes, axis-aligned for world boxes
    var nBump = normalize(v.normal);
    if (mi == M_HAND || mi == M_ITEM) {
        let upRef = select(vec3<f32>(0.0, 1.0, 0.0), vec3<f32>(1.0, 0.0, 0.0), abs(nBump.y) > 0.92);
        let tang = normalize(cross(upRef, nBump));
        let bitan = cross(nBump, tang);
        nBump = normalize(nBump + tang * surf.bump.x + bitan * surf.bump.y);
    } else if (abs(v.normal.y) > 0.5) {
        nBump = normalize(v.normal + vec3<f32>(surf.bump.x, 0.0, surf.bump.y));
    } else if (abs(v.normal.x) > 0.5) {
        nBump = normalize(v.normal + vec3<f32>(0.0, surf.bump.y, surf.bump.x));
    } else {
        nBump = normalize(v.normal + vec3<f32>(surf.bump.x, surf.bump.y, 0.0));
    }

    // the flashlight as a true 3D spot at the eye: a cone around the camera
    // forward, distance attenuation, and a bumped lambert term off the surface
    var beam = 0.0;
    if (u.p1.x > 0.5) {
        let dotf = dot(u.fwd.xyz, L);
        let core = smoothstep(COS_OUT, COS_IN, dotf);
        let cone = core + 0.3 * (1.0 - core) * smoothstep(COS_SPILL, COS_OUT, dotf);
        let att = 1.0 - smoothstep(ATT_IN, ATT_OUT, d);
        var lam = -dot(nBump, L);
        if (lam < 0.0) { lam = 0.0; }
        beam = BEAMGAIN * cone * att * u.p1.y * (0.25 + 0.75 * lam);
    }
    beam += evalPartnerBeam(v.wp, nBump, ATT_OUT, 0.0);
    var ambM = 1.0;
    if (mi < 8) { ambM = MATABS[mi]; }
    // Subtle dark-adaptation close to the player when the flashlight is off (e.g. hiding under a bench)
    let darkAdapt = select(0.0, 0.055 * (1.0 - smoothstep(1.2, 4.5, d)), u.p1.x < 0.5);
    let amb = (AMBIENT * ambM + darkAdapt) * (1.0 + 0.18 * nBump.y);
    var emTube = vec3<f32>(0.0);
    if (mi == M_CEILING && u.fxMeta.x > 0.005 && v.wp.y < 3.35 && v.normal.y < -0.5) {
        let cf = abs(fract(v.wp.xz / 6.0) - 0.5) * 6.0;
        if (cf.x < 0.42 && cf.y < 0.12) {
            let hum = 0.88 + 0.12 * sin(u.p0.w * 37.0 + floor(v.wp.x / 6.0) * 2.3);
            emTube = vec3<f32>(0.80, 0.92, 0.78) * (1.15 * u.fxMeta.x * hum);
        }
    } else if (mi == M_CEILING && v.flag >= 1.5 && v.normal.y < -0.5) {
        // Hospital fluorescent tube fixture synced directly with nearest active hospLights[k]
        for (var k = 0; k < 8; k = k + 1) {
            let hl = u.hospLights[k];
            if (hl.w > 0.01 && abs(v.wp.x - hl.x) < 0.62 && abs(v.wp.z - hl.z) < 0.18 && abs(v.wp.y - hl.y) < 0.45) {
                emTube = vec3<f32>(0.94, 0.99, 1.04) * (1.85 * hl.w);
            }
        }
    }
    let isHospSurf = (mi == M_WALL && v.flag >= 0.5) || (mi == M_FLOOR && v.flag >= 2.5)
        || (mi == M_CEILING && v.flag >= 1.5) || (mi == M_DOOR && v.flag >= 1.5)
        || (mi == M_CLOSET && v.flag >= 1.5);
    let brGlow = evalBreakerGlow(v.wp, nBump, false) + evalFloor1Emergency(v.wp, nBump, false) + evalHospLights(v.wp, nBump, false);
    let fog = exp(-select(FOGD, 0.068, isHospSurf) * d);
    let hospBaseFill = select(vec3<f32>(0.0), vec3<f32>(0.072, 0.086, 0.098), isHospSurf);
    // Subtle metallic sheen on pickup tools/keys + warm foreground lighting ONLY for held viewmodel distance (< 0.90m)
    let itemSheen = select(0.0, 0.14 * (1.0 - smoothstep(1.5, 6.5, d)), mi == M_ITEM);
    let isView = (mi == M_HAND || mi == M_ITEM) && d < 0.90;
    var fgFill = vec3<f32>(0.0);
    var specTerm = 0.0;
    if (mi == M_HAND || mi == M_ITEM || (mi == M_FLOOR && v.flag >= 1.5)) {
        let ndv = clamp(-dot(nBump, L), 0.0, 1.0);
        // Overhead key/bounce specular + camera flashlight specular
        let rimDir = normalize(vec3<f32>(u.up.x * 0.75 - u.right.x * 0.25, u.up.y * 0.75 + 0.45, u.up.z * 0.75 - u.right.z * 0.25));
        let halfRim = normalize(rimDir - L);
        let rimSpec = pow(max(dot(nBump, halfRim), 0.001), surf.specPow * 0.65) * 0.45;
        let camSpec = pow(max(ndv, 0.001), surf.specPow) * select(0.22, u.p1.y * 0.75, u.p1.x > 0.5);
        specTerm = (camSpec + rimSpec) * surf.specAmp * (1.0 - smoothstep(1.0, 8.0, d));
        if (isView) {
            let wrap = clamp((-dot(nBump, L) + 0.35) / 1.35, 0.08, 1.0);
            let fres = pow(max(1.0 - ndv, 0.001), 2.8) * 0.22;
            let fLight = select(0.16 * wrap + fres, (0.34 + 0.36 * wrap + fres) * u.p1.y, u.p1.x > 0.5);
            // Warm subsurface reddish-orange tint on skin wrap edge
            let sssTint = select(vec3<f32>(1.0), vec3<f32>(1.06, 0.94, 0.88), mi == M_HAND && round(v.flag) < 0.5);
            fgFill = sssTint * fLight;
        }
    }
    let bri = select(1.0, clamp(u.eye.w, 0.50, 1.90), u.eye.w > 0.01);
    let beamAdj = beam * select(1.0, 0.44, isHospSurf);
    let lit = ALBEDO[mi] * ((vec3<f32>(amb + beamAdj + itemSheen) + fgFill + brGlow + hospBaseFill) * fog) * surf.tint;
    let c = (lit + vec3<f32>(specTerm * fog) + (surf.emissive + emTube) * fog) * bri;
    return vec4<f32>(c, 1.0);
}

@fragment
fn fsE(v: VOut) -> @location(0) vec4<f32> {
    let mi = i32(clamp(v.mat, 0.0, 19.0));
    let d = max(length(v.wp - u.eye.xyz), 0.01);
    var c = vec3<f32>(0.0);
    if (mi >= M_LED && mi < M_SIGN) {
        let fade = 1.0 - 0.85 * smoothstep(6.0, 18.0, d);
        if (v.flag > 0.5) {
            c = vec3<f32>(40.0, 230.0, 60.0) * (fade / 255.0);         // solid green
        } else {
            let idx = f32(mi - M_LED);
            let blink = select(0.12, 1.0, sin(u.p0.w * 5.0 + idx * 1.7) > 0.1);
            c = vec3<f32>(230.0, 22.0, 14.0) * (blink * fade / 255.0);  // red blink
        }
    } else if (mi == M_SIGN) {
        let fade = 1.0 - 0.7 * smoothstep(8.0, 22.0, d);
        if (v.flag > 2.5) {
            c = vec3<f32>(30.0, 235.0, 70.0) * (fade / 255.0);          // Floor 2 / 3 exit powered
        } else if (v.flag > 1.5) {
            c = vec3<f32>(180.0, 28.0, 20.0) * (fade * 0.65 / 255.0);  // sealed exit
        } else if (u.p1.z > 0.5) {
            c = vec3<f32>(30.0, 235.0, 70.0) * (fade / 255.0);          // Floor 1 exit sign
        }
    } else if (mi == M_GLOW) {
        let fade = 1.0 - 0.55 * smoothstep(6.0, 22.0, d);
        c = vec3<f32>(0.24, 0.96, 0.44) * (fade * max(v.flag, 0.0));
    } else {
        let fade = 1.0 - 0.7 * smoothstep(3.0, 16.0, d);
        c = vec3<f32>(220.0, 210.0, 190.0) * (fade * u.p1.w / 255.0); // the eyes
    }
    return vec4<f32>(c, 1.0);
}

// ---------------------------------------------------------------------------
// The Wraith (GPU-skinned 3D character mesh from wraith.glb)
// ---------------------------------------------------------------------------

struct WraithU {
    posScale: vec4<f32>, // (mx, my, mz, scale)
    rotMisc: vec4<f32>,  // (sinYaw, cosYaw, time, jumpscareFlash)
    bones: array<mat4x4<f32>, 69>,
};

@group(1) @binding(0) var<uniform> wu: WraithU;
@group(1) @binding(1) var wTex: texture_2d<f32>;
@group(1) @binding(2) var wSamp: sampler;

struct WMIn {
    @location(0) pos_u: vec4<f32>,
    @location(1) nrm_v: vec4<f32>,
    @location(2) joints: vec4<f32>,
    @location(3) weights: vec4<f32>,
};

struct WMOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) wp: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) uv: vec2<f32>,
    @location(3) lp: vec3<f32>,
};

@vertex
fn vsM(i: WMIn) -> WMOut {
    var o: WMOut;
    let s = wu.posScale.w;
    let sy = wu.rotMisc.x;
    let cy = wu.rotMisc.y;

    let j = vec4<u32>(clamp(i.joints + vec4<f32>(0.5), vec4<f32>(0.0), vec4<f32>(68.0)));
    let w = i.weights;
    let skinM = wu.bones[j.x] * w.x + wu.bones[j.y] * w.y + wu.bones[j.z] * w.z + wu.bones[j.w] * w.w;
    let localSkinned = (skinM * vec4<f32>(i.pos_u.xyz, 1.0)).xyz;
    let lp = localSkinned * s;
    let ln = (skinM * vec4<f32>(i.nrm_v.xyz, 0.0)).xyz;

    let rx = lp.x * cy + lp.z * sy;
    let rz = -lp.x * sy + lp.z * cy;
    let wp = vec3<f32>(wu.posScale.x + rx, wu.posScale.y + lp.y, wu.posScale.z + rz);
    let rel = wp - u.eye.xyz;
    let zc = dot(rel, u.fwd.xyz);
    let xc = dot(rel, u.right.xyz);
    let yc = dot(rel, u.up.xyz);
    o.pos = vec4<f32>(xc * (2.0 * u.p0.x / u.p0.y), yc * (2.0 * u.p0.x / u.p0.z), PNA * zc + PNB, zc);
    o.wp = wp;
    o.normal = normalize(vec3<f32>(ln.x * cy + ln.z * sy, ln.y, -ln.x * sy + ln.z * cy));
    o.uv = vec2<f32>(i.pos_u.w, i.nrm_v.w);
    // Use bind-pose coordinates so headMask always stays locked to skull vertices
    o.lp = i.pos_u.xyz;
    return o;
}

@fragment
fn fsM(v: WMOut) -> @location(0) vec4<f32> {
    let tex = textureSampleLevel(wTex, wSamp, v.uv, 0.0).rgb;
    let n = normalize(v.normal);
    let dvec = v.wp - u.eye.xyz;
    let d = max(length(dvec), 0.01);
    let L = dvec / d;
    let ndv = clamp(-dot(n, L), 0.0, 1.0);
    var beam = 0.0;
    var spec = 0.0;
    if (u.p1.x > 0.5) {
        let dotf = dot(u.fwd.xyz, L);
        let core = smoothstep(COS_OUT, COS_IN, dotf);
        let cone = core + 0.3 * (1.0 - core) * smoothstep(COS_SPILL, COS_OUT, dotf);
        // Flashlight reaches smoothly down dark corridors so the figure emerges naturally out of fog
        let att = 1.0 - smoothstep(ATT_IN, ATT_OUT, d);
        let wrap = clamp((-dot(n, L) + 0.18) / 1.18, 0.0, 1.0);
        beam = BEAMGAIN * cone * att * u.p1.y * (0.20 + 0.80 * wrap);
        spec = pow(max(ndv, 0.001), 14.0) * 0.34 * cone * att * u.p1.y;
    }
    beam += evalPartnerBeam(v.wp, n, ATT_OUT, 0.18);
    let scare = clamp(wu.rotMisc.w, 0.0, 1.0);
    let darkAdapt = select(0.0, 0.055 * (1.0 - smoothstep(1.2, 4.5, d)), u.p1.x < 0.5);
    let amb = (AMBIENT * 0.90 + darkAdapt) * (1.0 + 0.18 * n.y);
    let brGlow = evalBreakerGlow(v.wp, n, true) + evalFloor1Emergency(v.wp, n, true) + evalHospLights(v.wp, n, true);
    let fog = exp(-FOGD * d);

    // Natural skin, pale corpse, or pitch-black Shadow Stalker (pale < -0.5)
    let paleRaw = wu.rotMisc.z;
    var wraithCol = tex * vec3<f32>(0.88, 0.85, 0.84);
    if (paleRaw < -0.5) {
        // Void-black Shadow Stalker: barely catches dim specular highlight in flashlight beam
        wraithCol = vec3<f32>(0.022, 0.022, 0.028);
        spec *= 0.45;
    } else {
        let pale = clamp(paleRaw, 0.0, 1.0);
        let luma = dot(tex, vec3<f32>(0.299, 0.587, 0.114));
        let paleTex = mix(tex, vec3<f32>(luma * 1.18 + 0.11), 0.56);
        wraithCol = mix(wraithCol, paleTex * vec3<f32>(0.96, 1.00, 1.03), pale);
    }
    let lit = wraithCol * ((vec3<f32>(amb + beam) + brGlow) * fog + vec3<f32>(scare * 0.95));
    let bri = select(1.0, clamp(u.eye.w, 0.50, 1.90), u.eye.w > 0.01);
    let c = (lit + vec3<f32>(spec * fog)) * bri;
    return vec4<f32>(c, 1.0);
}

@fragment
fn fsP(v: WMOut) -> @location(0) vec4<f32> {
    let texS = textureSampleLevel(wTex, wSamp, v.uv, 0.0);
    if (texS.a < 0.25) { discard; }
    let tex = texS.rgb;
    let n = normalize(v.normal);
    let dvec = v.wp - u.eye.xyz;
    let d = max(length(dvec), 0.01);
    let L = dvec / d;
    let ndv = clamp(-dot(n, L), 0.0, 1.0);
    var beam = 0.0;
    var spec = 0.0;
    if (u.p1.x > 0.5) {
        let dotf = dot(u.fwd.xyz, L);
        let core = smoothstep(COS_OUT, COS_IN, dotf);
        let cone = core + 0.3 * (1.0 - core) * smoothstep(COS_SPILL, COS_OUT, dotf);
        let att = 1.0 - smoothstep(ATT_IN, ATT_OUT, d);
        let lam = max(-dot(n, L), 0.0);
        beam = BEAMGAIN * cone * att * u.p1.y * (0.25 + 0.75 * lam);
        spec = pow(max(ndv, 0.001), 16.0) * 0.14 * cone * att * u.p1.y;
    }
    beam += evalPartnerBeam(v.wp, n, ATT_OUT, 0.12);
    let darkAdapt = select(0.0, 0.095 * (1.0 - smoothstep(1.2, 4.8, d)), u.p1.x < 0.5);
    let amb = (AMBIENT * 0.95 + darkAdapt) * (1.0 + 0.18 * n.y);
    let brGlow = evalBreakerGlow(v.wp, n, false) + evalFloor1Emergency(v.wp, n, false) + evalHospLights(v.wp, n, false);
    let fog = exp(-FOGD * d);

    // Subtle foreground bounce light on hands/clothes near camera, especially when holding active flashlight
    let nearFade = 1.0 - smoothstep(0.65, 1.45, d);
    let wrap = clamp((-dot(n, L) + 0.35) / 1.35, 0.08, 1.0);
    let fres = pow(max(1.0 - ndv, 0.001), 2.8) * 0.16;
    let fgAmt = select(0.14 * wrap + fres, (0.26 + 0.32 * wrap + fres) * u.p1.y, u.p1.x > 0.5) * nearFade;
    var pTex = tex;
    var eyeEmissive = vec3<f32>(0.0);
    if (wu.rotMisc.w > 0.5) {
        // Infected / bloodied hospital monsters (rotMisc.w = 1 = active monster, 2 = dead/neutralized corpse)
        let isMonster = wu.rotMisc.w < 1.5;
        let splatter = smoothstep(0.58, 0.80, fbm3(v.lp.xz * 7.5 + v.lp.y * 2.2));
        pTex = mix(tex, vec3<f32>(0.28, 0.02, 0.02), splatter * 0.55);
        // Wet crimson sheen on bloodied patches
        let redDom = clamp((tex.r - max(tex.g, tex.b)) * 2.5, 0.0, 1.0);
        spec *= (1.0 + redDom * 2.4);
        // Glowing monster pinprick eyes tagged via alpha=140 (0.55) ONLY while active monster
        let eyeGlow = select(0.0, step(0.32, texS.a) * step(texS.a, 0.72), isMonster);
        eyeEmissive = vec3<f32>(1.35, 0.16, 0.10) * eyeGlow;
    }
    let lit = pTex * ((vec3<f32>(amb + beam + fgAmt) + brGlow) * fog);
    let bri = select(1.0, clamp(u.eye.w, 0.50, 1.90), u.eye.w > 0.01);
    let c = (lit + vec3<f32>(spec * fog) + eyeEmissive * fog) * bri;
    return vec4<f32>(c, 1.0);
}

// ---------------------------------------------------------------------------
// Dark cloud shroud billboard around the Wraith's body (leaves head exposed)
// ---------------------------------------------------------------------------

struct ShroudIn {
    @location(0) pos_uv: vec4<f32>, // xyz = world pos, w = u (-1..1)
    @location(1) misc: vec4<f32>,   // x = v (-1..1, -1 bottom .. +1 top), y = d, z = scare, w = 0
};

struct ShroudOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) suv: vec2<f32>,
    @location(1) dist_scare: vec2<f32>,
};

@vertex
fn vsS(i: ShroudIn) -> ShroudOut {
    var o: ShroudOut;
    let rel = i.pos_uv.xyz - u.eye.xyz;
    let zc = dot(rel, u.fwd.xyz);
    let xc = dot(rel, u.right.xyz);
    let yc = dot(rel, u.up.xyz);
    o.pos = vec4<f32>(xc * (2.0 * u.p0.x / u.p0.y), yc * (2.0 * u.p0.x / u.p0.z), PNA * zc + PNB, zc);
    o.suv = vec2<f32>(i.pos_uv.w, i.misc.x);
    o.dist_scare = vec2<f32>(i.misc.y, i.misc.z);
    return o;
}

@fragment
fn fsS(v: ShroudOut) -> @location(0) vec4<f32> {
    let t = u.p0.w;
    // Swirling shadow wisps moving upward around torso & legs
    let w1 = sin(v.suv.x * 5.2 + t * 2.1 + sin(v.suv.y * 4.0 - t * 1.6));
    let w2 = cos(v.suv.y * 6.5 - t * 3.1 + cos(v.suv.x * 4.8 + t * 1.3));
    let wisp = 0.62 + 0.38 * (0.5 + 0.5 * w1 * w2);

    // Elliptical body silhouette: dense around waist/chest, fades before the head (suv.y > 0.42)
    let rx = v.suv.x * 1.15;
    let ry = (v.suv.y + 0.15) * 1.1;
    let r = sqrt(rx * rx + ry * ry);
    let radial = 1.0 - smoothstep(0.28, 0.98, r);
    let headClear = 1.0 - smoothstep(0.28, 0.72, v.suv.y);

    // Thicker from afar to hide the body, thins when very close so the body shows through
    let d = v.dist_scare.x;
    let scare = v.dist_scare.y;
    let distDensity = mix(0.92, 0.48, smoothstep(9.0, 2.8, d));
    let alpha = clamp(radial * headClear * wisp * distDensity * (1.0 - clamp(scare, 0.0, 1.0)), 0.0, 0.94);
    return vec4<f32>(0.01, 0.008, 0.014, alpha);
}

// ---------------------------------------------------------------------------
// Additive depth-tested volumetric flashlight shafts, dust motes & pipe spray
// ---------------------------------------------------------------------------

struct FXIn {
    @location(0) pos_u: vec4<f32>, // xyz = world pos, w = u (-1..1 across width)
    @location(1) misc: vec4<f32>,  // x = v (0..1 along shaft or -1..1), y = kind (0 beam, 1 dust, 2 spray, 3 glow-dust), z = alpha, w = seed
};

struct FXOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
    @location(1) info: vec4<f32>, // x = kind, y = alpha, z = worldDist, w = seed
};

@vertex
fn vsFX(i: FXIn) -> FXOut {
    var o: FXOut;
    let rel = i.pos_u.xyz - u.eye.xyz;
    let zc = dot(rel, u.fwd.xyz);
    let xc = dot(rel, u.right.xyz);
    let yc = dot(rel, u.up.xyz);
    o.pos = vec4<f32>(xc * (2.0 * u.p0.x / u.p0.y), yc * (2.0 * u.p0.x / u.p0.z), PNA * zc + PNB, zc);
    o.uv = vec2<f32>(i.pos_u.w, i.misc.x);
    o.info = vec4<f32>(i.misc.y, i.misc.z, length(rel), i.misc.w);
    return o;
}

@fragment
fn fsFX(v: FXOut) -> @location(0) vec4<f32> {
    let kind = i32(round(v.info.x));
    let amp = v.info.y;
    let d = v.info.z;
    let seed = v.info.w;
    let bri = select(1.0, clamp(u.eye.w, 0.50, 1.90), u.eye.w > 0.01);
    let fog = exp(-FOGD * 0.72 * d);

    if (kind == 0) {
        // Volumetric beam ribbon: smooth across u (-1..1) and tapered downrange v (0..1)
        let rEdge = max(0.0, 1.0 - abs(v.uv.x));
        let coreProf = pow(rEdge, 2.1);
        let nearFade = smoothstep(0.01, 0.11, v.uv.y);
        let farFade = 1.0 - smoothstep(0.24, 1.0, v.uv.y);
        let streak = 0.92 + 0.08 * sin(v.uv.y * 8.0 - u.p0.w * 1.1 + seed);
        let a = coreProf * nearFade * farFade * amp * streak * fog;
        let col = vec3<f32>(0.95, 0.93, 0.82) * bri;
        return vec4<f32>(col, a);
    }

    if (kind == 2) {
        // Leaking pipe water spray droplet / mist puff
        let r2 = dot(v.uv, v.uv);
        if (r2 > 1.0) { discard; }
        let dropShape = exp(-r2 * mix(2.2, 3.6, seed));
        let a = dropShape * amp * fog;
        let col = mix(vec3<f32>(0.68, 0.84, 0.96), vec3<f32>(0.92, 0.97, 1.0), seed) * bri;
        return vec4<f32>(col, a);
    }

    // kind == 1 (beam dust mote) or kind == 3 (emerald glowstick dust mote)
    let r2 = dot(v.uv, v.uv);
    if (r2 > 1.0) { discard; }
    let mote = exp(-r2 * 3.0);
    let twinkle = 0.72 + 0.28 * sin(u.p0.w * 3.1 + seed * 17.3);
    let a = mote * amp * twinkle * fog;
    let col = select(vec3<f32>(0.96, 0.93, 0.80), vec3<f32>(0.32, 0.98, 0.50), kind == 3) * bri;
    return vec4<f32>(col, a);
}

