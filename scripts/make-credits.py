"""make-credits.py <checkouts> <out.html>: the licenses of everything built into the app."""
import html, pathlib, sys

checkouts, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
texts = {}
for package in sorted(p for p in checkouts.iterdir() if p.is_dir()):
    files = [f for f in sorted(package.iterdir()) if f.name.upper().startswith(("LICENSE", "NOTICE"))]
    if not any(f.name.upper().startswith("LICENSE") for f in files):
        sys.exit(f"{package.name} has no license file")
    for f in files:
        texts.setdefault(f.read_text(errors="replace").strip(), []).append(package.name)
texts.setdefault(pathlib.Path("LICENSE").read_text().strip(), []).insert(0, "Gawport")

parts = ["<p>Gawport runs Google's Android Emulator, which is downloaded from Google and not part of this app. "
         "emulator_controller.proto: Copyright The Android Open Source Project, Apache License 2.0.</p>"]
for text, names in sorted(texts.items(), key=lambda t: (t[1][0] != "Gawport", t[1])):
    parts.append(f"<h4>{html.escape(', '.join(names))}</h4><pre>{html.escape(text)}</pre>")
out.write_text("<!doctype html><meta charset=utf-8><style>body{font:11px -apple-system}pre{font:10px ui-monospace;"
               "white-space:pre-wrap}@media(prefers-color-scheme:dark){body{color:#ddd}}</style>" + "".join(parts))
