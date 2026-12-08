"""Helpers for creating human-reviewed runbook drafts from triage results."""

import re

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from src.server.models.db import RunbookDBModel


_ROOT_CAUSE_MARKER = re.compile(
    r"(?im)^\s*(?:#{1,6}\s*)?(?:\*\*)?Root Cause(?:\*\*)?\s*:\s*(?P<detail>\S.*)$"
)
_UNRESOLVED_MARKERS = (
    "unable to determine root cause",
    "unable to identify root cause",
    "could not determine root cause",
    "could not identify root cause",
    "cannot determine root cause",
    "root cause not determined",
    "no clear root cause",
    "no root cause found",
    "root cause is unknown",
    "root cause: unknown",
    "inconclusive",
    "insufficient evidence",
)


def has_clear_root_cause(summary: str | None) -> bool:
    """Only generate a draft when triage explicitly reports a root cause."""
    if not summary:
        return False

    match = _ROOT_CAUSE_MARKER.search(summary)
    if not match or match.group("detail").strip().casefold() in {
        "unknown",
        "none",
        "n/a",
        "not identified",
        "not determined",
        "unable to determine",
    }:
        return False

    normalized_summary = summary.casefold()
    return not any(marker in normalized_summary for marker in _UNRESOLVED_MARKERS)


_STOP_WORDS = {
    "a", "an", "and", "are", "as", "at", "be", "by", "for", "from", "has", "have",
    "in", "is", "it", "of", "on", "or", "that", "the", "this", "to", "with", "when",
    "before", "after", "into", "across", "during", "using", "should", "will", "can",
    "response", "runbook", "alert", "guide", "overview", "steps", "verification",
    "operator", "procedure", "trigger", "root", "cause", "investigation", "triage",
    "ai", "generated", "draft", "incident", "review", "complete", "approval",
    "check", "verify", "confirm", "inspect", "ensure", "mitigation", "remediation",
}


def _normalize_token(token: str) -> str:
    if len(token) > 4 and token.endswith("ies"):
        return token[:-3] + "y"
    if len(token) > 3 and token.endswith("s") and not token.endswith("ss"):
        return token[:-1]
    return token


def _tokenize(text: str) -> set[str]:
    tokens = re.findall(r"[a-z0-9]+", (text or "").lower())
    normalized = {_normalize_token(t) for t in tokens if len(t) > 1}
    return {t for t in normalized if t not in _STOP_WORDS}


def compute_runbook_similarity(
    draft_title: str,
    draft_content: str,
    existing_title: str,
    existing_content: str,
) -> tuple[float, list[str]]:
    """Compute a normalized lexical/structural similarity score (0.0-1.0) and reasons."""
    reasons: list[str] = []
    norm_draft_title = (draft_title or "").strip().lower()
    norm_existing_title = (existing_title or "").strip().lower()

    if norm_draft_title and norm_draft_title == norm_existing_title:
        return 0.98, ["Exact title match"]

    draft_title_tokens = _tokenize(draft_title)
    existing_title_tokens = _tokenize(existing_title)
    draft_all_tokens = _tokenize(f"{draft_title} {draft_content}")
    existing_all_tokens = _tokenize(f"{existing_title} {existing_content}")

    title_overlap = draft_title_tokens & existing_title_tokens
    title_union = draft_title_tokens | existing_title_tokens
    title_jaccard = (len(title_overlap) / len(title_union)) if title_union else 0.0
    title_containment = (
        len(title_overlap) / min(len(draft_title_tokens), len(existing_title_tokens))
        if draft_title_tokens and existing_title_tokens
        else 0.0
    )

    # Cross-match: how well each runbook's title terms appear in the other runbook
    draft_title_in_existing = (
        len(draft_title_tokens & existing_all_tokens) / len(draft_title_tokens)
        if draft_title_tokens
        else 0.0
    )
    existing_title_in_draft = (
        len(existing_title_tokens & draft_all_tokens) / len(existing_title_tokens)
        if existing_title_tokens
        else 0.0
    )
    title_cross_score = 0.5 * (draft_title_in_existing + existing_title_in_draft)

    body_overlap = draft_all_tokens & existing_all_tokens
    body_union = draft_all_tokens | existing_all_tokens
    body_jaccard = (len(body_overlap) / len(body_union)) if body_union else 0.0
    body_containment = (
        len(body_overlap) / min(len(draft_all_tokens), len(existing_all_tokens))
        if draft_all_tokens and existing_all_tokens
        else 0.0
    )

    score = min(
        0.96,
        0.20 * title_jaccard
        + 0.15 * title_containment
        + 0.30 * title_cross_score
        + 0.15 * body_jaccard
        + 0.20 * body_containment,
    )

    if title_overlap:
        reasons.append(f"Title keywords overlap: {', '.join(sorted(title_overlap)[:5])}")
    shared_body = sorted(body_overlap - title_overlap)[:6]
    if shared_body:
        reasons.append(f"Shared technical topics: {', '.join(shared_body)}")

    return round(score, 3), reasons


