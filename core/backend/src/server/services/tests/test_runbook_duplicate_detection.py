"""Unit tests for scalable runbook duplicate detection (zero LLM / DB required)."""

import asyncio
from datetime import datetime, timezone
from types import SimpleNamespace
from unittest.mock import AsyncMock
import unittest

from src.server.services.runbook_generation import (
    DEFAULT_CANDIDATE_LIMIT,
    MAX_PREFILTER_KEYWORDS,
    compute_runbook_similarity,
    extract_search_keywords,
    find_similar_runbooks,
    serialize_suggested_match_refs,
)


def _make_runbook(
    runbook_id: int,
    title: str,
    content: str,
    *,
    is_draft: bool = False,
    source_type: str = "file",
):
    return SimpleNamespace(
        id=runbook_id,
        title=title,
        content=content,
        content_size_bytes=len(content.encode("utf-8")),
        source_type=source_type,
        is_draft=is_draft,
        updated_at=datetime(2026, 1, 15, tzinfo=timezone.utc),
    )


class TestRunbookDuplicateDetection(unittest.TestCase):
    def test_extract_search_keywords_prioritizes_title_and_caps_count(self):
        keywords = extract_search_keywords(
            "Kafka Booking DLQ Spike - Response Runbook",
            "Inspect booking-consumer partitions, schema registry mismatches, "
            "postgresql deadlocks, redis eviction policies, and prometheus alerts.",
        )
        self.assertLessEqual(len(keywords), MAX_PREFILTER_KEYWORDS)
        # Boilerplate words like 'response' and 'runbook' must be stripped
        self.assertNotIn("response", keywords)
        self.assertNotIn("runbook", keywords)
        # Distinctive title keywords come first
        self.assertIn("kafka", keywords)
        self.assertIn("booking", keywords)
        self.assertIn("dlq", keywords)

    def test_compute_similarity_exact_title_match(self):
        score, reasons = compute_runbook_similarity(
            "PostgreSQL Connection Pool Exhaustion",
            "Steps for postgres pool.",
            "  postgresql connection pool exhaustion ",
            "Different body content.",
        )
        self.assertEqual(score, 0.98)
        self.assertEqual(reasons, ["Exact title match"])

    def test_compute_similarity_detects_related_draft_and_ignores_unrelated(self):
        high_score, reasons = compute_runbook_similarity(
            "Redis Cache Eviction Mitigation",
            "Inspect INFO memory and maxmemory-policy on session-cache cluster with redis-cli --bigkeys.",
            "Redis Cache Eviction Surge - Response Runbook",
            "Check redis_evicted_keys_total, INFO memory, maxmemory-policy, and redis-cli --bigkeys on session-cache.",
        )
        self.assertGreaterEqual(high_score, 0.65)
        self.assertTrue(len(reasons) > 0)

        low_score, _ = compute_runbook_similarity(
            "TLS Certificate Expiry Rotation",
            "Renew X.509 certificates on ingress load balancer via cert-manager.",
            "Redis Cache Eviction Surge - Response Runbook",
            "Check redis_evicted_keys_total and maxmemory-policy on session-cache.",
        )
        self.assertLess(low_score, 0.2)

    def test_compute_similarity_handles_empty_input(self):
        score, reasons = compute_runbook_similarity("", "", "Any Title", "Any Content")
        self.assertEqual(score, 0.0)
        self.assertEqual(reasons, [])

    def test_serialize_suggested_match_refs_caps_entries(self):
        matches = [
            {
                "id": str(i),
                "similarity_score": 0.9 - i * 0.05,
                "matched_reasons": [f"reason-{i}"],
                "is_draft": i % 2 == 0,
                "content": "large markdown body that should not be duplicated in jsonb",
            }
            for i in range(5)
        ]
        refs = serialize_suggested_match_refs(matches, max_refs=3)
        self.assertEqual(len(refs), 3)
        self.assertNotIn("content", refs[0])
        self.assertEqual(refs[0]["id"], "0")
        self.assertTrue(refs[0]["is_draft"])

    def test_find_similar_runbooks_short_circuits_on_empty_query(self):
        session = AsyncMock()
        result = asyncio.run(
            find_similar_runbooks(session, title="   ", content="the and or runbook alert")
        )
        self.assertEqual(result, [])
        session.scalars.assert_not_called()

    def test_find_similar_runbooks_applies_sql_prefilter_and_limit(self):
        captured_stmt = {}

        async def fake_scalars(stmt):
            captured_stmt["stmt"] = stmt
            return [
                _make_runbook(
                    1,
                    "DLQ Alert Triage Runbook",
                    "Investigate dead-letter queue spikes on Kafka booking topics and consumer lag.",
                    is_draft=False,
                ),
                _make_runbook(
                    2,
                    "Kafka Booking DLQ Spike - Response Runbook",
                    "Dead-letter queue messages on booking-events-dlq exceeded threshold.",
                    is_draft=True,
                    source_type="ai_generated",
                ),
                _make_runbook(
                    3,
                    "Unrelated DNS Flush Procedure",
                    "Restart CoreDNS pods when NXDOMAIN spikes.",
                    is_draft=False,
                ),
            ]

        session = AsyncMock()
        session.scalars.side_effect = fake_scalars

        matches = asyncio.run(
            find_similar_runbooks(
                session,
                title="Kafka Booking DLQ Spike Triage",
                content="Dead-letter queue messages on booking-events-dlq and consumer lag.",
                threshold=0.35,
                exclude_runbook_id=99,
                include_drafts=True,
                candidate_limit=25,
            )
        )

        # Verify SQL statement uses WHERE pre-filtering and bounded LIMIT (no full-table scan)
        compiled_sql = str(captured_stmt["stmt"].compile())
        self.assertIn("WHERE", compiled_sql)
        self.assertIn("LIMIT", compiled_sql)
        self.assertIn("ILIKE", compiled_sql.upper())
        self.assertEqual(captured_stmt["stmt"]._limit_clause.value, 25)

        # Verify both published and draft matches returned, sorted by score, unrelated excluded
        self.assertEqual(len(matches), 2)
        self.assertEqual({m["id"] for m in matches}, {"1", "2"})
        self.assertTrue(any(m["is_draft"] for m in matches))
        self.assertTrue(any(not m["is_draft"] for m in matches))
        self.assertGreaterEqual(matches[0]["similarity_score"], matches[1]["similarity_score"])

    def test_find_similar_runbooks_default_candidate_limit_is_bounded(self):
        captured_stmt = {}

        async def fake_scalars(stmt):
            captured_stmt["stmt"] = stmt
            return []

        session = AsyncMock()
        session.scalars.side_effect = fake_scalars

        asyncio.run(
            find_similar_runbooks(
                session,
                title="PostgreSQL Failover",
                content="Promote standby replica on primary outage.",
                include_drafts=False,
            )
        )

        compiled_sql = str(captured_stmt["stmt"].compile()).lower()
        self.assertEqual(captured_stmt["stmt"]._limit_clause.value, DEFAULT_CANDIDATE_LIMIT)
        self.assertIn("is_draft is false", compiled_sql)


if __name__ == "__main__":
    unittest.main()
