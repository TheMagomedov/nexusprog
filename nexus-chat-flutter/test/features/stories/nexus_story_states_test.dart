import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_states.dart';

void main() {
  test('rail state machine accepts interruptible expansion and collapse', () {
    final machine = NexusStoryRailStateMachine();

    machine.transitionTo(NexusStoryRailState.expanding(0.4));
    machine.transitionTo(NexusStoryRailState.collapsing(0.3));
    machine.transitionTo(NexusStoryRailState.expanding(0.7));
    machine.transitionTo(const NexusStoryRailState.expanded());

    expect(machine.state, const NexusStoryRailState.expanded());
    expect(() => NexusStoryRailState.expanding(1.1), throwsRangeError);
  });

  test('viewer state machine rejects opening reaction picker while closed', () {
    final machine = NexusStoryViewerStateMachine();

    expect(
      () => machine.transitionTo(
        NexusStoryViewerFlowState.reactionPicker('story-1'),
      ),
      throwsA(isA<NexusStoryInvalidTransition>()),
    );
  });

  test(
    'viewer supports presenting, playing, pausing and interactive dismiss',
    () {
      final machine = NexusStoryViewerStateMachine();

      machine.transitionTo(
        NexusStoryViewerFlowState.presenting('story-1', 0.5),
      );
      machine.transitionTo(NexusStoryViewerFlowState.playing('story-1', 0.2));
      machine.transitionTo(
        NexusStoryViewerFlowState.paused(
          'story-1',
          NexusStoryPauseReason.keyboard,
        ),
      );
      machine.transitionTo(
        NexusStoryViewerFlowState.interactivelyDismissing('story-1', 0.6),
      );
      machine.transitionTo(NexusStoryViewerFlowState.dismissing('story-1'));
      machine.transitionTo(const NexusStoryViewerFlowState.closed());

      expect(machine.state.phase, NexusStoryViewerPhase.closed);
    },
  );

  test('creation machine covers retry after a failed upload', () {
    final machine = NexusStoryCreationStateMachine();

    machine.transitionTo(const NexusStoryCreationState.selectingSource());
    machine.transitionTo(const NexusStoryCreationState.editing());
    machine.transitionTo(const NexusStoryCreationState.choosingPrivacy());
    machine.transitionTo(const NexusStoryCreationState.choosingLifetime());
    machine.transitionTo(const NexusStoryCreationState.preparing());
    machine.transitionTo(NexusStoryCreationState.uploading(0.4));
    machine.transitionTo(
      NexusStoryCreationState.failed(
        const NexusStoryFlowFailure(
          code: 'network',
          message: 'Offline',
          retryable: true,
        ),
      ),
    );
    machine.transitionTo(const NexusStoryCreationState.preparing());
    machine.transitionTo(NexusStoryCreationState.uploading(1));
    machine.transitionTo(NexusStoryCreationState.published('story-1'));

    expect(machine.state.phase, NexusStoryCreationPhase.published);
  });
}
