import Foundation
import NexusDomain

/// A queue is a bounded snapshot of one ordinary conversation and one media
/// kind. It cannot cross account/chat boundaries or turn voice autoplay into
/// music playback. The resolver still authorizes the actual file on demand.
enum AudioPlaybackPlaylistPolicy {
    static let maximumItems = 100

    static func items(
        _ candidates: [NexusAudioPlaybackItem], startingAt current: NexusAudioPlaybackItem
    ) -> [NexusAudioPlaybackItem] {
        var seen = Set<AssetID>()
        let eligible = candidates.filter {
            $0.destination.accountID == current.destination.accountID
                && $0.destination.chatID == current.destination.chatID
                && $0.isVoice == current.isVoice
                && seen.insert($0.assetID).inserted
        }
        guard let index = eligible.firstIndex(where: { $0.hasSameResource(as: current) }) else { return [] }
        // Include earlier items when space permits, while preserving up to
        // 99 successors even when the selected message is deep in history.
        let start = max(0, min(index, eligible.count - maximumItems))
        return Array(eligible[start..<min(eligible.count, start + maximumItems)])
    }
}
