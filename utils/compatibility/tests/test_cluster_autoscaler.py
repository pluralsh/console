import importlib.util
import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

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


if __name__ == "__main__":
    unittest.main()
