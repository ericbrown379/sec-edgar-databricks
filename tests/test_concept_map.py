"""Guards on the XBRL concept map both notebooks read. Pure Python, no Spark."""

import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from concept_map import CONCEPTS


def test_every_row_has_six_fields():
    assert all(len(row) == 6 for row in CONCEPTS)


def test_kinds_units_and_taxonomies_are_known():
    for metric, taxonomy, concept, priority, kind, unit in CONCEPTS:
        assert kind in {"flow", "instant"}, metric
        assert unit in {"USD", "shares"}, metric
        assert taxonomy in {"us-gaap", "dei"}, metric
        assert isinstance(priority, int) and priority >= 1, metric


def test_priorities_are_unique_and_start_at_one_per_metric():
    by_metric: dict[str, list[int]] = {}
    for metric, _, _, priority, _, _ in CONCEPTS:
        by_metric.setdefault(metric, []).append(priority)
    for metric, priorities in by_metric.items():
        assert sorted(priorities) == list(range(1, len(priorities) + 1)), metric


def test_a_concept_feeds_one_metric_only():
    counts = Counter((taxonomy, concept) for _, taxonomy, concept, *_ in CONCEPTS)
    assert [key for key, n in counts.items() if n > 1] == []


def test_one_kind_per_metric():
    kinds: dict[str, set[str]] = {}
    for metric, _, _, _, kind, _ in CONCEPTS:
        kinds.setdefault(metric, set()).add(kind)
    assert {m: k for m, k in kinds.items() if len(k) > 1} == {}
