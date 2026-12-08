"""Identify the source files used to assemble a Proofly app."""
import hashlib
import os
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def files_in(directory):
    for path in directory.rglob("*"):
        if path.name == ".DS_Store" or "__pycache__" in path.parts:
            continue
        if path.is_symlink():
            raise ValueError(f"Build input must be in the checkout: {path}")
        if path.is_file():
            yield path


def build_inputs():
    paths = [ROOT / name for name in (
        "Package.swift", "LICENSE", "Designs/Proofly-AppIcon.png", "Designs/Proofly-MenuBarTemplate.png",
        "Scripts/build-icons.sh", "Scripts/build-app.sh", "Scripts/build_inputs.py")]
    if (ROOT / "Package.resolved").exists():
        paths.append(ROOT / "Package.resolved")
    return paths + list(files_in(ROOT / "Sources/Proofly")) + list(files_in(ROOT / "ThirdParty"))


def inputs_hash(paths):
    digest = hashlib.sha256()
    for path in sorted(set(paths)):
        if path.is_symlink():
            raise ValueError(f"Build input must be in the checkout: {path}")
        digest.update(os.fsencode(path.relative_to(ROOT)) + b"\0" + sha256(path).encode("ascii") + b"\0")
    return digest.hexdigest()


if __name__ == "__main__":
    print(inputs_hash(build_inputs()))
