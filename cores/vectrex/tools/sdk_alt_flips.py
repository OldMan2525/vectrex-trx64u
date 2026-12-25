#!/usr/bin/env python3
"""Makes a copy of a published TRX64 SDK package in which the video service flips an alternative picture that has frame buffers and frame registers of its own (Video::alt_flips).

  python3 cores/vectrex/tools/sdk_alt_flips.py <trx64-sdk-x.y.z.tar.gz> <out dir> [--sha256 <expected>]

Why: with smooth vectors the core draws a second picture (848 x 1080, buffers and FB2_LATEST / FRAME2_SEQ of its own). The SDK's Video::poll() does nothing while the alternative picture is shown
(its only user, the C128, has a capture without buffers there), so without this change the smooth picture would stand still. video.cc is one of the sources the package compiles with every app
(base/SIZED.txt), so no archive of the package changes and its VERSION stays true. The change is generic, names no core, and is the one the Vectrex has had since v0.2.0 (until host 0.3.3 in the
tree's coreapp/src/video.*). Every edit must match exactly once, else the script stops and writes nothing. The original package is not changed. When a later SDK has the change itself, the script says so."""
import argparse, gzip, hashlib, io, os, sys, tarfile

H_OLD = "    void alt_height(int sys);\n"
H_NEW = H_OLD + ("    // an alternative with frame buffers and frame registers of its own (its reg_seq is not the primary's) is flipped like the primary; one without (a capture, nbuf 0) or one that\n"
                 "    // shares the primary's registers (a single buffer) is not\n"
                 "    bool alt_flips() const { return pic_ && alt_ && d_.nbuf && d_.reg_seq != prim_.reg_seq; }\n")
C1_OLD = "    if (pic_) {                                    // the alternative has no buffers to flip\n"
C1_NEW = "    if (pic_ && !alt_flips()) {                    // the alternative has no buffers to flip (a capture, or one that shares the primary's registers)\n"
C2_OLD = "        alt_height(sys_);\n    } else {\n        d_ = prim_;\n"
C2_NEW = ("        alt_height(sys_);\n        if (alt_flips()) {\n"
          "            last_seq_ = (uint8_t)(io_->rd(d_.reg_seq) - 1);   // its own frame count: the next poll takes the frame it names\n"
          "        }\n    } else {\n        d_ = prim_;\n")
EDITS = {"base/inc/coreapp/src/video.h": [(H_OLD, H_NEW)], "base/src/coreapp/src/video.cc": [(C1_OLD, C1_NEW), (C2_OLD, C2_NEW)]}


def stop(m):
    sys.exit("sdk_alt_flips: " + m)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tgz"); ap.add_argument("out"); ap.add_argument("--sha256")
    a = ap.parse_args()
    raw = open(a.tgz, "rb").read()
    sha = hashlib.sha256(raw).hexdigest()
    if a.sha256 and sha != a.sha256:
        stop("%s has sha256 %s, not %s" % (a.tgz, sha, a.sha256))
    dst = os.path.join(a.out, os.path.basename(a.tgz))
    if os.path.exists(dst) and os.path.samefile(a.tgz, dst):
        stop("the out dir holds the original package: give another one")
    src = tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz")
    buf, done, sized = io.BytesIO(), {}, ""
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as out:
        for m in src:
            data = src.extractfile(m).read() if m.isreg() else None
            rel = m.name.split("/", 1)[1] if "/" in m.name else ""
            if rel == "base/SIZED.txt":
                sized = data.decode()
            if rel in EDITS:
                t = data.decode("utf-8")
                if "alt_flips" in t:
                    stop("this package has alt_flips already: link the app from the original")
                for old, new in EDITS[rel]:
                    if t.count(old) != 1:
                        stop("%s: anchor matched %d times (want 1): %r" % (rel, t.count(old), old[:70]))
                    t = t.replace(old, new)
                data = t.encode("utf-8"); m.size = len(data); done[rel] = True
            out.addfile(m, io.BytesIO(data) if data is not None else None)
    if set(done) != set(EDITS):
        stop("not in the package: %s" % sorted(set(EDITS) - set(done)))
    if "src/coreapp/src/video.cc" not in sized.split():
        stop("video.cc is not in base/SIZED.txt: this package takes it from an archive, the edit would have no effect")
    os.makedirs(a.out, exist_ok=True)
    with open(dst, "wb") as f, gzip.GzipFile(filename="", mode="wb", fileobj=f, mtime=0) as z:
        z.write(buf.getvalue())
    print("sdk_alt_flips: %s (from sha256 %s)" % (dst, sha[:16]))


if __name__ == "__main__":
    main()
