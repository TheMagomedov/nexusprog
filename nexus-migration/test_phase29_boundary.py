"""Reject partial editor updates in a physical Git index, commit, checkout and native manifest."""
import unittest

import check_boundary as boundary
import check_current_native as native
from test_phase28_boundary import FeedSourceGenerationChecks


class FeedEditorReleaseTests(FeedSourceGenerationChecks, unittest.TestCase):
    load_approval = staticmethod(boundary.phase29_approval)
    load_previous = staticmethod(boundary.phase28_approval)
    verify_manifest = staticmethod(native.verify_editor_manifest)
    group = "P29 Feed editor"
    previous_sha = boundary.PHASE28_SHA256
    release = boundary.PHASE30_PARENT
    mirror = boundary.PHASE29_MIRROR
    path_count, mirror_count = 6, 3
    mode_probe = "nexus-chat-swift/Sources/NexusFeed/FeedEditorSupport.swift"
    symlink_target = "FeedComposerView.swift"
