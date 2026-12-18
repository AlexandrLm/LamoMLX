"""Run manifest: everything needed to reproduce or compare a run."""

from __future__ import annotations

import hashlib
import json
import os
import platform
import subprocess
import sys
from datetime import datetime, timezone
from importlib import metadata
from pathlib import Path
from typing import Any

from . import MANIFEST_VERSION, PROTOCOL_VERSION, SCORER_VERSION


def sha256_file(path: str | os.PathLike) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def package_version(name: str) -> str | None:
    try:
        return metadata.version(name)
    except metadata.PackageNotFoundError:
        return None


def git_commit(repo_root: str | os.PathLike) -> str | None:
    try:
        result = subprocess.run(
            ["git", "rev-parse", "HEAD"],
            cwd=str(repo_root),
            capture_output=True,
            text=True,
            check=True,
        )
        return result.stdout.strip() or None
    except (OSError, subprocess.CalledProcessError):
        return None


def find_cached_model_dir(
    repo_id: str, revision: str | None = None
) -> Path | None:
    """Locate a downloaded Hugging Face snapshot for sha256 in the manifest."""
    cache = Path.home() / ".cache" / "huggingface" / "hub"
    repo_dir = cache / ("models--" + repo_id.replace("/", "--"))
    snapshots = repo_dir / "snapshots"
    if not snapshots.is_dir():
        return None
    if revision:
        candidate = snapshots / revision
        if candidate.is_dir():
            return candidate
    ref = repo_dir / "refs" / "main"
    if ref.exists():
        commit = ref.read_text(encoding="utf-8").strip()
        candidate = snapshots / commit
        if candidate.is_dir():
            return candidate
    commits = sorted(p for p in snapshots.iterdir() if p.is_dir())
    return commits[-1] if commits else None


def snapshot_revision(model_dir: str | os.PathLike | None) -> str | None:
    """HF cache snapshots are named by the 40-char commit hash."""
    if not model_dir:
        return None
    name = Path(model_dir).name
    if len(name) == 40 and all(c in "0123456789abcdef" for c in name):
        return name
    return None


def verify_model_revision(
    model_dir: str | os.PathLike | None,
    expected_revision: str | None,
    *,
    allow_mismatch: bool = False,
) -> str | None:
    """Fail when a cached snapshot differs from the pinned revision.

    A local directory whose name is not a commit hash cannot be checked here.
    `allow_mismatch` is the explicit escape hatch for old cached snapshots.
    """
    actual = snapshot_revision(model_dir)
    if (
        actual
        and expected_revision
        and actual != expected_revision
        and not allow_mismatch
    ):
        raise RuntimeError(
            f"model snapshot {actual} differs from pinned revision "
            f"{expected_revision}; download the pinned revision or pass "
            "--allow-revision-mismatch"
        )
    return actual


def resolve_model_dir(
    repo_id: str,
    preferred_revision: str | None,
    model_dir: str | os.PathLike | None = None,
    *,
    allow_revision_mismatch: bool = False,
) -> Path | None:
    """Pick a local checkpoint directory and enforce the pinned revision."""
    resolved = (
        Path(model_dir)
        if model_dir
        else find_cached_model_dir(repo_id, preferred_revision)
    )
    if resolved is not None:
        verify_model_revision(
            resolved,
            preferred_revision,
            allow_mismatch=allow_revision_mismatch,
        )
    return resolved


def offline_mode() -> bool:
    return os.environ.get("HF_HUB_OFFLINE", "").strip().lower() in (
        "1",
        "true",
        "yes",
    )


def model_files(model_dir: str | os.PathLike) -> list[dict[str, Any]]:
    """Weight and config files with their sha256, sorted by name."""
    root = Path(model_dir)
    if not root.is_dir():
        return []
    files: list[dict[str, Any]] = []
    for path in sorted(root.iterdir()):
        if not path.is_file():
            continue
        if path.suffix not in (".safetensors", ".json", ".jinja", ".model"):
            continue
        files.append(
            {
                "name": path.name,
                "bytes": path.stat().st_size,
                "sha256": sha256_file(path),
            }
        )
    return files


def build_manifest(
    *,
    model: str,
    quant: str,
    repo_id: str,
    revision: str,
    model_dir: str | os.PathLike | None,
    generation_config: dict[str, Any],
    seed: int,
    dataset: str,
    subset_sha256: str | None = None,
    repo_root: str | os.PathLike | None = None,
    extra: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Collect environment, model and generation metadata for one run."""
    manifest: dict[str, Any] = {
        "manifest_version": MANIFEST_VERSION,
        "protocol_version": PROTOCOL_VERSION,
        "scorer_version": SCORER_VERSION,
        "created_at": datetime.now(timezone.utc).isoformat(),
        "model": model,
        "quant": quant,
        "repo_id": repo_id,
        "revision": revision,
        "model_dir": str(model_dir) if model_dir else None,
        "model_snapshot_revision": snapshot_revision(model_dir),
        "model_files": model_files(model_dir) if model_dir else [],
        "dataset": dataset,
        "subset_sha256": subset_sha256,
        "seed": seed,
        "generation_config": generation_config,
        "environment": {
            "python": sys.version.split()[0],
            "platform": platform.platform(),
            "machine": platform.machine(),
            "macos": platform.mac_ver()[0] or None,
            "chip": _chip_name(),
            "ram_bytes": _ram_bytes(),
            "mlx": package_version("mlx"),
            "mlx_lm": package_version("mlx-lm"),
            "transformers": package_version("transformers"),
            "datasets": package_version("datasets"),
            "numpy": package_version("numpy"),
            "scipy": package_version("scipy"),
        },
        "git_commit": git_commit(repo_root) if repo_root else None,
    }
    if extra:
        manifest.update(extra)
    return manifest


def write_manifest(path: str | os.PathLike, manifest: dict[str, Any]) -> None:
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )


def _chip_name() -> str | None:
    if sys.platform != "darwin":
        return None
    try:
        result = subprocess.run(
            ["sysctl", "-n", "machdep.cpu.brand_string"],
            capture_output=True,
            text=True,
            check=True,
        )
        return result.stdout.strip() or None
    except (OSError, subprocess.CalledProcessError):
        return None


def _ram_bytes() -> int | None:
    try:
        return int(subprocess.run(
            ["sysctl", "-n", "hw.memsize"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip())
    except (OSError, ValueError, subprocess.CalledProcessError):
        return None
