"""Tests for render_component.py (image pinning): python3 -m unittest discover -s scripts -p 'test_*.py'"""

import unittest

import render_component as r

D = "sha256:" + "a" * 64


def pod(*images):
    return {"kind": "Deployment", "metadata": {"name": "d"}, "spec": {"template": {"spec": {"initContainers": [{"image": images[0]}], "containers": [{"image": i} for i in images[1:]]}}}}


class Images(unittest.TestCase):
    def test_split(self):
        self.assertEqual(r.split_image(f"ghcr.io/a/b:v1@{D}"), ("ghcr.io/a/b", "v1", D))
        self.assertEqual(r.split_image("localhost:5000/a/b"), ("localhost:5000/a/b", None, None))
        self.assertEqual(r.split_image(f"a/b@{D}"), ("a/b", None, D))

    def test_container_images_at_any_depth(self):
        got = [i for i, _ in r.container_images([pod("x/init:1", "x/a:1", "x/b:2"), {"kind": "ConfigMap", "data": {"image": "x/c:3"}}])]
        self.assertEqual(sorted(got), ["x/a:1", "x/b:2", "x/init:1"])

    def test_behind(self):
        for pinned, asked, want in [
            ("8.6.5-alpine", "8.6.4-alpine", False),
            ("8.6.3-alpine", "8.6.4-alpine", True),
            ("v1.20.0", "v1.20.0", False),
            ("v1.21.0", "v1.20.0", False),
            ("v1.19.9", "v1.20.0", True),
            ("8.6.4", "8.6.4-alpine", True),
            ("3.10", "3.10.1", True),
            ("3.10.0", "3.10", False),
        ]:
            self.assertEqual(r.behind(pinned, asked), want, (pinned, asked))

    def test_check_versions(self):
        images = [{"name": "x/a", "version": "v1.20.0", "digest": D}]
        r.check_versions([pod("x/init:1", "x/a:v1.20.0")], images, "c")
        r.check_versions([pod("x/init:1", "x/a:v1.19.0")], images, "c")
        with self.assertRaises(SystemExit):
            r.check_versions([pod("x/init:1", "x/a:v1.21.0")], images, "c")

    def test_check_pinned(self):
        r.check_pinned([pod(f"x/init:1@{D}", f"x/a@{D}")], "c")
        with self.assertRaises(SystemExit):
            r.check_pinned([pod(f"x/init:1@{D}", "x/a:v1")], "c")



class RevisionHistory(unittest.TestCase):
    def test_limit(self):
        docs = [
            {"kind": "Deployment", "spec": {}},
            {"kind": "Deployment", "spec": {"revisionHistoryLimit": 10}},
            {"kind": "Deployment", "spec": {"revisionHistoryLimit": 1}},
            {"kind": "StatefulSet", "spec": {}},
        ]
        out = r.limit_revision_history(docs)
        self.assertEqual([d["spec"].get("revisionHistoryLimit") for d in out], [2, 2, 1, None])

if __name__ == "__main__":
    unittest.main()
