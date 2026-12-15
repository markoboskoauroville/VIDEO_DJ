#!/usr/bin/env python3
"""build_proxies.py: the ONE maker of Video DJ's proxies (the app runs this file; a person may too).

  python3 build_proxies.py FILE.angles.json PROJECT_FOLDER [--tile 720] [--src 1080] [--lut FILE.cube] [--force] [--only-src]

Reads the sync's angles file (format "mantra-angles"). Makes in PROJECT_FOLDER
  proxy/src/<angle id>.mp4  one all-intra H.264 file per angle IN SOURCE TIME: frame N = frame N of the original, the whole
                            clip, nothing shifted, retimed or padded; the viewing LUT baked in for log footage. Made once,
                            never again when the sync changes. The frame count is checked against the original.
  proxy/mosaic.mp4          every angle tiled into one all-intra picture IN FILM TIME (frame 0 = the lead-in before song
                            second 0, if any). Each tile is laid from its source proxy by a map film frame -> source frame:
                            the angle's offset, its phrase-wise offsets (sync.pieces / phrases with an own offset) and the
                            own source in-points of the pieces of the file's edit (base slips, flashes). No new decode of
                            the originals: a sync change only relays this one file. One decoder plays all angles, so they
                            can never drift against each other, and switching, scrubbing and slow play are instant.
  proxy/mosaic.json         the layout the app reads.
Progress lines on stdout: "PROGRESS <0..1> <text>". The originals are only read."""
import json, os, subprocess, sys, shutil, hashlib

def ffmpeg_path():
    for p in ("/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"):
        if os.path.exists(p): return p
    return shutil.which("ffmpeg")

def say(p, text): print("PROGRESS %.4f %s" % (p, text), flush=True)

def esc(path):  # a path inside a filter graph
    return path.replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'").replace(",", "\\,").replace("[", "\\[").replace("]", "\\]")

def grid(n):
    if n <= 1: return 1, 1
    if n <= 2: return 2, 1
    if n <= 4: return 2, 2
    if n <= 6: return 3, 2
    if n <= 9: return 3, 3
    if n <= 12: return 4, 3
    return 4, 4

