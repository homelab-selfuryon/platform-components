#!/usr/bin/env python3
"""Fills in the image lists of the policy platform-images after `cue cmd render`.

Usage: platform_images.py out/<cluster>

Reads every component's meta.json (.work/<set>/<name>/), its render (<set>/components/<name>/
manifests.yaml, and .approx/<set>/<name>.yaml for helmrelease components) and the cluster's Talos
images (.work/system-images.json), and replaces the two placeholders in the kyverno-policies render
(policies/platform-images.cue explains the lists):

  exact         images of components outside `system` (render and declared images), Talos' images
  repositories  repositories of the `system` components' images, runtimeRepositories of all
"""
import json
import pathlib
import sys

import yaml

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from render_component import _Loader, container_images, split_image, write  # noqa: E402

EXACT = "@@PLATFORM_IMAGES_EXACT@@"
REPOSITORIES = "@@PLATFORM_IMAGES_REPOSITORIES@@"


def load(path):
    if not path.exists():
        return []
    return [d for d in yaml.load_all(path.read_text(), Loader=_Loader) if d]


def collect(base):
    exact, repos = set(json.loads((base / ".work" / "system-images.json").read_text())), set()
    for meta_file in sorted((base / ".work").glob("*/*/meta.json")):
        meta = json.loads(meta_file.read_text())
        name, s = meta["name"], meta["set"]
        docs = load(base / s / "components" / name / "manifests.yaml") + load(base / ".approx" / s / f"{name}.yaml")
        images = {ref for ref, _ in container_images(docs)}
        images |= {f"{i['name']}:{i['version']}@{i['digest']}" for i in meta.get("images", [])}
        unpinned = sorted(i for i in images if split_image(i)[2] is None)
        if unpinned:
            sys.exit(f"{name}: images without a digest: {', '.join(unpinned)}")
        if s == "system":
            repos |= {split_image(i)[0] for i in images}
        else:
            exact |= images
        repos |= set(meta.get("runtimeRepositories", []))
    return sorted(exact), sorted(repos)


def fill(node, values):
    if isinstance(node, dict):
        return {k: fill(v, values) for k, v in node.items()}
    if isinstance(node, list):
        return [fill(v, values) for v in node]
    if isinstance(node, str):
        for k, v in values.items():
            node = node.replace(k, v)
    return node


def main():
    base = pathlib.Path(sys.argv[1])
    exact, repos = collect(base)
    target = base / "policy" / "components" / "kyverno-policies" / "manifests.yaml"
    text = target.read_text()
    if EXACT not in text or REPOSITORIES not in text:
        sys.exit(f"{target}: no platform-images placeholders")
    values = {EXACT: json.dumps(exact, separators=(",", ":")), REPOSITORIES: json.dumps(repos, separators=(",", ":"))}
    write(target, fill(load(target), values))
    print(f"platform-images: {len(exact)} images, {len(repos)} repositories")


if __name__ == "__main__":
    main()
