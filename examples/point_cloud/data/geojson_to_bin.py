import json, struct, sys
src, dst = sys.argv[1], sys.argv[2]
d = json.load(open(src))
lines = []
for f in d["features"]:
    g = f["geometry"]
    parts = [g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]
    for p in parts:
        if len(p) >= 2: lines.append(p)
out = bytearray(struct.pack("<I", len(lines)))
total = 0
for p in lines:
    out += struct.pack("<I", len(p))
    for lon, lat in p:
        out += struct.pack("<ff", lon, lat)
    total += len(p)
open(dst, "wb").write(out)
print(len(lines), "polylines", total, "vertices", len(out), "bytes")
