"""Shared assertion helpers for the sync tests."""

import json

import sync


def read_manifest(path=None):
    """Recorded symlink map from a sync state file, or None if absent."""
    path = sync.STATE_FILE if path is None else path
    if not path.is_file():
        return None
    return json.loads(path.read_text()).get("symlinks", {})
