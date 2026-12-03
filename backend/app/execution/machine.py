"""Explicit order states. A timeout moves to UNKNOWN and does not submit a second order."""

from __future__ import annotations

TRANSITIONS: dict[str, set[str]] = {
    "CREATED": {"VALIDATING", "REJECTED"},
    "VALIDATING": {"APPROVED", "REJECTED"},
    "APPROVED": {"SUBMITTED", "REJECTED", "CANCELLED"},
    "SUBMITTED": {"ACCEPTED", "REJECTED", "UNKNOWN", "CANCELLED"},
    "ACCEPTED": {"PARTIALLY_FILLED", "FILLED", "CANCELLED", "EXPIRED", "REJECTED"},
    "PARTIALLY_FILLED": {"FILLED", "CANCELLED"},
    "UNKNOWN": {"RECONCILED", "ACCEPTED", "FILLED", "REJECTED", "CANCELLED"},
    "RECONCILED": set(),
    "FILLED": set(),
    "REJECTED": set(),
    "CANCELLED": set(),
    "EXPIRED": set(),
}

TERMINAL = {"FILLED", "REJECTED", "CANCELLED", "EXPIRED", "RECONCILED"}


def transition(current: str, new: str) -> str:
    if new not in TRANSITIONS.get(current, set()):
        raise ValueError(f"Cannot move an order from {current} to {new}")
    return new


def apply_operation(status: str | None, snapshot_has_position: bool, snapshot_has_order: bool) -> str:
    """Map a broker operation status without treating an acknowledgement as a fill."""
    if status == "rejected" or status == "failed":
        return "REJECTED"
    if status == "pending":
        return "SUBMITTED"
    if status == "confirmed" and snapshot_has_position:
        return "FILLED"
    if status == "confirmed" and snapshot_has_order:
        return "ACCEPTED"
    if status == "confirmed":
        return "RECONCILED"
    return "UNKNOWN"
