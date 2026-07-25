import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {

  func testPiPWatchdogTreatsOnlyControllerActiveAsSuccess() {
    // A native `.starting` callback is intentionally not part of this policy:
    // without an active AVPictureInPictureController the hard deadline fails.
    XCTAssertTrue(
      NexusPiPBackgroundWatchdogPolicy.didReachHardTimeout(
        controllerIsActive: false
      )
    )
    XCTAssertFalse(
      NexusPiPBackgroundWatchdogPolicy.didReachHardTimeout(
        controllerIsActive: true
      )
    )
  }

  func testManualPiPTransitionGetsWatchdogWithAutomaticPreferenceOff() {
    XCTAssertTrue(
      NexusPiPBackgroundWatchdogPolicy.shouldArm(
        controllerIsActive: false,
        origin: .manual,
        startIsInFlight: true,
        automaticPiPEnabled: false,
        pictureInPictureAllowed: true,
        playbackIsPlaying: false
      )
    )
    XCTAssertEqual(
      NexusPiPBackgroundWatchdogPolicy.errorCode(for: .manual),
      "pip_start_timeout"
    )
  }

  func testAutomaticPiPWatchdogRequiresEligiblePlayingSession() {
    XCTAssertTrue(
      NexusPiPBackgroundWatchdogPolicy.shouldArm(
        controllerIsActive: false,
        origin: .automatic,
        startIsInFlight: false,
        automaticPiPEnabled: true,
        pictureInPictureAllowed: true,
        playbackIsPlaying: true
      )
    )
    XCTAssertFalse(
      NexusPiPBackgroundWatchdogPolicy.shouldArm(
        controllerIsActive: false,
        origin: .automatic,
        startIsInFlight: false,
        automaticPiPEnabled: true,
        pictureInPictureAllowed: true,
        playbackIsPlaying: false
      )
    )
    XCTAssertFalse(
      NexusPiPBackgroundWatchdogPolicy.shouldArm(
        controllerIsActive: true,
        origin: .automatic,
        startIsInFlight: true,
        automaticPiPEnabled: true,
        pictureInPictureAllowed: true,
        playbackIsPlaying: true
      )
    )
    XCTAssertEqual(
      NexusPiPBackgroundWatchdogPolicy.errorCode(for: .automatic),
      "auto_pip_start_timeout"
    )
  }

  func testStartingAutomaticAttemptRemainsWatchedAfterPlaybackTransition() {
    XCTAssertTrue(
      NexusPiPBackgroundWatchdogPolicy.shouldArm(
        controllerIsActive: false,
        origin: .automatic,
        startIsInFlight: true,
        automaticPiPEnabled: true,
        pictureInPictureAllowed: true,
        playbackIsPlaying: false
      )
    )
  }

}
