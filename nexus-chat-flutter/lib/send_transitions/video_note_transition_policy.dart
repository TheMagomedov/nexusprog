/// Keeps the last captured video-note frame visible whenever the live camera
/// texture cannot be safely snapshotted into the shared transition overlay.
bool shouldUseVideoNoteFreezeFrame({
  required bool paused,
  required bool finalizing,
  required bool cameraAvailable,
  required bool freezeFrameExists,
}) {
  return freezeFrameExists && (paused || finalizing || !cameraAvailable);
}
