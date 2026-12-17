// Fast Garland-Heckbert QEM mesh decimator operating directly on full-res meshes
// without coarse voxel pre-welding (preserves thin poles, hooks, bezels & double-sided panels).
//
// Binary input format (little-endian):
//   u32 n_verts, u32 n_tris, u32 target_tris
//   f64 pts[3 * n_verts]
//   i32 tris[3 * n_tris]
//   f32 v_lum[n_verts]
//
// Binary output format:
//   u32 out_verts, u32 out_tris
//   f64 pts[3 * out_verts]
//   i32 tris[3 * out_tris]

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <queue>
#include <unordered_map>
#include <utility>
#include <vector>

struct Vec3 {
    double x, y, z;
};

static inline Vec3 operator+(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 operator-(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 operator*(Vec3 a, double s) { return {a.x * s, a.y * s, a.z * s}; }
static inline double dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 cross(Vec3 a, Vec3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
static inline double norm2(Vec3 a) { return dot(a, a); }

// Symmetric 4x4 matrix stored as 10 upper-triangle doubles:
// [q00, q01, q02, q03, q11, q12, q13, q22, q23, q33]
struct Quadric {
    double q[10];
    void zero() { std::memset(q, 0, sizeof(q)); }
    void addPlane(double a, double b, double c, double d, double w) {
        q[0] += w * a * a; q[1] += w * a * b; q[2] += w * a * c; q[3] += w * a * d;
        q[4] += w * b * b; q[5] += w * b * c; q[6] += w * b * d;
        q[7] += w * c * c; q[8] += w * c * d;
        q[9] += w * d * d;
    }
    void add(const Quadric& o) {
        for (int i = 0; i < 10; ++i) q[i] += o.q[i];
    }
    double eval(Vec3 p) const {
        double v =
            q[0] * p.x * p.x + 2.0 * q[1] * p.x * p.y + 2.0 * q[2] * p.x * p.z + 2.0 * q[3] * p.x +
            q[4] * p.y * p.y + 2.0 * q[5] * p.y * p.z + 2.0 * q[6] * p.y +
            q[7] * p.z * p.z + 2.0 * q[8] * p.z +
            q[9];
        return v > 0.0 ? v : 0.0;
    }
};

struct EdgeItem {
    float cost;
    int32_t u, v;
    int32_t vu, vv;
    bool operator>(const EdgeItem& o) const { return cost > o.cost; }
};

static inline uint64_t packEdge(int32_t a, int32_t b) {
    uint32_t lo = static_cast<uint32_t>(a < b ? a : b);
    uint32_t hi = static_cast<uint32_t>(a < b ? b : a);
    return (static_cast<uint64_t>(lo) << 32) | hi;
}

int main(int argc, char** argv) {
    if (argc < 3) {
        std::fprintf(stderr, "Usage: qem_bake <in.bin> <out.bin>\n");
        return 1;
    }
    FILE* fin = std::fopen(argv[1], "rb");
    if (!fin) return 1;

    uint32_t n_verts = 0, n_tris = 0, target_tris = 0;
    if (std::fread(&n_verts, 4, 1, fin) != 1 ||
        std::fread(&n_tris, 4, 1, fin) != 1 ||
        std::fread(&target_tris, 4, 1, fin) != 1) {
        std::fclose(fin);
        return 1;
    }

    std::vector<double> raw_pts(3ULL * n_verts);
    std::vector<int32_t> raw_tris(3ULL * n_tris);
    std::vector<float> raw_lum(n_verts);
    if (std::fread(raw_pts.data(), 8, 3ULL * n_verts, fin) != 3ULL * n_verts ||
        std::fread(raw_tris.data(), 4, 3ULL * n_tris, fin) != 3ULL * n_tris ||
        std::fread(raw_lum.data(), 4, n_verts, fin) != n_verts) {
        std::fclose(fin);
        return 1;
    }
    std::fclose(fin);

    // 1. Exact micro-weld (tolerance ~0.05 mm) so only duplicate seam vertices merge; zero wall collapse!
    struct PosKey {
        int64_t x, y, z;
        bool operator==(const PosKey& o) const { return x == o.x && y == o.y && z == o.z; }
    };
    struct PosHash {
        size_t operator()(const PosKey& k) const {
            uint64_t h = static_cast<uint64_t>(k.x) * 73856093ULL ^
                         static_cast<uint64_t>(k.y) * 19349663ULL ^
                         static_cast<uint64_t>(k.z) * 83492791ULL;
            return static_cast<size_t>(h);
        }
    };

    std::unordered_map<PosKey, int32_t, PosHash> pos_map;
    pos_map.reserve(n_verts);
    std::vector<int32_t> remap(n_verts);
    std::vector<Vec3> pts;
    std::vector<float> vlum;
    pts.reserve(n_verts);
    vlum.reserve(n_verts);

    for (uint32_t i = 0; i < n_verts; ++i) {
        double x = raw_pts[3ULL * i + 0];
        double y = raw_pts[3ULL * i + 1];
        double z = raw_pts[3ULL * i + 2];
        PosKey k{
            static_cast<int64_t>(std::llround(x * 20000.0)),
            static_cast<int64_t>(std::llround(y * 20000.0)),
            static_cast<int64_t>(std::llround(z * 20000.0))
        };
        auto it = pos_map.find(k);
        if (it == pos_map.end()) {
            int32_t id = static_cast<int32_t>(pts.size());
            pos_map.emplace(k, id);
            pts.push_back({x, y, z});
            vlum.push_back(raw_lum[i]);
            remap[i] = id;
        } else {
            remap[i] = it->second;
        }
    }
    pos_map.clear();

    const int32_t V = static_cast<int32_t>(pts.size());
    std::vector<int32_t> tris;
    tris.reserve(3ULL * n_tris);
    std::vector<Vec3> fn;
    fn.reserve(n_tris);
    std::vector<Quadric> Q(V);
    for (auto& q : Q) q.zero();

    std::vector<std::vector<int32_t>> v2t(V);
    std::unordered_map<uint64_t, int32_t> edge_cnt;
    edge_cnt.reserve(n_tris * 2ULL);

    for (uint32_t t = 0; t < n_tris; ++t) {
        int32_t a = remap[raw_tris[3ULL * t + 0]];
        int32_t b = remap[raw_tris[3ULL * t + 1]];
        int32_t c = remap[raw_tris[3ULL * t + 2]];
        if (a == b || b == c || c == a) continue;
        Vec3 cr = cross(pts[b] - pts[a], pts[c] - pts[a]);
        double len = std::sqrt(norm2(cr));
        if (len < 1e-11) continue;
        Vec3 n = cr * (1.0 / len);
        double area = 0.5 * len;
        double d = -dot(n, pts[a]);

        int32_t tid = static_cast<int32_t>(fn.size());
        tris.push_back(a);
        tris.push_back(b);
        tris.push_back(c);
        fn.push_back(n);

        Q[a].addPlane(n.x, n.y, n.z, d, area);
        Q[b].addPlane(n.x, n.y, n.z, d, area);
        Q[c].addPlane(n.x, n.y, n.z, d, area);

        v2t[a].push_back(tid);
        v2t[b].push_back(tid);
        v2t[c].push_back(tid);

        edge_cnt[packEdge(a, b)]++;
        edge_cnt[packEdge(b, c)]++;
        edge_cnt[packEdge(c, a)]++;
    }

    const int32_t T = static_cast<int32_t>(fn.size());

    // Add boundary perpendicular planes so open caps/poles don't erode
    for (const auto& kv : edge_cnt) {
        if (kv.second == 1) {
            int32_t u = static_cast<int32_t>(kv.first >> 32);
            int32_t v = static_cast<int32_t>(kv.first & 0xFFFFFFFFULL);
            for (int32_t tid : v2t[u]) {
                int32_t ta = tris[3 * tid], tb = tris[3 * tid + 1], tc = tris[3 * tid + 2];
                if (ta == v || tb == v || tc == v) {
                    Vec3 ev = pts[v] - pts[u];
                    Vec3 bn = cross(ev, fn[tid]);
                    double bl = std::sqrt(norm2(bn));
                    if (bl > 1e-10) {
                        bn = bn * (1.0 / bl);
                        double bd = -dot(bn, pts[u]);
                        double el = std::sqrt(norm2(ev));
                        Q[u].addPlane(bn.x, bn.y, bn.z, bd, el * 2.5);
                        Q[v].addPlane(bn.x, bn.y, bn.z, bd, el * 2.5);
                    }
                    break;
                }
            }
        }
    }

    std::vector<uint8_t> t_alive(T, 1);
    std::vector<uint8_t> v_alive(V, 1);
    std::vector<int32_t> v_ver(V, 0);
    int32_t live_tris = T;

    auto evalEdge = [&](int32_t u, int32_t v, int& best_mode, Vec3& best_p) -> float {
        Vec3 pu = pts[u], pv = pts[v];
        Vec3 pm = (pu + pv) * 0.5;
        Quadric qs = Q[u];
        qs.add(Q[v]);
        double c0 = qs.eval(pu);
        double c1 = qs.eval(pv);
        double c2 = qs.eval(pm);
        double best_c = c2;
        best_mode = 2;
        best_p = pm;
        if (c0 < best_c) { best_c = c0; best_mode = 0; best_p = pu; }
        if (c1 < best_c) { best_c = c1; best_mode = 1; best_p = pv; }
        double dl = std::abs(static_cast<double>(vlum[u] - vlum[v]));
        if (dl > 0.25) best_c += dl * 0.015;
        double el2 = norm2(pv - pu);
        best_c += el2 * 1e-5;
        return static_cast<float>(best_c);
    };

    std::vector<int32_t> seen_t(T, 0);
    int32_t stamp = 1;

    auto isValid = [&](int32_t u, int32_t v, Vec3 new_p) -> bool {
        if (norm2(pts[v] - pts[u]) > 0.22 * 0.22) return false;
        ++stamp;
        for (int32_t tid : v2t[u]) {
            if (t_alive[tid]) seen_t[tid] = stamp;
        }
        // Check all incident triangles touching u or v except shared ones
        auto checkList = [&](const std::vector<int32_t>& lst, bool is_v) -> bool {
            for (int32_t tid : lst) {
                if (!t_alive[tid]) continue;
                int32_t a = tris[3 * tid], b = tris[3 * tid + 1], c = tris[3 * tid + 2];
                if (is_v && seen_t[tid] == stamp) continue;
                if (!is_v && (a == v || b == v || c == v)) continue;
                Vec3 p0 = (a == u || a == v) ? new_p : pts[a];
                Vec3 p1 = (b == u || b == v) ? new_p : pts[b];
                Vec3 p2 = (c == u || c == v) ? new_p : pts[c];
                Vec3 cr = cross(p1 - p0, p2 - p0);
                double l2 = norm2(cr);
                if (l2 < 1e-18) return false;
                Vec3 nn = cr * (1.0 / std::sqrt(l2));
                if (dot(nn, fn[tid]) < 0.35) return false;
            }
            return true;
        };
        return checkList(v2t[u], false) && checkList(v2t[v], true);
    };

    std::priority_queue<EdgeItem, std::vector<EdgeItem>, std::greater<EdgeItem>> pq;
    std::vector<EdgeItem> init_items;
    init_items.reserve(edge_cnt.size());
    for (const auto& kv : edge_cnt) {
        int32_t u = static_cast<int32_t>(kv.first >> 32);
        int32_t v = static_cast<int32_t>(kv.first & 0xFFFFFFFFULL);
        int m = 0; Vec3 p{};
        float c = evalEdge(u, v, m, p);
        init_items.push_back({c, u, v, 0, 0});
    }
    edge_cnt.clear();
    pq = std::priority_queue<EdgeItem, std::vector<EdgeItem>, std::greater<EdgeItem>>(
        std::greater<EdgeItem>(), std::move(init_items));

    std::vector<int32_t> nbs;
    nbs.reserve(64);

    while (live_tris > static_cast<int32_t>(target_tris) && !pq.empty()) {
        EdgeItem top = pq.top();
        pq.pop();
        int32_t u = top.u, v = top.v;
        if (!v_alive[u] || !v_alive[v] || v_ver[u] != top.vu || v_ver[v] != top.vv) continue;

        int mode = 0;
        Vec3 new_p{};
        evalEdge(u, v, mode, new_p);
        if (!isValid(u, v, new_p)) continue;

        bool has_shared = false;
        for (int32_t tid : v2t[u]) {
            if (!t_alive[tid]) continue;
            int32_t a = tris[3 * tid], b = tris[3 * tid + 1], c = tris[3 * tid + 2];
            if (a == v || b == v || c == v) {
                t_alive[tid] = 0;
                --live_tris;
                has_shared = true;
            }
        }
        if (!has_shared) continue;

        pts[v] = new_p;
        Q[v].add(Q[u]);
        if (mode == 0) vlum[v] = vlum[u];
        else if (mode == 2) vlum[v] = 0.5f * (vlum[v] + vlum[u]);
        v_alive[u] = 0;
        ++v_ver[v];

        for (int32_t tid : v2t[u]) {
            if (!t_alive[tid]) continue;
            for (int k = 0; k < 3; ++k) {
                if (tris[3 * tid + k] == u) tris[3 * tid + k] = v;
            }
            v2t[v].push_back(tid);
        }
        std::vector<int32_t>().swap(v2t[u]);

        // Compact v2t[v], recompute normals & neighbor list
        nbs.clear();
        size_t write_idx = 0;
        for (size_t i = 0; i < v2t[v].size(); ++i) {
            int32_t tid = v2t[v][i];
            if (!t_alive[tid]) continue;
            int32_t a = tris[3 * tid], b = tris[3 * tid + 1], c = tris[3 * tid + 2];
            if (a == b || b == c || c == a) {
                t_alive[tid] = 0;
                --live_tris;
                continue;
            }
            Vec3 cr = cross(pts[b] - pts[a], pts[c] - pts[a]);
            double l2 = norm2(cr);
            if (l2 > 1e-22) fn[tid] = cr * (1.0 / std::sqrt(l2));
            v2t[v][write_idx++] = tid;
            if (a != v && v_alive[a]) nbs.push_back(a);
            if (b != v && v_alive[b]) nbs.push_back(b);
            if (c != v && v_alive[c]) nbs.push_back(c);
        }
        v2t[v].resize(write_idx);

        std::sort(nbs.begin(), nbs.end());
        nbs.erase(std::unique(nbs.begin(), nbs.end()), nbs.end());
        for (int32_t nb : nbs) {
            int32_t uu = v < nb ? v : nb;
            int32_t vv = v < nb ? nb : v;
            int m2 = 0; Vec3 p2{};
            float c2 = evalEdge(uu, vv, m2, p2);
            pq.push({c2, uu, vv, v_ver[uu], v_ver[vv]});
        }
    }

    // Compact output vertices & triangles
    std::vector<int32_t> out_vid(V, -1);
    std::vector<double> out_pts;
    std::vector<int32_t> out_tris;
    out_pts.reserve(target_tris * 6);
    out_tris.reserve(live_tris * 3);

    for (int32_t tid = 0; tid < T; ++tid) {
        if (!t_alive[tid]) continue;
        for (int k = 0; k < 3; ++k) {
            int32_t old_v = tris[3 * tid + k];
            int32_t nv = out_vid[old_v];
            if (nv < 0) {
                nv = static_cast<int32_t>(out_pts.size() / 3);
                out_vid[old_v] = nv;
                out_pts.push_back(pts[old_v].x);
                out_pts.push_back(pts[old_v].y);
                out_pts.push_back(pts[old_v].z);
            }
            out_tris.push_back(nv);
        }
    }

    uint32_t ov = static_cast<uint32_t>(out_pts.size() / 3);
    uint32_t ot = static_cast<uint32_t>(out_tris.size() / 3);
    FILE* fout = std::fopen(argv[2], "wb");
    if (!fout) return 1;
    std::fwrite(&ov, 4, 1, fout);
    std::fwrite(&ot, 4, 1, fout);
    std::fwrite(out_pts.data(), 8, out_pts.size(), fout);
    std::fwrite(out_tris.data(), 4, out_tris.size(), fout);
    std::fclose(fout);
    return 0;
}
