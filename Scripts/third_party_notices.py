#!/usr/bin/env python3
"""Collects the licenses of everything compiled into the app into
`LamoMLX/Resources/ThirdPartyNotices.json`, shown in Settings → About.

Run after changing a package:

    python3 Scripts/third_party_notices.py <path to SourcePackages/checkouts>

Without an argument the newest checkout in Xcode's DerivedData is used. Fails
when Package.resolved has a package this file does not know about.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RESOLVED = ROOT / "LamoMLX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
OUTPUT = ROOT / "LamoMLX/Resources/ThirdPartyNotices.json"

# Package identity -> (checkout folder, license name, extra files with the
# licenses of code vendored inside the package).
PACKAGES = {
    "eventsource": ("EventSource", "MIT", []),
    "fluidaudio": ("FluidAudio", "Apache 2.0", ["ThirdPartyLicenses/**/*"]),
    "grdb.swift": ("GRDB.swift", "MIT", []),
    "mlx-swift": (
        "mlx-swift", "MIT",
        ["ACKNOWLEDGMENTS.md", "Source/Cmlx/mlx-c/LICENSE", "Source/Cmlx/mlx/LICENSE",
         "Source/Cmlx/fmt/LICENSE", "Source/Cmlx/json/LICENSE.MIT",
         "Source/Cmlx/metal-cpp/LICENSE.txt"]),
    "mlx-swift-lm": (
        "mlx-swift-lm", "MIT",
        ["ACKNOWLEDGMENTS.md", "Libraries/MLXVLM/NOTICE_MLXVLM.md",
         "Libraries/MLXCXGrammar/xgrammar/LICENSE"]),
    "swift-asn1": ("swift-asn1", "Apache 2.0", ["NOTICE.txt"]),
    "swift-collections": ("swift-collections", "Apache 2.0", []),
    "swift-crypto": ("swift-crypto", "Apache 2.0", ["NOTICE.txt"]),
    "swift-huggingface": ("swift-huggingface", "Apache 2.0", []),
    "swift-jinja": ("swift-jinja", "Apache 2.0", []),
    "swift-numerics": ("swift-numerics", "Apache 2.0", []),
    "swift-transformers": ("swift-transformers", "Apache 2.0", []),
    "yyjson": ("yyjson", "MIT", []),
}
# Used while compiling only.
BUILD_ONLY = {"swift-syntax"}


def checkouts() -> pathlib.Path:
    if len(sys.argv) > 1:
        return pathlib.Path(sys.argv[1])
    found = sorted(
        pathlib.Path.home().glob(
            "Library/Developer/Xcode/DerivedData/LamoMLX-*/SourcePackages/checkouts"),
        key=lambda path: path.stat().st_mtime)
    if not found:
        sys.exit("No package checkouts found: build the app once or pass the folder.")
    return found[-1]


def text_of(path: pathlib.Path) -> str:
    text = path.read_text(encoding="utf-8", errors="replace")
    return re.sub(r"[ \t]+\n", "\n", text).strip()


def main() -> None:
    base = checkouts()
    pins = json.loads(RESOLVED.read_text())["pins"]
    unknown = {pin["identity"] for pin in pins} - PACKAGES.keys() - BUILD_ONLY
    if unknown:
        sys.exit(f"Add these packages to the script: {', '.join(sorted(unknown))}")

    notices = []
    for pin in sorted(pins, key=lambda pin: pin["identity"]):
        if pin["identity"] in BUILD_ONLY:
            continue
        folder, license_name, extra = PACKAGES[pin["identity"]]
        package = base / folder
        main_license = next(
            path for path in sorted(package.iterdir())
            if re.fullmatch(r"licen[sc]e(\.\w+)?", path.name, re.IGNORECASE))
        parts = [text_of(main_license)]
        for pattern in extra:
            files = [path for path in sorted(package.glob(pattern)) if path.is_file()]
            if not files:
                sys.exit(f"{folder}: nothing matches {pattern}")
            parts += [f"— {path.relative_to(package)} —\n\n{text_of(path)}" for path in files]
        notices.append({
            "name": folder,
            "version": pin["state"].get("version") or pin["state"]["revision"][:7],
            "license": license_name,
            "url": pin["location"].removesuffix(".git"),
            "text": "\n\n\n".join(parts),
        })
    OUTPUT.write_text(json.dumps(notices, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"{len(notices)} packages, {OUTPUT.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
