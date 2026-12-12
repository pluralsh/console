import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import yaml

UTILS_DIR = Path(__file__).parents[1]
sys.path.insert(0, str(UTILS_DIR))
SCRAPER_PATH = UTILS_DIR / "scrapers" / "cluster-autoscaler.py"
spec = importlib.util.spec_from_file_location("cluster_autoscaler", SCRAPER_PATH)
scraper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scraper)


def release(tag, **kw):
    return {"tag_name": tag, **kw}


class ClusterAutoscalerReleaseTests(unittest.TestCase):
    def test_latest_patch_per_minor_ignores_other_components(self):
        payload = json.dumps([
            release("cluster-autoscaler-1.36.0"),
            release("cluster-autoscaler-1.36.2"),
            release("cluster-autoscaler-1.36.1"),
            release("cluster-autoscaler-1.37.0-beta.1", prerelease=True),
            release("vertical-pod-autoscaler-1.9.0"),
            release("cluster-autoscaler-chart-9.5.0"),
        ]).encode()
        with patch.object(scraper, "fetch_page", side_effect=[payload, None]):
            self.assertEqual(
                scraper.get_release_versions(pages=2), {"1.36": "1.36.2"}
            )

    def test_release_only_rows_cover_minors_without_chart(self):
        charts = {"1.35.0": {"chart_version": "9.59.0", "url": ""},
                  "1.37.0": {"chart_version": "9.61.0", "url": ""}}
        rows = scraper.extract_release_only_rows(
            {"1.35": "1.35.3", "1.36": "1.36.2", "1.37": "1.37.0"}, charts
        )
        self.assertEqual([r["version"] for r in rows], ["1.36.2"])
        self.assertEqual(rows[0]["kube"], ["1.36"])
        self.assertNotIn("chart_version", rows[0])
        self.assertEqual(
            rows[0]["images"],
            ["registry.k8s.io/autoscaling/cluster-autoscaler:v1.36.2"],
        )


class ClusterAutoscalerWriterTests(unittest.TestCase):
    def test_release_only_rows_keep_their_images_when_saved(self):
        from collections import OrderedDict

        import utils

        charts = {"1.35.0": {"chart_version": "9.59.0", "url": ""}}
        rows = scraper.extract_release_only_rows({"1.36": "1.36.2"}, charts)
        rows.append(OrderedDict([
            ("version", "1.35.0"), ("kube", ["1.35"]), ("requirements", []), ("incompatibilities", []),
            ("chart_version", "9.59.0"), ("images", ["registry.k8s.io/autoscaling/cluster-autoscaler:v1.35.0"]),
        ]))

        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "cluster-autoscaler.yaml"
            path.write_text(yaml.safe_dump({"icon": "x", "versions": []}))

            with patch.object(utils, "summarization_enabled", return_value=False):
                utils.update_compatibility_info(str(path), rows)

            saved = {v["version"]: v for v in yaml.safe_load(path.read_text())["versions"]}

        assert saved["1.36.2"]["images"] == ["registry.k8s.io/autoscaling/cluster-autoscaler:v1.36.2"]
        assert "chart_version" not in saved["1.36.2"]
        assert saved["1.35.0"]["chart_version"] == "9.59.0"
        assert saved["1.35.0"]["images"] == ["registry.k8s.io/autoscaling/cluster-autoscaler:v1.35.0"]


if __name__ == "__main__":
    unittest.main()
