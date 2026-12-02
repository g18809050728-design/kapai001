"""Run-id replacement guard for cloud saves.

Kept free of FastAPI/database imports so the policy can be tested without a
running service.
"""

import json


def active_run_id(version):
    """Return the run_id only while the stored run has no terminal summary."""
    if not version:
        return ""
    try:
        data = json.loads(version["snapshot"])
        if data.get("payload", {}).get("terminal_summary") is None:
            return str(data.get("run_id", ""))
    except (ValueError, TypeError, AttributeError, KeyError):
        return ""
    return ""


def replacement_allowed(stored, incoming_run, replaces_run_id):
    """Whether an upload may replace the stored current_run document.

    Normal continuation of the same run is always allowed. A different run is
    allowed only when the client explicitly names the stored run as replaced.
    """
    stored_run = active_run_id(stored)
    if not stored_run:
        return True
    return incoming_run == stored_run or replaces_run_id == stored_run