def run(cmd, total_frames, lo, hi, text):
    p = subprocess.Popen(cmd + ["-progress", "pipe:1", "-nostats"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    for line in p.stdout:
        if line.startswith("frame="):
            try: say(lo + (hi - lo) * min(1, int(line.split("=")[1]) / max(1, total_frames)), text)
            except ValueError: pass
    err = p.stderr.read()
    if p.wait() != 0:
        print("ERROR " + err[-1500:], flush=True); sys.exit(1)

def probe_frames(ff, path):
    fp = os.path.join(os.path.dirname(ff), "ffprobe")
    r = subprocess.run([fp, "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=nb_frames", "-of", "csv=p=0", path], capture_output=True, text=True)
    try: return int(r.stdout.strip().split(",")[0])
    except ValueError: return -1

def fade_seconds(it):
    """how long a base piece dissolves in, in seconds (0 = a cut). The dissolve starts at the piece's own start."""
    for k in ("fade", "dissolve", "join_seconds", "dissolve_seconds"):
        v = it.get(k)
        if isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0: return float(v)
    for k in ("fade_frames", "join_frames", "dissolve_frames"):
        v = it.get(k)
        if isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0: return -float(v)          # negative = frames, the caller knows the rate
    return 0.0

def frame_map(J, g, fps, N, lead_f, src_frames):
    """film frame -> source frame of this angle (-1 = no picture)"""
    sy = g.get("sync") or {}
    off, speed = float(sy.get("offset") or 0), 1 + float(sy.get("drift_ppm") or 0) / 1e6
    # picture_correction_frames: whole frames the picture lies LATER than the offset says (the visible hits ask for it).
    # It belongs to the offset and to the phrases; edit pieces carry it in their source_frame already.
    corr = int(sy.get("picture_correction_frames") or 0)
    m = [0] * N
    for F in range(N):
        m[F] = int(round((off + speed * ((F - lead_f) / fps)) * fps)) - corr
    def lay(song_a, song_b, src0=None, offset=None):
        a = max(0, int(round(song_a * fps)) + lead_f); b = min(N, int(round(song_b * fps)) + lead_f)
        for F in range(a, b):
            m[F] = (src0 + (F - a)) if src0 is not None else int(round((offset + speed * ((F - lead_f) / fps)) * fps)) - corr
    for ph in (sy.get("pieces") or []) + (g.get("phrases") or []):
        if ph.get("offset") is not None and ph.get("song") and abs(float(ph["offset"]) - off) > 1e-9: lay(ph["song"][0], ph["song"][1], offset=float(ph["offset"]))
    e = J.get("edit") or {}
    base = e.get("base") or []
    for i, it in enumerate(base):
        if it.get("angle") == g["id"] and it.get("source_frame") is not None and it.get("song"):
            # while the next piece dissolves in, this one is still seen: its own frames run on under the dissolve
            # (a piece that already runs on past the start of the next one needs nothing added)
            tail = 0.0
            if i + 1 < len(base) and base[i + 1].get("angle") != g["id"] and base[i + 1].get("song"):
                tail = fade_seconds(base[i + 1]); tail = -tail / fps if tail < 0 else tail
                tail = max(0.0, tail - max(0.0, float(it["song"][1]) - float(base[i + 1]["song"][0])))
            lay(it["song"][0], it["song"][1] + tail, src0=int(it["source_frame"]))
    for it in e.get("overlay") or []:
        if it.get("angle") == g["id"] and it.get("source_frame") is not None and it.get("song"): lay(it["song"][0], it["song"][1], src0=int(it["source_frame"]))
    return [x if 0 <= x < src_frames else -1 for x in m]

def under_map(J, g, fps, N, lead_f, src_frames):
    """A dissolve between two places of the SAME angle cannot be made by the player from two tiles: it is laid into the tile.
    Returns (film frame -> source frame of the picture that leaves, -1 = none; windows [(first frame, frames)])."""
    u = [-1] * N; wins = []
    base = (J.get("edit") or {}).get("base") or []
    for i in range(1, len(base)):
        p, c = base[i - 1], base[i]
        if not (p.get("angle") == c.get("angle") == g["id"] and p.get("song") and c.get("song") and p.get("source_frame") is not None): continue
        fd = fade_seconds(c); fd = int(round(-fd)) if fd < 0 else int(round(fd * fps))
        if fd <= 0: continue
        a_prev = int(round(p["song"][0] * fps)) + lead_f; a = int(round(c["song"][0] * fps)) + lead_f
        first = max(0, a); n = 0
        for F in range(first, min(N, a + fd)):
            x = int(p["source_frame"]) + (F - a_prev)
            if 0 <= x < src_frames: u[F] = x; n += 1
        if n: wins.append((first, fd))
    return u, wins

def runs(m):
    out = []
    for x in m:
        if out and ((x < 0 and out[-1][0] < 0) or (x >= 0 and out[-1][0] >= 0 and out[-1][0] + out[-1][1] == x)): out[-1][1] += 1
        else: out.append([x, 1])
    return out

def main():
    a = sys.argv[1:]
    if len(a) < 2: print(__doc__); sys.exit(2)
    folder = a[1]
    tile_h = int(a[a.index("--tile") + 1]) if "--tile" in a else 720
    src_h = int(a[a.index("--src") + 1]) if "--src" in a else 1080
    lut = a[a.index("--lut") + 1] if "--lut" in a else os.path.join(os.path.dirname(os.path.abspath(__file__)), "slog3_sgamut3cine_to_rec709.cube")
    force = "--force" in a
    ff = ffmpeg_path()
    if not ff: print("ERROR ffmpeg is not installed (brew install ffmpeg)", flush=True); sys.exit(1)
    J = json.load(open(a[0]))
    fps_n, fps_d = int(J["fps"][0]), int(J["fps"][1])
    fps = fps_n / fps_d
    lead = max(0.0, float(J.get("lead_in") or (J.get("edit") or {}).get("lead_in") or 0))
    lead_f = int(round(lead * fps))
    N = max(1, int((J["song"]["duration"] + lead_f / fps - 1e-4) * fps + 1e-6) + 1)      # the same count as Project.frames in the app
    angles = J["angles"]
    n = len(angles)
    cols, rows = grid(n)
    tile_w, src_w = tile_h * 16 // 9, src_h * 16 // 9
    out = os.path.join(folder, "proxy"); src_dir = os.path.join(out, "src"); os.makedirs(src_dir, exist_ok=True)
    # the LUT is copied beside the proxies: no spaces or brackets from the app's own path inside a filter graph
    lut_local = os.path.join(out, "viewing.cube")
    if os.path.exists(lut): shutil.copyfile(lut, lut_local)
    enc = ["-c:v", "h264_videotoolbox", "-g", "1", "-b:v", "%dk" % (32000 * src_h // 1080), "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709"]
    files, counts, keys = [], [], []
    for i, g in enumerate(angles):
        transfer = (g.get("video") or {}).get("transfer") or ""
        key = hashlib.sha1(json.dumps([g["path"], transfer, src_h, "src1"]).encode()).hexdigest()[:12]
        f = os.path.join(src_dir, "%s.mp4" % g["id"]); kf = f + ".key"
        files.append(f); keys.append(key)
        if not force and os.path.exists(f) and os.path.exists(kf) and open(kf).read().split()[0] == key:
            counts.append(int(open(kf).read().split()[1])); say((i + 1) / (n + 1), "angle %d of %d ready" % (i + 1, n)); continue
        want = int((g.get("video") or {}).get("frames") or 0) or probe_frames(ff, g["path"])
        vf = []
        if transfer in ("slog3", "s-log3") and os.path.exists(lut_local):
            # S-Log3 code values are read over the full scale, as Sony's formula counts them
            vf += ["scale=%d:%d:flags=bicubic:in_color_matrix=bt709:in_range=pc" % (src_w, src_h), "format=gbrp10le", "lut3d=file='%s'" % esc(lut_local),
                   "scale=out_color_matrix=bt709:out_range=tv"]
        else:
            vf.append("scale=%d:%d:flags=bicubic:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2" % (src_w, src_h, src_w, src_h))
        vf.append("format=yuv420p")
        tmp = f + ".part.mp4"
        # every frame of the original once, in its order: nothing dropped or doubled
        cmd = [ff, "-y", "-v", "error", "-i", g["path"], "-an", "-vf", ",".join(vf), "-fps_mode", "passthrough"] + enc + ["-movflags", "+faststart", tmp]
        run(cmd, want, i / (n + 1), (i + 1) / (n + 1), "angle %d of %d: %s" % (i + 1, n, g.get("label") or g["id"]))
        got = probe_frames(ff, tmp)
        if want > 0 and got != want:
            print("ERROR %s: the proxy has %d frames, the original %d" % (g["id"], got, want), flush=True); sys.exit(1)
        os.replace(tmp, f); open(kf, "w").write("%s %d" % (key, got)); counts.append(got)
    if "--only-src" in a:
        say(1.0, "source proxies ready"); print("DONE " + src_dir, flush=True); return
    black = os.path.join(src_dir, "black_%d.mp4" % src_h)
    if not os.path.exists(black):
        subprocess.run([ff, "-y", "-v", "error", "-f", "lavfi", "-i", "color=black:s=%dx%d:r=%d/%d" % (src_w, src_h, fps_n, fps_d), "-frames:v", "250", "-pix_fmt", "yuv420p"] + enc + [black], check=True)
    maps = [frame_map(J, g, fps, N, lead_f, counts[i]) for i, g in enumerate(angles)]
    unders = [under_map(J, g, fps, N, lead_f, counts[i]) for i, g in enumerate(angles)]
    mkey = hashlib.sha1(json.dumps([keys, maps, unders, cols, rows, tile_h, 5]).encode()).hexdigest()[:12]
    mosaic = os.path.join(out, "mosaic.mp4"); mj = os.path.join(out, "mosaic.json")
    picture = {}          # film frames [from, to) in which each tile holds a picture: the player allows a cut only there
    for i, g in enumerate(angles):
        F = 0; rr = []
        for s0, c in runs(maps[i]):
            if s0 >= 0:
                if rr and rr[-1][1] == F: rr[-1][1] = F + c
                else: rr.append([F, F + c])
            F += c
        picture[g["id"]] = rr
    st = os.stat(a[0]); stamp = "%d-%d" % (int(st.st_mtime), st.st_size)      # which state of the angles file this was laid from
    done = False
    if not force and os.path.exists(mosaic) and os.path.exists(mj):
        try:
            old = json.load(open(mj)); done = old.get("key") == mkey
            if done and (old.get("stamp") != stamp or old.get("picture") != picture): old["stamp"] = stamp; old["picture"] = picture; json.dump(old, open(mj, "w"), indent=1)
        except Exception: done = False
    if not done:
        W, H = cols * tile_w, rows * tile_h
        cmd = [ff, "-y", "-v", "error"]
        q = lambda p: "'" + p.replace("'", "'\\''") + "'"
        for i, g in enumerate(angles):
            # the laying list of this tile: every run of frames is one entry; all frames are key frames, so the in and out are exact
            lst = os.path.join(out, "lay_%s.ffconcat" % g["id"])
            with open(lst, "w") as L:
                L.write("ffconcat version 1.0\n")
                for s0, c in runs(maps[i]):
                    while c > 0:
                        k = min(c, 250) if s0 < 0 else c
                        b = 0 if s0 < 0 else s0
                        L.write("file %s\ninpoint %.6f\noutpoint %.6f\n" % (q(black if s0 < 0 else files[i]), (b + 0.2) / fps, (b + k - 0.3) / fps))
                        c -= k
            cmd += ["-f", "concat", "-safe", "0", "-i", lst]
        def concat_list(name, m, src):
            with open(name, "w") as L:
                L.write("ffconcat version 1.0\n")
                for s0, c in runs(m):
                    while c > 0:
                        k = min(c, 250) if s0 < 0 else c
                        b = 0 if s0 < 0 else s0
                        L.write("file %s\ninpoint %.6f\noutpoint %.6f\n" % (q(black if s0 < 0 else src), (b + 0.2) / fps, (b + k - 0.3) / fps))
                        c -= k
        extra = {}
        for i, g in enumerate(angles):
            if unders[i][1]:
                lst = os.path.join(out, "lay_%s_under.ffconcat" % g["id"])
                concat_list(lst, unders[i][0], files[i])
                extra[i] = n + len(extra)
                cmd += ["-f", "concat", "-safe", "0", "-i", lst]
        # frames are counted, never timed: each tile is numbered 0, 1, 2 ... in the order it is laid
        parts = []
        for i in range(n):
            if i not in extra:
                parts.append("[%d:v]setpts=N/(%d/%d)/TB,scale=%d:%d:flags=bicubic[t%d]" % (i, fps_n, fps_d, tile_w, tile_h, i)); continue
            # the share of the picture that leaves, frame by frame: the same straight line the player draws between two angles
            K = "+".join("between(N,%d,%d)*(1-(N-%d+1)/%d)" % (a, a + L - 1, a, L + 1) for a, L in unders[i][1])
            en = "+".join("between(n,%d,%d)" % (a, a + L - 1) for a, L in unders[i][1])
            parts.append("[%d:v]setpts=N/(%d/%d)/TB,scale=%d:%d:flags=bicubic,format=yuv420p[m%d]" % (i, fps_n, fps_d, tile_w, tile_h, i))
            parts.append("[%d:v]setpts=N/(%d/%d)/TB,scale=%d:%d:flags=bicubic,format=yuv420p[u%d]" % (extra[i], fps_n, fps_d, tile_w, tile_h, i))
            parts.append("[m%d][u%d]blend=all_expr='A*(1-(%s))+B*(%s)':enable='%s'[t%d]" % (i, i, K, K, en, i))
        fc = ";".join(parts) + ";"
        if n == 1: fc += "[t0]copy[v]"
        else:
            layout = "|".join("%d_%d" % ((i % cols) * tile_w, (i // cols) * tile_h) for i in range(n))
            fc += "".join("[t%d]" % i for i in range(n)) + "xstack=inputs=%d:layout=%s:fill=black[v]" % (n, layout)
        hevc = W > 4096 or H > 2304
        mbit = int(24 * (W * H) / (1920 * 1080))
        menc = ["-c:v", "hevc_videotoolbox", "-tag:v", "hvc1"] if hevc else ["-c:v", "h264_videotoolbox"]
        tmp = mosaic + ".part.mp4"
        cmd += ["-filter_complex", fc, "-map", "[v]", "-r", "%d/%d" % (fps_n, fps_d), "-frames:v", str(N)] + menc + ["-g", "1", "-b:v", "%dM" % mbit, "-pix_fmt", "yuv420p",
                "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-movflags", "+faststart", tmp]
        run(cmd, N, n / (n + 1), 1.0, "all angles into one picture")
        got = probe_frames(ff, tmp)
        if got != N:
            print("ERROR the picture of all angles has %d frames, wanted %d" % (got, N), flush=True); sys.exit(1)
        os.replace(tmp, mosaic)
        json.dump({"key": mkey, "cols": cols, "rows": rows, "tile_w": tile_w, "tile_h": tile_h, "frames": N, "fps": [fps_n, fps_d], "lead_frames": lead_f, "stamp": stamp,
                   "angles": [g["id"] for g in angles], "codec": "hevc" if hevc else "h264", "picture": picture}, open(mj, "w"), indent=1)
    say(1.0, "ready")
    print("DONE " + mosaic, flush=True)

if __name__ == "__main__":
    main()
