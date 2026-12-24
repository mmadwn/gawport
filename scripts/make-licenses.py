"""make-licenses.py <checkouts> <out.txt>: the licenses of everything built into the app."""
import pathlib, sys

checkouts, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
texts = {}
for package in sorted(p for p in checkouts.iterdir() if p.is_dir()):
    files = [f for f in sorted(package.iterdir()) if f.name.upper().startswith(("LICENSE", "NOTICE"))]
    if not any(f.name.upper().startswith("LICENSE") for f in files):
        sys.exit(f"{package.name} has no license file")
    for f in files:
        texts.setdefault(f.read_text(errors="replace").strip(), []).append(package.name)
texts.setdefault(pathlib.Path("LICENSE").read_text().strip(), []).insert(0, "Gawport")

parts = ["Gawport runs Google's Android Emulator, which is downloaded from Google and not part of this app.\n"
         "emulator_controller.proto: Copyright The Android Open Source Project, Apache License 2.0."]
for text, names in sorted(texts.items(), key=lambda t: (t[1][0] != "Gawport", t[1])):
    title = ", ".join(names)
    parts.append(f"{title}\n{'─' * min(len(title), 60)}\n\n{text}")
out.write_text("\n\n\n".join(parts) + "\n")
