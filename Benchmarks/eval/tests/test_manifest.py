import json

import pytest

from lamobench.manifest import (
    build_manifest,
    sha256_file,
    sha256_text,
    snapshot_revision,
    verify_model_revision,
    write_manifest,
)


def test_sha256_text_known_value():
    assert (
        sha256_text("abc")
        == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    )


def test_build_manifest_records_model_files(tmp_path):
    model_dir = tmp_path / "model"
    model_dir.mkdir()
    (model_dir / "config.json").write_text("{}", encoding="utf-8")
    (model_dir / "model.safetensors").write_bytes(b"weights")
    (model_dir / "notes.txt").write_text("ignored", encoding="utf-8")

    manifest = build_manifest(
        model="lfm3-1.7b",
        quant="int4",
        repo_id="LiquidAI/LFM3-1.7B-MLX-4bit",
        revision="abc123",
        model_dir=model_dir,
        generation_config={"temperature": 0.0, "top_k": 1},
        seed=2027,
        dataset="gsm8k",
    )
    names = [entry["name"] for entry in manifest["model_files"]]
    assert names == ["config.json", "model.safetensors"]
    assert manifest["revision"] == "abc123"
    assert manifest["seed"] == 2027
    assert manifest["environment"]["python"]
    assert manifest["model_files"][1]["sha256"] == sha256_file(
        model_dir / "model.safetensors"
    )

    path = tmp_path / "run_manifest.json"
    write_manifest(path, manifest)
    loaded = json.loads(path.read_text(encoding="utf-8"))
    assert loaded["repo_id"] == "LiquidAI/LFM3-1.7B-MLX-4bit"


def test_revision_mismatch_is_an_error(tmp_path):
    pinned = "a" * 40
    other = "b" * 40
    snapshot = tmp_path / other
    snapshot.mkdir()
    assert snapshot_revision(snapshot) == other
    with pytest.raises(RuntimeError, match="differs from pinned revision"):
        verify_model_revision(snapshot, pinned)
    assert verify_model_revision(snapshot, pinned, allow_mismatch=True) == other
    local = tmp_path / "local-checkpoint"
    local.mkdir()
    assert snapshot_revision(local) is None
    verify_model_revision(local, pinned)
