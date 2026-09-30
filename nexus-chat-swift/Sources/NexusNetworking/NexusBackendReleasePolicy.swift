/// Source-controlled release gates for backend capabilities that require
/// deployment, privacy, and device evidence beyond an API schema snapshot.
///
/// Handoff 0061 identifies these paths as implemented in source but does not
/// contain an immutable deployed artifact or production qualification. Keep
/// enrollment closed until a later, independently reviewed release changes
/// these constants together with its evidence and regression tests.
public enum NexusBackendReleasePolicy {
    public static let productionMessagePushEnrollmentEnabled = false
    public static let productionVoIPPushEnrollmentEnabled = false
}
