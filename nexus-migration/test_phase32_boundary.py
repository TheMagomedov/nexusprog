"""Check every Feed avatar mirror against its exact approved Swift source."""
import unittest

import check_boundary as boundary
import check_current_native as native
from test_phase28_boundary import FeedSourceGenerationChecks


class FeedAvatarReleaseTests(FeedSourceGenerationChecks, unittest.TestCase):
    load_approval = staticmethod(boundary.phase32_approval)
    load_previous = staticmethod(boundary.phase31_approval)
    verify_manifest = staticmethod(native.verify_avatar_manifest)
    group = "P32 Feed avatars"
    previous_sha = boundary.PHASE31_SHA256
    release = "HEAD"
    mirror = boundary.PHASE32_MIRROR
    path_count, mirror_count = 15, 11
    mode_probe = "nexus-chat-swift/Sources/NexusFeed/FeedUIComponents.swift"
    symlink_target = "FeedPostCardView.swift"