async def find_similar_runbooks(
    session: AsyncSession,
    *,
    title: str,
    content: str,
    threshold: float = 0.35,
    exclude_runbook_id: int | None = None,
    limit: int = 5,
) -> list[dict]:
    """Find published runbooks similar to a proposed draft runbook."""
    stmt = select(RunbookDBModel).where(RunbookDBModel.is_draft.is_(False))
    if exclude_runbook_id is not None:
        stmt = stmt.where(RunbookDBModel.id != exclude_runbook_id)

    result = await session.scalars(stmt)
    candidates = list(result)

    matches: list[dict] = []
    for candidate in candidates:
        score, reasons = compute_runbook_similarity(
            title, content, candidate.title, candidate.content
        )
        if score >= threshold:
            preview_lines = [line.strip() for line in candidate.content.splitlines() if line.strip()]
            preview = " ".join(preview_lines[:3])[:240]
            matches.append(
                {
                    "id": str(candidate.id),
                    "name": candidate.title,
                    "source_type": candidate.source_type,
                    "similarity_score": score,
                    "content_size_bytes": candidate.content_size_bytes,
                    "updated_at": candidate.updated_at,
                    "content_preview": preview,
                    "content": candidate.content,
                    "matched_reasons": reasons or ["High content similarity"],
                }
            )

    matches.sort(key=lambda m: m["similarity_score"], reverse=True)
    return matches[:limit]


async def create_runbook_draft(
    session: AsyncSession,
    *,
    title: str,
    root_cause_summary: str,
    trigger_context: str,
    generated_from_type: str,
    generated_from_id: int,
) -> RunbookDBModel | None:
    """Create one idempotent draft for a clear alert or group root cause."""
    if not has_clear_root_cause(root_cause_summary):
        return None

    existing = await session.scalar(
        select(RunbookDBModel.id).where(
            RunbookDBModel.source_type == "ai_generated",
            RunbookDBModel.source_metadata["generated_from_type"].astext
            == generated_from_type,
            RunbookDBModel.source_metadata["generated_from_id"].astext
            == str(generated_from_id),
        )
    )
    if existing is not None:
        return None

    runbook_title = f"{title.strip()[:210].rstrip()} - Response Runbook"
    content = (
        f"# {runbook_title}\n\n"
        "> AI-generated draft from incident triage. Review and complete the "
        "operator procedure before approval.\n\n"
        f"## Trigger\n\n{trigger_context.strip() or 'Not provided.'}\n\n"
        f"## Root cause and investigation\n\n{root_cause_summary.strip()}\n\n"
        "## Operator procedure\n\n"
        "Add and validate the specific investigation and remediation steps "
        "before approving this runbook.\n\n"
        "## Verification\n\n"
        "- Confirm the affected service has recovered.\n"
        "- Confirm the triggering alert has cleared.\n"
    )

    similar_matches = await find_similar_runbooks(
        session, title=runbook_title, content=content
    )
    source_metadata: dict = {
        "generated_from_type": generated_from_type,
        "generated_from_id": str(generated_from_id),
    }
    if similar_matches:
        top_match = similar_matches[0]
        source_metadata["suggested_update_runbook_id"] = top_match["id"]
        source_metadata["suggested_update_runbook_title"] = top_match["name"]
        source_metadata["suggested_update_similarity"] = top_match["similarity_score"]

    runbook = RunbookDBModel(
        title=runbook_title,
        content=content,
        content_size_bytes=len(content.encode("utf-8")),
        source_type="ai_generated",
        source_metadata=source_metadata,
        is_draft=True,
    )
    session.add(runbook)
    await session.flush()
    return runbook
