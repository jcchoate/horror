// Dedicated low-res Security Room CCTV CRT screen shader (4 live offscreen feeds)

struct U {
    eye: vec4<f32>,
    fwd: vec4<f32>,
    right: vec4<f32>,
    up: vec4<f32>,
    p0: vec4<f32>,
    p1: vec4<f32>,
};

@group(0) @binding(0) var<uniform> u: U;

@group(1) @binding(0) var cctv0: texture_2d<f32>;
@group(1) @binding(1) var cctv1: texture_2d<f32>;
@group(1) @binding(2) var cctv2: texture_2d<f32>;
@group(1) @binding(3) var cctv3: texture_2d<f32>;
@group(1) @binding(4) var cSamp: sampler;

const PN = 0.05;
const PF = 38.0;
const PNA = PF / (PF - PN);
const PNB = -(PF * PN) / (PF - PN);

struct VIn {
    @location(0) pos: vec4<f32>,
    @location(1) normal: vec4<f32>,
    @location(2) mf: vec4<f32>, // x = camIdx (0..3), zw = screen uv
};

struct VOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) wp: vec3<f32>,
    @location(1) uv: vec2<f32>,
    @location(2) camIdx: f32,
};

@vertex
fn vsCctv(i: VIn) -> VOut {
    var o: VOut;
    let rel = i.pos.xyz - u.eye.xyz;
    let zc = dot(rel, u.fwd.xyz);
    let xc = dot(rel, u.right.xyz);
    let yc = dot(rel, u.up.xyz);
    o.pos = vec4<f32>(xc * (2.0 * u.p0.x / u.p0.y), yc * (2.0 * u.p0.x / u.p0.z), PNA * zc + PNB, zc);
    o.wp = i.pos.xyz;
    o.uv = i.mf.zw;
    o.camIdx = i.mf.x;
    return o;
}

@fragment
fn fsCctv(v: VOut) -> @location(0) vec4<f32> {
    let cid = i32(round(v.camIdx));
    let uv = clamp(v.uv, vec2<f32>(0.0), vec2<f32>(1.0));
    var feed = vec3<f32>(0.02, 0.05, 0.04);
    if (cid == 0) {
        feed = textureSampleLevel(cctv0, cSamp, uv, 0.0).rgb;
    } else if (cid == 1) {
        feed = textureSampleLevel(cctv1, cSamp, uv, 0.0).rgb;
    } else if (cid == 2) {
        feed = textureSampleLevel(cctv2, cSamp, uv, 0.0).rgb;
    } else {
        feed = textureSampleLevel(cctv3, cSamp, uv, 0.0).rgb;
    }
    let scan = 0.84 + 0.16 * sin(uv.y * 220.0 + u.p0.w * 9.0);
    let vig = smoothstep(0.0, 0.08, uv.x) * smoothstep(1.0, 0.92, uv.x)
            * smoothstep(0.0, 0.08, uv.y) * smoothstep(1.0, 0.92, uv.y);
    let luma = dot(feed, vec3<f32>(0.299, 0.587, 0.114));
    let graded = mix(vec3<f32>(luma * 0.72, luma * 1.18 + 0.03, luma * 0.85), feed * vec3<f32>(0.85, 1.12, 0.96), 0.45);
    let recDot = step(length(uv - vec2<f32>(0.89, 0.13)), 0.036) * step(0.0, sin(u.p0.w * 4.0));
    let d = length(v.wp - u.eye.xyz);
    let fog = exp(-0.13 * d);
    let bri = select(1.0, clamp(u.eye.w, 0.50, 1.90), u.eye.w > 0.01);
    let outCol = (graded * scan * vig * 1.45 + vec3<f32>(0.95, 0.12, 0.10) * recDot) * fog * bri;
    return vec4<f32>(outCol, 1.0);
}
