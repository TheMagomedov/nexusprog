use super::auth::*;
use serde_json::{Value, json};

const ALICE: &str = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef";
const BOB: &str = "ae08ab27-f4be-4c98-8cc8-37be6238dbaa";

fn bytes(value: Value) -> Vec<u8> {
    serde_json::to_vec(&value).unwrap()
}

fn pair(access: &str, refresh: &str) -> TokenPair {
    TokenPair {
        access: Secret::new(access.to_owned()).unwrap(),
        refresh: Secret::new(refresh.to_owned()).unwrap(),
    }
}

fn ready_code() -> AuthFlow {
    let mut flow = AuthFlow::new(7, [7; 16]);
    let request = flow
        .send_code("fixture@example.invalid", AuthMode::SignIn)
        .unwrap();
    flow.receive(request.ticket, 200, br#"{"ttl":300}"#, 10_000)
        .unwrap();
    flow
}

fn verification_request(flow: &mut AuthFlow) -> AuthRequest {
    flow.verify_code("001234", Some("Nexus fixture"), Some("ios"), 10_001)
        .unwrap()
}

fn session_response() -> Vec<u8> {
    bytes(json!({"is_new": false, "user_id": ALICE,
        "access_token": "access-fixture", "refresh_token": "refresh-fixture"}))
}

fn current_user_request(flow: &mut AuthFlow) -> AuthRequest {
    let request = verification_request(flow);
    let AuthEffect::Request(request) = flow
        .receive(request.ticket, 200, &session_response(), 11_000)
        .unwrap()
    else {
        panic!("expected users/me request");
    };
    request
}

fn candidate(flow: &mut AuthFlow) -> SessionCandidate {
    let request = current_user_request(flow);
    let AuthEffect::Persist(candidate) = flow
        .receive(request.ticket, 200, &bytes(json!({"id":ALICE})), 11_001)
        .unwrap()
    else {
        panic!("expected vault candidate");
    };
    candidate
}

#[test]
fn login_checks_account_then_waits_for_exact_vault_commit() {
    let mut flow = ready_code();
    let request = verification_request(&mut flow);
    let body: Value = serde_json::from_slice(request.body()).unwrap();
    assert_eq!(body["code"], "001234");
    assert_eq!(request.path, "/verify-code");
    assert!(request.bearer().is_none());
    let AuthEffect::Request(read) = flow
        .receive(request.ticket, 200, &session_response(), 11_000)
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(read.path, "/users/me");
    assert_eq!(read.method, HttpMethod::Get);
    assert_eq!(read.bearer().unwrap().expose(), "access-fixture");
    assert_eq!(flow.account_id(), None);
    let AuthEffect::Persist(candidate) = flow
        .receive(read.ticket, 200, &bytes(json!({"id":ALICE})), 11_001)
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(flow.stage(), AuthStage::AwaitingVaultCommit);
    assert_eq!(flow.account_id(), None);
    let mut wrong = candidate.ticket;
    wrong.sequence += 1;
    assert_eq!(
        flow.credentials_committed(wrong),
        Err(AuthError::StaleResponse)
    );
    assert_eq!(
        flow.credentials_committed(candidate.ticket)
            .unwrap()
            .as_str(),
        ALICE
    );
    assert_eq!(flow.stage(), AuthStage::Authenticated);
    assert_eq!(
        flow.send_code("other@example.invalid", AuthMode::SignIn)
            .unwrap_err(),
        AuthError::InvalidTransition
    );
}

#[test]
fn new_account_profile_flow_uses_registration_credential_and_binds_id() {
    let mut flow = ready_code();
    let request = verification_request(&mut flow);
    let body = bytes(json!({"is_new":true,"temp_token":"registration-fixture","user_id":ALICE}));
    assert!(matches!(
        flow.receive(request.ticket, 200, &body, 11_000).unwrap(),
        AuthEffect::AwaitingProfile
    ));
    let profile = flow
        .complete_profile(
            "nexus_test",
            "Нексус",
            Some("https://example.invalid/avatar.png"),
            None,
            Some("ios"),
        )
        .unwrap();
    assert_eq!(profile.path, "/set-profile");
    assert!(profile.bearer().is_none());
    let body: Value = serde_json::from_slice(profile.body()).unwrap();
    assert_eq!(body["temp_token"], "registration-fixture");
    assert_eq!(body["display_name"], "Нексус");
    assert_eq!(body["avatar_url"], "https://example.invalid/avatar.png");
    assert!(body["device_name"].is_null());
    let tokens = bytes(json!({"access_token":"a","refresh_token":"r","user_id":ALICE}));
    let AuthEffect::Request(read) = flow.receive(profile.ticket, 200, &tokens, 11_001).unwrap()
    else {
        panic!()
    };
    let AuthEffect::Persist(candidate) = flow
        .receive(read.ticket, 200, &bytes(json!({"id":ALICE})), 11_002)
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(candidate.account_id.as_str(), ALICE);
}

#[test]
fn expired_challenge_does_not_issue_verify_request() {
    let mut flow = ready_code();
    assert_eq!(
        flow.verify_code("001234", None, None, 310_000).unwrap_err(),
        AuthError::ChallengeExpired
    );
    assert_eq!(flow.stage(), AuthStage::AwaitingCode);
}

#[test]
fn absent_ttl_does_not_invent_an_expiry_or_reject_explicit_success() {
    let mut flow = AuthFlow::new(1, [7; 16]);
    let request = flow
        .send_code("a@example.invalid", AuthMode::Register)
        .unwrap();
    let result = flow.receive(request.ticket, 200, b"{}", 1).unwrap();
    assert!(matches!(
        result,
        AuthEffect::AwaitingCode {
            expires_at_ms: None
        }
    ));
}

#[test]
fn invalid_numeric_ttl_or_duplicate_known_field_is_rejected() {
    for body in [
        br#"{"ttl":true}"#.as_slice(),
        br#"{"ttl":0}"#,
        br#"{"ttl":1.5}"#,
        br#"{"ttl":1,"ttl":2}"#,
    ] {
        let mut flow = AuthFlow::new(1, [7; 16]);
        let request = flow
            .send_code("a@example.invalid", AuthMode::Register)
            .unwrap();
        assert_eq!(
            flow.receive(request.ticket, 200, body, 0).unwrap_err(),
            AuthError::MalformedResponse
        );
        assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
    }
}

#[test]
fn leading_zero_code_is_never_coerced_to_a_number() {
    let request = verification_request(&mut ready_code());
    let body: Value = serde_json::from_slice(request.body()).unwrap();
    assert!(body["code"].is_string());
    assert_eq!(body["code"].as_str(), Some("001234"));
}

#[test]
fn unknown_verification_outcome_requires_fresh_login_code() {
    let mut flow = AuthFlow::new(4, [7; 16]);
    let send = flow
        .send_code("a@example.invalid", AuthMode::Register)
        .unwrap();
    flow.receive(send.ticket, 200, b"{}", 0).unwrap();
    let verify = flow.verify_code("001234", None, None, 1).unwrap();
    assert_eq!(
        flow.transport_unknown(verify.ticket),
        Err(AuthError::UnknownOutcomeNeedsNewCode)
    );
    assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
    assert_eq!(
        flow.recovery_context(),
        Some(("a@example.invalid", AuthMode::SignIn))
    );
    assert_eq!(
        flow.verify_code("001234", None, None, 2).unwrap_err(),
        AuthError::InvalidTransition
    );
    assert_eq!(
        flow.receive(verify.ticket, 200, &session_response(), 3)
            .unwrap_err(),
        AuthError::StaleResponse
    );
}

#[test]
fn unknown_profile_commit_does_not_reuse_temporary_credential() {
    let mut flow = ready_code();
    let request = verification_request(&mut flow);
    flow.receive(
        request.ticket,
        200,
        br#"{"is_new":true,"temp_token":"temp"}"#,
        11_000,
    )
    .unwrap();
    let profile = flow
        .complete_profile("test_user", "Test", None, None, None)
        .unwrap();
    assert_eq!(
        flow.receive(profile.ticket, 503, b"untrusted server body", 12_000)
            .unwrap_err(),
        AuthError::UnknownOutcomeNeedsNewCode
    );
    assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
    assert_eq!(
        flow.complete_profile("test_user", "Test", None, None, None)
            .unwrap_err(),
        AuthError::InvalidTransition
    );
}

#[test]
fn definite_invalid_code_allows_an_explicit_new_attempt() {
    let mut flow = ready_code();
    let first = verification_request(&mut flow);
    assert_eq!(
        flow.receive(first.ticket, 400, b"invalid code", 11_000)
            .unwrap_err(),
        AuthError::HttpRejected(400)
    );
    let second = flow
        .verify_code("001234", Some("Nexus fixture"), Some("ios"), 12_000)
        .unwrap();
    assert_ne!(first.ticket, second.ticket);
    assert_eq!(
        flow.receive(first.ticket, 200, &session_response(), 11_001)
            .unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(flow.stage(), AuthStage::VerifyingCode);
}

#[test]
fn unknown_current_user_read_can_retry_without_reusing_mutation() {
    let mut flow = ready_code();
    let first = current_user_request(&mut flow);
    flow.transport_unknown(first.ticket).unwrap();
    let retry = flow.retry_current_user().unwrap();
    assert_eq!(retry.path, "/users/me");
    assert_ne!(retry.ticket, first.ticket);
    assert_eq!(retry.bearer(), first.bearer());
}

#[test]
fn mismatched_current_user_never_commits_another_account() {
    let mut flow = ready_code();
    let request = current_user_request(&mut flow);
    assert_eq!(
        flow.receive(request.ticket, 200, &bytes(json!({"id":BOB})), 12_000)
            .unwrap_err(),
        AuthError::AccountMismatch
    );
    assert_eq!(flow.account_id(), None);
    assert_eq!(flow.stage(), AuthStage::LoadingCurrentUser);
}

#[test]
fn new_profile_cannot_change_id_from_registration_response() {
    let mut flow = ready_code();
    let request = verification_request(&mut flow);
    flow.receive(
        request.ticket,
        200,
        &bytes(json!({"is_new":true,"temp_token":"temp","user_id":ALICE})),
        11_000,
    )
    .unwrap();
    let profile = flow
        .complete_profile("test_user", "Test", None, None, None)
        .unwrap();
    assert_eq!(
        flow.receive(
            profile.ticket,
            200,
            &bytes(json!({"access_token":"a","refresh_token":"r","user_id":BOB})),
            11_001
        )
        .unwrap_err(),
        AuthError::AccountMismatch
    );
    assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
}

#[test]
fn switching_generation_rejects_request_and_vault_callbacks() {
    let mut flow = ready_code();
    let request = current_user_request(&mut flow);
    flow.invalidate(8).unwrap();
    assert_eq!(
        flow.receive(request.ticket, 200, &bytes(json!({"id":ALICE})), 20_000)
            .unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(flow.stage(), AuthStage::Idle);
    let mut flow = ready_code();
    let saved = candidate(&mut flow);
    flow.invalidate(8).unwrap();
    assert_eq!(
        flow.credentials_committed(saved.ticket),
        Err(AuthError::InvalidTransition)
    );
    assert_eq!(flow.account_id(), None);
}

#[test]
fn missing_explicit_is_new_and_mixed_token_branches_are_not_guessed() {
    for body in [
        json!({"access_token":"a","refresh_token":"r"}),
        json!({"is_new":null,"access_token":"a","refresh_token":"r"}),
        json!({"is_new":true,"temp_token":"t","refresh_token":"r"}),
        json!({"is_new":false,"access_token":"a","refresh_token":"r","temp_token":"t"}),
        json!({"is_new":false,"access_token":null,"refresh_token":"r"}),
        json!({"is_new":false,"access_token":"a","refresh_token":"r","user_id":"not-uuid"}),
    ] {
        let mut flow = ready_code();
        let request = verification_request(&mut flow);
        assert_eq!(
            flow.receive(request.ticket, 200, &bytes(body), 11_000)
                .unwrap_err(),
            AuthError::MalformedResponse
        );
        assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
    }
}

#[test]
fn token_bodies_are_bounded_and_secrets_never_appear_in_debug() {
    let mut flow = ready_code();
    let request = verification_request(&mut flow);
    let printed = format!("{request:?} {flow:?}");
    assert!(!printed.contains("001234"));
    assert!(!printed.contains("fixture@example"));
    assert_eq!(
        flow.receive(request.ticket, 200, &vec![b' '; 128 * 1024 + 1], 11_000)
            .unwrap_err(),
        AuthError::ResponseTooLarge
    );
    let mut flow = ready_code();
    let saved = candidate(&mut flow);
    let printed = format!("{saved:?}");
    assert!(!printed.contains("access-fixture"));
    assert!(!printed.contains("refresh-fixture"));
}

#[test]
fn unsafe_header_secret_characters_and_oversized_tokens_are_rejected() {
    for value in [
        "".to_owned(),
        "token\r\nX-Test: yes".to_owned(),
        "a b".to_owned(),
        "a".repeat(16 * 1024 + 1),
    ] {
        assert_eq!(Secret::new(value), Err(AuthError::MalformedResponse));
    }
}

#[test]
fn refresh_has_one_network_attempt_and_waits_for_vault_commit() {
    let mut session = AuthSession::new(
        AccountId::parse(ALICE).unwrap(),
        22,
        [9; 16],
        pair("old-a", "old-r"),
    );
    let RefreshStart::Request(request) = session.begin_refresh().unwrap() else {
        panic!()
    };
    let RefreshStart::InFlight(ticket) = session.begin_refresh().unwrap() else {
        panic!()
    };
    assert_eq!(ticket, request.ticket);
    assert_eq!(request.path, "/refresh-token");
    let saved = session
        .receive_refresh(
            ticket,
            200,
            &bytes(json!({"access_token":"new-a","refresh_token":"new-r","user_id":ALICE})),
        )
        .unwrap();
    assert_eq!(session.access_token().unwrap().expose(), "old-a");
    let RefreshStart::InFlight(persisting) = session.begin_refresh().unwrap() else {
        panic!()
    };
    assert_eq!(persisting, saved.ticket);
    session.credentials_committed(saved.ticket).unwrap();
    assert_eq!(session.access_token().unwrap().expose(), "new-a");
    let RefreshStart::Request(next) = session.begin_refresh().unwrap() else {
        panic!()
    };
    let body: Value = serde_json::from_slice(next.body()).unwrap();
    assert_eq!(body["refresh_token"], "new-r");
    assert_ne!(next.ticket, request.ticket);
}

#[test]
fn lost_refresh_response_does_not_replay_old_rotating_credential() {
    let mut session = AuthSession::new(
        AccountId::parse(ALICE).unwrap(),
        22,
        [9; 16],
        pair("old-a", "old-r"),
    );
    let RefreshStart::Request(request) = session.begin_refresh().unwrap() else {
        panic!()
    };
    session.transport_unknown(request.ticket).unwrap();
    assert!(session.access_token().is_none());
    assert!(matches!(
        session.begin_refresh(),
        Err(AuthError::ReauthenticationRequired)
    ));
    assert_eq!(
        session.receive_refresh(
            request.ticket,
            200,
            &bytes(json!({"access_token":"a","refresh_token":"r"}))
        ),
        Err(AuthError::StaleResponse)
    );
}

#[test]
fn refresh_wrong_account_and_stale_vault_cannot_replace_session() {
    let mut session = AuthSession::new(
        AccountId::parse(ALICE).unwrap(),
        22,
        [9; 16],
        pair("a", "r"),
    );
    let RefreshStart::Request(request) = session.begin_refresh().unwrap() else {
        panic!()
    };
    assert_eq!(
        session.receive_refresh(
            request.ticket,
            200,
            &bytes(json!({"access_token":"b","refresh_token":"s","user_id":BOB}))
        ),
        Err(AuthError::AccountMismatch)
    );
    assert!(session.access_token().is_none());
    let mut session = AuthSession::new(
        AccountId::parse(ALICE).unwrap(),
        22,
        [9; 16],
        pair("a", "r"),
    );
    let RefreshStart::Request(request) = session.begin_refresh().unwrap() else {
        panic!()
    };
    let candidate = session
        .receive_refresh(
            request.ticket,
            200,
            &bytes(json!({"access_token":"b","refresh_token":"s"})),
        )
        .unwrap();
    session.invalidate(23).unwrap();
    assert_eq!(
        session.credentials_committed(candidate.ticket),
        Err(AuthError::InvalidTransition)
    );
    assert!(session.access_token().is_none());
}

#[test]
fn revocation_never_publishes_an_authenticated_token() {
    let mut session = AuthSession::new(
        AccountId::parse(ALICE).unwrap(),
        22,
        [9; 16],
        pair("a", "r"),
    );
    let RefreshStart::Request(request) = session.begin_refresh().unwrap() else {
        panic!()
    };
    assert_eq!(
        session.receive_refresh(request.ticket, 401, b"private detail"),
        Err(AuthError::HttpRejected(401))
    );
    assert!(session.access_token().is_none());
    assert!(matches!(
        session.begin_refresh(),
        Err(AuthError::ReauthenticationRequired)
    ));
}

#[test]
fn username_and_device_validation_follow_schema_limits() {
    let mut flow = ready_code();
    assert_eq!(
        flow.verify_code("001234", Some(""), None, 10_001)
            .unwrap_err(),
        AuthError::InvalidInput
    );
    let request = verification_request(&mut flow);
    flow.receive(
        request.ticket,
        200,
        br#"{"is_new":true,"temp_token":"temp"}"#,
        11_000,
    )
    .unwrap();
    for username in ["abc", "user-name", "русский", "123456789012345678901"] {
        assert_eq!(
            flow.complete_profile(username, "Test", None, None, None)
                .unwrap_err(),
            AuthError::InvalidInput
        );
    }
    assert_eq!(
        flow.complete_profile("valid_name", "", None, None, None)
            .unwrap_err(),
        AuthError::InvalidInput
    );
    assert!(
        flow.complete_profile("valid_name", "Имя", None, None, None)
            .is_ok()
    );
}

#[test]
fn additive_user_fields_and_uuid_case_do_not_change_account_binding() {
    let mut flow = ready_code();
    let request = current_user_request(&mut flow);
    let AuthEffect::Persist(candidate) = flow
        .receive(
            request.ticket,
            200,
            &bytes(json!({"id":ALICE.to_ascii_uppercase(),"future_field":{"enabled":true}})),
            11_001,
        )
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(candidate.account_id.as_str(), ALICE);
}

#[test]
fn fresh_issued_tokens_get_one_refresh_before_login_recovery() {
    let mut flow = ready_code();
    let first = current_user_request(&mut flow);
    let AuthEffect::Request(refresh) = flow.receive(first.ticket, 401, b"expired", 12_000).unwrap()
    else {
        panic!()
    };
    assert_eq!(refresh.path, "/refresh-token");
    assert_eq!(flow.stage(), AuthStage::LoadingCurrentUser);
    assert_eq!(
        flow.retry_current_user().unwrap_err(),
        AuthError::InvalidTransition
    );
    let AuthEffect::Request(retry) = flow
        .receive(
            refresh.ticket,
            200,
            &bytes(json!({"access_token":"fresh-a","refresh_token":"fresh-r"})),
            12_001,
        )
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(retry.path, "/users/me");
    assert_eq!(retry.bearer().unwrap().expose(), "fresh-a");
    assert_eq!(
        flow.receive(retry.ticket, 401, b"still rejected", 12_002)
            .unwrap_err(),
        AuthError::HttpRejected(401)
    );
    assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
}

#[test]
fn refresh_before_user_binding_can_finish_and_persist_only_the_new_pair() {
    let mut flow = ready_code();
    let request = current_user_request(&mut flow);
    let AuthEffect::Request(refresh) = flow.receive(request.ticket, 401, b"", 12_000).unwrap()
    else {
        panic!()
    };
    let AuthEffect::Request(read) = flow
        .receive(
            refresh.ticket,
            200,
            &bytes(json!({"access_token":"fresh-a","refresh_token":"fresh-r","user_id":ALICE})),
            12_001,
        )
        .unwrap()
    else {
        panic!()
    };
    let AuthEffect::Persist(candidate) = flow
        .receive(read.ticket, 200, &bytes(json!({"id":ALICE})), 12_002)
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(candidate.tokens.access.expose(), "fresh-a");
    assert_eq!(candidate.tokens.refresh.expose(), "fresh-r");
}

#[test]
fn lost_refresh_before_user_binding_requires_new_login_instead_of_replay() {
    let mut flow = ready_code();
    let request = current_user_request(&mut flow);
    let AuthEffect::Request(refresh) = flow.receive(request.ticket, 401, b"", 12_000).unwrap()
    else {
        panic!()
    };
    assert_eq!(
        flow.transport_unknown(refresh.ticket),
        Err(AuthError::UnknownOutcomeNeedsNewCode)
    );
    assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
}

fn awaiting_profile() -> AuthFlow {
    let mut flow = ready_code();
    let request = verification_request(&mut flow);
    flow.receive(
        request.ticket,
        200,
        br#"{"is_new":true,"temp_token":"temp"}"#,
        11_000,
    )
    .unwrap();
    flow
}

#[test]
fn completed_registration_and_expired_credential_require_new_login_code() {
    for (status, body) in [
        (
            409,
            bytes(json!({"detail":"registration_already_completed"})),
        ),
        (
            409,
            bytes(json!({"detail":{"code":"registration_already_completed"}})),
        ),
        (409, bytes(json!({"code":"registration_already_completed"}))),
        (409, bytes(json!({"detail":"unknown conflict"}))),
        (401, bytes(json!({"detail":"expired"}))),
    ] {
        let mut flow = awaiting_profile();
        let request = flow
            .complete_profile("test_user", "Test", None, None, None)
            .unwrap();
        assert_eq!(
            flow.receive(request.ticket, status, &body, 12_000)
                .unwrap_err(),
            AuthError::HttpRejected(status)
        );
        assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
        assert_eq!(
            flow.recovery_context(),
            Some(("fixture@example.invalid", AuthMode::SignIn))
        );
        assert_eq!(
            flow.complete_profile("another_user", "Test", None, None, None)
                .unwrap_err(),
            AuthError::InvalidTransition
        );
    }
}

#[test]
fn explicit_username_conflict_preserves_registration_form_for_editing() {
    for body in [
        json!({"detail":"username_taken"}),
        json!({"detail":{"code":"username_taken"}}),
        json!({"code":"username_taken"}),
    ] {
        let mut flow = awaiting_profile();
        let request = flow
            .complete_profile("taken_name", "Test", None, None, None)
            .unwrap();
        assert_eq!(
            flow.receive(request.ticket, 409, &bytes(body), 12_000)
                .unwrap_err(),
            AuthError::HttpRejected(409)
        );
        assert_eq!(flow.stage(), AuthStage::AwaitingProfile);
        assert!(
            flow.complete_profile("new_name", "Test", None, None, None)
                .is_ok()
        );
    }
}

#[test]
fn ambiguous_error_codes_cannot_reuse_a_potentially_consumed_registration_token() {
    for body in [
        br#"{"code":"username_taken","detail":"registration_already_completed"}"#.as_slice(),
        br#"{"code":"registration_already_completed","code":"username_taken"}"#,
        br#"{"detail":{"code":"registration_already_completed","code":"username_taken"}}"#,
    ] {
        let mut flow = awaiting_profile();
        let request = flow
            .complete_profile("taken_name", "Test", None, None, None)
            .unwrap();
        assert_eq!(
            flow.receive(request.ticket, 409, body, 12_000).unwrap_err(),
            AuthError::HttpRejected(409)
        );
        assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
    }
}

#[test]
fn profile_avatar_maximum_is_the_documented_codepoint_limit() {
    let mut flow = awaiting_profile();
    assert_eq!(
        flow.complete_profile("test_name", "Test", Some(&"x".repeat(2_049)), None, None)
            .unwrap_err(),
        AuthError::InvalidInput
    );
    let request = flow
        .complete_profile("test_name", "Test", Some(&"x".repeat(2_048)), None, None)
        .unwrap();
    assert!(request.bearer().is_none());
    assert_eq!(
        serde_json::from_slice::<Value>(request.body()).unwrap()["avatar_url"]
            .as_str()
            .unwrap()
            .len(),
        2_048
    );
}

#[test]
fn two_accounts_same_nonce_generation_and_sequence_cannot_swap_refresh_responses() {
    let mut alice = AuthSession::new(AccountId::parse(ALICE).unwrap(), 1, [9; 16], pair("a", "r"));
    let mut bob = AuthSession::new(AccountId::parse(BOB).unwrap(), 1, [9; 16], pair("b", "s"));
    let RefreshStart::Request(a) = alice.begin_refresh().unwrap() else {
        panic!()
    };
    let RefreshStart::Request(b) = bob.begin_refresh().unwrap() else {
        panic!()
    };
    assert_eq!(a.ticket.generation, b.ticket.generation);
    assert_eq!(a.ticket.sequence, b.ticket.sequence);
    assert_ne!(a.ticket.owner, b.ticket.owner);
    assert_eq!(
        bob.receive_refresh(
            a.ticket,
            200,
            &bytes(json!({"access_token":"alice-new","refresh_token":"alice-refresh"}))
        ),
        Err(AuthError::StaleResponse)
    );
    assert_eq!(bob.access_token().unwrap().expose(), "b");
    assert!(
        bob.receive_refresh(
            b.ticket,
            200,
            &bytes(json!({"access_token":"bob-new","refresh_token":"bob-refresh"}))
        )
        .is_ok()
    );
}

#[test]
fn distinct_login_instances_cannot_swap_responses_or_vault_acks() {
    let mut alice = AuthFlow::new(1, [1; 16]);
    let mut bob = AuthFlow::new(1, [2; 16]);
    let a = alice
        .send_code("a@example.invalid", AuthMode::SignIn)
        .unwrap();
    let b = bob
        .send_code("b@example.invalid", AuthMode::SignIn)
        .unwrap();
    alice.receive(a.ticket, 200, b"{}", 0).unwrap();
    bob.receive(b.ticket, 200, b"{}", 0).unwrap();
    let a = alice.verify_code("001234", None, None, 1).unwrap();
    let b = bob.verify_code("001234", None, None, 1).unwrap();
    assert_eq!(a.ticket.sequence, b.ticket.sequence);
    assert_ne!(a.ticket.owner, b.ticket.owner);
    assert_eq!(
        bob.receive(a.ticket, 200, &session_response(), 2)
            .unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(bob.stage(), AuthStage::VerifyingCode);
    let AuthEffect::Request(read) = alice
        .receive(a.ticket, 200, &session_response(), 2)
        .unwrap()
    else {
        panic!()
    };
    let AuthEffect::Persist(candidate) = alice
        .receive(read.ticket, 200, &bytes(json!({"id":ALICE})), 3)
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(
        bob.credentials_committed(candidate.ticket),
        Err(AuthError::InvalidTransition)
    );
}

fn ready_vault() -> VaultRecord {
    let mut flow = ready_code();
    let candidate = candidate(&mut flow);
    VaultRecord::from_candidate(&candidate, 10).unwrap()
}

fn durable_session(record: &VaultRecord, nonce: u8) -> DurableAuthSession {
    DurableAuthSession::restore(
        record.account_id().clone(),
        record.revision(),
        7,
        [nonce; 16],
        &record.encode_for_vault().unwrap(),
        20_000,
    )
    .unwrap()
}

fn durable_request(session: &mut DurableAuthSession) -> (VaultWrite, AuthRequest) {
    let DurableSessionEffect::Persist(write) = session.begin_refresh(20_001).unwrap() else {
        panic!("expected durable intent");
    };
    assert_eq!(write.record.state(), VaultState::RotationPending);
    assert_eq!(write.record.revision(), write.expected_revision + 1);
    let DurableSessionEffect::Request(request) = session.vault_committed(write.ticket).unwrap()
    else {
        panic!("expected request after marker");
    };
    (write, request)
}

#[test]
fn retry_after_parses_bounded_delta_and_absolute_date_without_exposing_headers() {
    let parse = |values: &[&str], wall| {
        ResponseMetadata::from_retry_after(429, values, wall)
            .unwrap()
            .retry_after
    };
    assert_eq!(parse(&[], None), RetryAfter::Absent);
    assert_eq!(parse(&[" 00120 "], None), RetryAfter::DelayMillis(120_000));
    // 2015-10-21 07:28:00 UTC, a Wednesday.
    assert_eq!(
        parse(&["Wed, 21 Oct 2015 07:28:00 GMT"], Some(1_445_412_420_000)),
        RetryAfter::DelayMillis(60_000)
    );
    assert_eq!(
        parse(&["Wed, 21 Oct 2015 07:28:00 GMT"], Some(1_445_412_600_000)),
        RetryAfter::DelayMillis(0)
    );
    for values in [
        vec!["-1"],
        vec!["1.5"],
        vec!["1", "1"],
        vec!["12\r\nSecret: value"],
        vec![""],
        vec!["18446744073709551615"],
        vec!["Tue, 21 Oct 2015 07:28:00 GMT"],
        vec!["Wed, 31 Feb 2015 07:28:00 GMT"],
        vec!["Wed, 21 Oct 2015 25:28:00 GMT"],
    ] {
        assert_eq!(
            parse(&values, Some(1_445_412_420_000)),
            RetryAfter::Unusable
        );
    }
    assert_eq!(parse(&[&"9".repeat(129)], None), RetryAfter::Unusable);
    assert_eq!(
        parse(&["Wed, 21 Oct 2015 07:28:00 GMT"], None),
        RetryAfter::Unusable
    );
    assert_eq!(
        ResponseMetadata::without_retry_after(999),
        Err(AuthError::InvalidInput)
    );
    assert!(
        !format!(
            "{:?}",
            ResponseMetadata::from_retry_after(429, &["private-secret"], None).unwrap()
        )
        .contains("private-secret")
    );
}

#[test]
fn send_code_cooldown_uses_monotonic_time_and_cannot_be_bypassed_by_convenience_api() {
    let mut flow = AuthFlow::new(4, [4; 16]);
    let send = flow
        .send_code_at("fixture@example.invalid", AuthMode::SignIn, 100)
        .unwrap();
    let response = ResponseMetadata::from_retry_after(200, &["30"], None).unwrap();
    flow.receive_with_metadata(send.ticket, response, br#"{"ttl":300}"#, 200)
        .unwrap();
    assert_eq!(
        flow.send_code("fixture@example.invalid", AuthMode::SignIn)
            .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(30_200)
        }
    );
    assert_eq!(
        flow.send_code_at("fixture@example.invalid", AuthMode::SignIn, 30_199)
            .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(30_200)
        }
    );
    assert_eq!(
        flow.send_code_at("fixture@example.invalid", AuthMode::SignIn, 30_198)
            .unwrap_err(),
        AuthError::ClockRegressed
    );
    // Cooldown applies to resends; the existing challenge remains usable.
    let verify = flow.verify_code("001234", None, None, 30_199).unwrap();
    assert_eq!(
        flow.receive_with_metadata(
            verify.ticket,
            ResponseMetadata::from_retry_after(429, &["4"], None).unwrap(),
            b"{}",
            30_200
        )
        .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(34_200)
        }
    );
    assert_eq!(flow.stage(), AuthStage::NeedsNewCode);
    assert_eq!(
        flow.send_code_at("fixture@example.invalid", AuthMode::SignIn, 34_199)
            .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(34_200)
        }
    );
    assert!(
        flow.send_code_at("fixture@example.invalid", AuthMode::SignIn, 34_200)
            .is_ok()
    );
}

#[test]
fn read_429_preserves_issued_credentials_and_allows_only_delayed_read_retry() {
    let mut flow = ready_code();
    let read = current_user_request(&mut flow);
    let metadata = ResponseMetadata::from_retry_after(429, &["2"], None).unwrap();
    assert_eq!(
        flow.receive_with_metadata(read.ticket, metadata, b"{}", 12_000)
            .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(14_000)
        }
    );
    assert_eq!(flow.stage(), AuthStage::LoadingCurrentUser);
    assert_eq!(
        flow.retry_current_user_at(13_999).unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(14_000)
        }
    );
    let retry = flow.retry_current_user_at(14_000).unwrap();
    assert_eq!(retry.bearer().unwrap().expose(), "access-fixture");
    assert_ne!(retry.ticket, read.ticket);
}

#[test]
fn malformed_retry_after_is_a_hold_and_stale_responses_cannot_install_it() {
    let mut flow = ready_code();
    let verify = verification_request(&mut flow);
    let mut wrong = verify.ticket;
    wrong.generation += 1;
    let metadata =
        ResponseMetadata::from_retry_after(429, &["999999999999999999999999"], None).unwrap();
    assert_eq!(
        flow.receive_with_metadata(wrong, metadata, b"{}", 12_000)
            .unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(flow.stage(), AuthStage::VerifyingCode);
    assert_eq!(
        flow.receive_with_metadata(verify.ticket, metadata, b"{}", 12_000)
            .unwrap_err(),
        AuthError::RateLimited { retry_at_ms: None }
    );
    assert_eq!(
        flow.send_code_at("fixture@example.invalid", AuthMode::SignIn, u64::MAX)
            .unwrap_err(),
        AuthError::RateLimited { retry_at_ms: None }
    );
}

#[test]
fn login_vault_write_failure_retries_identical_bound_candidate_without_network() {
    let mut flow = ready_code();
    let candidate = candidate(&mut flow);
    let write = flow.prepare_credentials_write(10).unwrap();
    assert_eq!(write.ticket, candidate.ticket);
    assert_eq!(write.expected_revision, 10);
    assert_eq!(write.record.revision(), 11);
    assert_eq!(flow.prepare_credentials_write(10).unwrap(), write);
    assert_eq!(
        flow.prepare_credentials_write(9).unwrap_err(),
        AuthError::VaultBindingMismatch
    );
    assert_eq!(
        flow.credentials_write_failed(candidate.ticket).unwrap(),
        candidate
    );
    assert_eq!(
        flow.credentials_vault_committed(candidate.ticket, 10),
        Err(AuthError::StaleResponse)
    );
    assert_eq!(flow.account_id(), None);
    assert_eq!(
        flow.credentials_vault_committed(candidate.ticket, 11)
            .unwrap()
            .as_str(),
        ALICE
    );
    assert_eq!(flow.pending_credentials(), None);
}

#[test]
fn durable_refresh_never_releases_http_before_exact_marker_commit() {
    let record = ready_vault();
    let mut session = durable_session(&record, 11);
    let DurableSessionEffect::Persist(write) = session.begin_refresh(20_001).unwrap() else {
        panic!()
    };
    assert_eq!(session.stage(), DurableSessionStage::AwaitingIntentCommit);
    assert_eq!(session.revision(), 10);
    assert_eq!(session.vault_write_failed(write.ticket).unwrap(), write);
    let DurableSessionEffect::InFlight(inflight) = session.begin_refresh(20_002).unwrap() else {
        panic!()
    };
    assert_eq!(inflight, write.ticket);
    let forged_network = RequestTicket {
        kind: RequestKind::Refresh,
        ..write.ticket
    };
    assert_eq!(
        session
            .receive_refresh(
                forged_network,
                ResponseMetadata::without_retry_after(200).unwrap(),
                &bytes(json!({"access_token":"new","refresh_token":"next"})),
                20_003
            )
            .unwrap_err(),
        AuthError::StaleResponse
    );
    let mut stale = write.ticket;
    stale.generation += 1;
    assert_eq!(
        session.vault_committed(stale).unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(session.pending_vault_write().unwrap(), write);
    let DurableSessionEffect::Request(request) = session.vault_committed(write.ticket).unwrap()
    else {
        panic!()
    };
    assert_eq!(request.ticket, forged_network);
    assert_eq!(session.revision(), 11);
    assert_eq!(session.stage(), DurableSessionStage::Refreshing);
    assert_eq!(
        serde_json::from_slice::<Value>(request.body()).unwrap()["refresh_token"],
        "refresh-fixture"
    );
}

#[test]
fn durable_refresh_commit_and_restart_publish_only_committed_new_tokens() {
    let record = ready_vault();
    let mut session = durable_session(&record, 11);
    let (marker, request) = durable_request(&mut session);
    let mut after_crash = durable_session(&marker.record, 12);
    assert!(after_crash.needs_authentication());
    assert!(after_crash.access_token().is_none());
    assert_eq!(
        after_crash.begin_refresh(20_001).unwrap_err(),
        AuthError::ReauthenticationRequired
    );
    let DurableSessionEffect::Persist(write) = session
        .receive_refresh(
            request.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            &bytes(json!({"access_token":"new-access","refresh_token":"new-refresh"})),
            21_000,
        )
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(write.expected_revision, 11);
    assert_eq!(write.record.revision(), 12);
    assert_eq!(write.record.state(), VaultState::Ready);
    assert_eq!(session.access_token().unwrap().expose(), "access-fixture");
    assert_eq!(session.vault_write_failed(write.ticket).unwrap(), write);
    assert!(matches!(
        session.begin_refresh(21_001).unwrap(),
        DurableSessionEffect::InFlight(_)
    ));
    assert!(matches!(
        session.vault_committed(write.ticket).unwrap(),
        DurableSessionEffect::Ready
    ));
    assert_eq!(session.access_token().unwrap().expose(), "new-access");
    let restored = durable_session(&write.record, 13);
    assert_eq!(restored.access_token().unwrap().expose(), "new-access");
    assert!(!format!("{write:?} {restored:?}").contains("new-access"));
}

#[test]
fn durable_refresh_429_keeps_marker_and_credentials_but_forbids_rotation_replay() {
    let mut session = durable_session(&ready_vault(), 11);
    let (marker, request) = durable_request(&mut session);
    assert_eq!(
        session
            .receive_refresh(
                request.ticket,
                ResponseMetadata::from_retry_after(429, &["60"], None).unwrap(),
                b"{}",
                21_000
            )
            .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(81_000)
        }
    );
    assert_eq!(session.revision(), marker.record.revision());
    assert!(session.pending_vault_write().is_none());
    assert!(session.access_token().is_none());
    assert_eq!(
        session.begin_refresh(80_999).unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(81_000)
        }
    );
    assert_eq!(
        session.begin_refresh(81_000).unwrap_err(),
        AuthError::ReauthenticationRequired
    );
    let saved: Value = serde_json::from_slice(&marker.record.encode_for_vault().unwrap()).unwrap();
    assert_eq!(saved["refresh_token"], "refresh-fixture");
    assert_eq!(saved["state"], "rotation_pending");
    assert!(durable_session(&marker.record, 12).needs_authentication());
}

#[test]
fn durable_unknown_outcome_and_revocation_have_distinct_safe_vault_results() {
    let record = ready_vault();
    let mut lost = durable_session(&record, 11);
    let (marker, request) = durable_request(&mut lost);
    lost.transport_unknown(request.ticket).unwrap();
    assert!(lost.pending_vault_write().is_none());
    assert_eq!(lost.revision(), marker.record.revision());
    assert_eq!(
        lost.begin_refresh(22_000).unwrap_err(),
        AuthError::ReauthenticationRequired
    );
    let mut revoked = durable_session(&record, 12);
    let (_, request) = durable_request(&mut revoked);
    let DurableSessionEffect::Persist(write) = revoked
        .receive_refresh(
            request.ticket,
            ResponseMetadata::without_retry_after(401).unwrap(),
            b"{}",
            21_000,
        )
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(write.record.state(), VaultState::Revoked);
    assert_eq!(write.ticket.kind, RequestKind::PersistRevocation);
    let json: Value = serde_json::from_slice(&write.record.encode_for_vault().unwrap()).unwrap();
    assert!(json["access_token"].is_null());
    assert!(json["refresh_token"].is_null());
    assert!(matches!(
        revoked.vault_committed(write.ticket).unwrap(),
        DurableSessionEffect::ReauthenticationRequired
    ));
    assert!(durable_session(&write.record, 13).needs_authentication());
}

#[test]
fn durable_restore_rejects_cross_account_server_contract_revision_and_bad_record() {
    let record = ready_vault();
    let encoded = record.encode_for_vault().unwrap();
    let restore = |account: &str, rev, body: &[u8]| {
        DurableAuthSession::restore(
            AccountId::parse(account).unwrap(),
            rev,
            7,
            [1; 16],
            body,
            100,
        )
    };
    assert_eq!(
        restore(BOB, 10, &encoded).unwrap_err(),
        AuthError::VaultBindingMismatch
    );
    assert_eq!(
        restore(ALICE, 9, &encoded).unwrap_err(),
        AuthError::VaultBindingMismatch
    );
    for (field, value) in [
        ("server", json!("https://other.invalid/api")),
        ("contract", json!("other")),
        ("version", json!(2)),
        ("revision", json!(0)),
    ] {
        let mut wire: Value = serde_json::from_slice(&encoded).unwrap();
        wire[field] = value;
        assert_eq!(
            restore(ALICE, 10, &bytes(wire)).unwrap_err(),
            AuthError::VaultBindingMismatch
        );
    }
    let mut wire: Value = serde_json::from_slice(&encoded).unwrap();
    wire["state"] = json!("revoked");
    assert_eq!(
        restore(ALICE, 10, &bytes(wire)).unwrap_err(),
        AuthError::MalformedResponse
    );
    assert_eq!(
        restore(ALICE, 10, &vec![b'x'; 128 * 1024 + 1]).unwrap_err(),
        AuthError::ResponseTooLarge
    );
    let duplicate = String::from_utf8(encoded)
        .unwrap()
        .replacen("{", "{\"revision\":10,", 1);
    assert_eq!(
        restore(ALICE, 10, duplicate.as_bytes()).unwrap_err(),
        AuthError::MalformedResponse
    );
}

#[test]
fn durable_callbacks_are_instance_account_generation_and_clock_fenced() {
    let record = ready_vault();
    let mut a = durable_session(&record, 11);
    let mut b = durable_session(&record, 12);
    let (am, ar) = durable_request(&mut a);
    let (_bm, br) = durable_request(&mut b);
    assert_ne!(ar.ticket, br.ticket);
    let metadata = ResponseMetadata::without_retry_after(200).unwrap();
    let response = bytes(json!({"access_token":"new","refresh_token":"new-refresh"}));
    assert_eq!(
        b.receive_refresh(ar.ticket, metadata, &response, 21_000)
            .unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(
        b.receive_refresh(br.ticket, metadata, &response, 19_999)
            .unwrap_err(),
        AuthError::ClockRegressed
    );
    b.invalidate(8).unwrap();
    assert_eq!(
        b.receive_refresh(br.ticket, metadata, &response, 21_000)
            .unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(
        b.vault_write_failed(am.ticket).unwrap_err(),
        AuthError::InvalidTransition
    );
    assert!(
        a.receive_refresh(ar.ticket, metadata, &response, 21_000)
            .is_ok()
    );
}

#[test]
fn no_delay_header_and_clock_overflow_are_bounded_without_retry_loops() {
    let mut flow = AuthFlow::new(1, [1; 16]);
    let send = flow
        .send_code_at("fixture@example.invalid", AuthMode::SignIn, 10)
        .unwrap();
    assert_eq!(
        flow.receive_with_metadata(
            send.ticket,
            ResponseMetadata::without_retry_after(429).unwrap(),
            b"{}",
            20
        )
        .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(1020)
        }
    );
    let next = flow
        .send_code_at("fixture@example.invalid", AuthMode::SignIn, 1020)
        .unwrap();
    assert_eq!(
        flow.receive_with_metadata(
            next.ticket,
            ResponseMetadata::from_retry_after(429, &["2"], None).unwrap(),
            b"{}",
            u64::MAX - 1
        )
        .unwrap_err(),
        AuthError::RateLimited { retry_at_ms: None }
    );
    assert_eq!(
        flow.send_code_at("fixture@example.invalid", AuthMode::SignIn, u64::MAX)
            .unwrap_err(),
        AuthError::RateLimited { retry_at_ms: None }
    );
}

#[test]
fn accepted_new_tokens_survive_a_previous_current_user_read_cooldown() {
    let mut flow = ready_code();
    let read = current_user_request(&mut flow);
    let rate = ResponseMetadata::from_retry_after(429, &["60"], None).unwrap();
    assert_eq!(
        flow.receive_with_metadata(read.ticket, rate, b"{}", 12_000)
            .unwrap_err(),
        AuthError::RateLimited {
            retry_at_ms: Some(72_000)
        }
    );
    let send = flow
        .send_code_at("other@example.invalid", AuthMode::SignIn, 12_001)
        .unwrap();
    flow.receive(send.ticket, 200, br#"{"ttl":300}"#, 12_002)
        .unwrap();
    let verify = flow.verify_code("000456", None, None, 12_003).unwrap();
    assert_eq!(flow.receive(verify.ticket,200,&bytes(json!({"is_new":false,"access_token":"second-access","refresh_token":"second-refresh"})),12_004).unwrap_err(),AuthError::RateLimited{retry_at_ms:Some(72_000)});
    assert_eq!(flow.stage(), AuthStage::LoadingCurrentUser);
    let read = flow.retry_current_user_at(72_000).unwrap();
    assert_eq!(read.bearer().unwrap().expose(), "second-access");
    assert!(matches!(
        flow.receive(read.ticket, 200, &bytes(json!({"id":ALICE})), 72_001)
            .unwrap(),
        AuthEffect::Persist(_)
    ));
}

#[test]
fn explicit_local_revoke_completes_only_after_durable_tombstone_ack() {
    let record = ready_vault();
    let mut session = durable_session(&record, 20);
    let DurableSessionEffect::Persist(write) = session.begin_local_revoke(20_001).unwrap() else {
        panic!()
    };
    assert_eq!(write.expected_revision, 10);
    assert_eq!(write.record.revision(), 11);
    assert_eq!(write.record.state(), VaultState::Revoked);
    assert!(session.access_token().is_none());
    assert_eq!(
        session.stage(),
        DurableSessionStage::AwaitingRevocationCommit
    );
    assert!(
        matches!(session.begin_local_revoke(20_002).unwrap(),DurableSessionEffect::InFlight(ticket) if ticket==write.ticket)
    );
    assert_eq!(session.vault_write_failed(write.ticket).unwrap(), write);
    assert!(matches!(
        session.vault_committed(write.ticket).unwrap(),
        DurableSessionEffect::ReauthenticationRequired
    ));
    assert!(durable_session(&write.record, 21).access_token().is_none());
    assert!(matches!(
        session.begin_local_revoke(20_003).unwrap(),
        DurableSessionEffect::ReauthenticationRequired
    ));
}

#[test]
fn revoke_during_intent_commit_settles_revision_without_releasing_http() {
    let mut session = durable_session(&ready_vault(), 20);
    let DurableSessionEffect::Persist(intent) = session.begin_refresh(20_001).unwrap() else {
        panic!()
    };
    assert!(
        matches!(session.begin_local_revoke(20_002).unwrap(),DurableSessionEffect::InFlight(ticket) if ticket==intent.ticket)
    );
    assert_eq!(session.vault_write_failed(intent.ticket).unwrap(), intent);
    let DurableSessionEffect::Persist(revoke) = session.vault_committed(intent.ticket).unwrap()
    else {
        panic!("must not release HTTP");
    };
    assert_eq!(revoke.expected_revision, intent.record.revision());
    assert_eq!(revoke.record.state(), VaultState::Revoked);
    assert!(session.access_token().is_none());
    assert!(matches!(
        session.vault_committed(revoke.ticket).unwrap(),
        DurableSessionEffect::ReauthenticationRequired
    ));
    assert!(durable_session(&revoke.record, 21).needs_authentication());
}

#[test]
fn revoke_during_ready_commit_never_publishes_rotated_credentials() {
    let mut session = durable_session(&ready_vault(), 20);
    let (_, request) = durable_request(&mut session);
    let DurableSessionEffect::Persist(ready) = session
        .receive_refresh(
            request.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            &bytes(json!({"access_token":"new","refresh_token":"rotated"})),
            21_000,
        )
        .unwrap()
    else {
        panic!()
    };
    session.begin_local_revoke(21_001).unwrap();
    assert!(session.access_token().is_none());
    let DurableSessionEffect::Persist(revoke) = session.vault_committed(ready.ticket).unwrap()
    else {
        panic!("must not report Ready");
    };
    assert_eq!(revoke.expected_revision, ready.record.revision());
    assert!(session.access_token().is_none());
    assert!(matches!(
        session.vault_committed(revoke.ticket).unwrap(),
        DurableSessionEffect::ReauthenticationRequired
    ));
    assert!(durable_session(&revoke.record, 21).access_token().is_none());
}

#[test]
fn local_revoke_fences_late_network_and_clock_updates() {
    let mut session = durable_session(&ready_vault(), 20);
    let (_, request) = durable_request(&mut session);
    let DurableSessionEffect::Persist(revoke) = session.begin_local_revoke(21_000).unwrap() else {
        panic!()
    };
    for status in [200, 429] {
        assert_eq!(
            session
                .receive_refresh(
                    request.ticket,
                    ResponseMetadata::without_retry_after(status).unwrap(),
                    b"{}",
                    u64::MAX
                )
                .unwrap_err(),
            AuthError::StaleResponse
        );
        assert_eq!(session.pending_vault_write().unwrap(), revoke);
    }
    assert!(matches!(
        session.begin_local_revoke(21_001).unwrap(),
        DurableSessionEffect::InFlight(_)
    ));
    assert_eq!(session.vault_write_failed(revoke.ticket).unwrap(), revoke);
    assert!(matches!(
        session.vault_committed(revoke.ticket).unwrap(),
        DurableSessionEffect::ReauthenticationRequired
    ));
}

#[test]
fn exhausted_vault_revision_cannot_report_revocation_success_or_publish_access() {
    let mut flow = ready_code();
    let candidate = candidate(&mut flow);
    let max = VaultRecord::from_candidate(&candidate, u64::MAX).unwrap();
    let mut session = durable_session(&max, 20);
    assert_eq!(
        session.begin_local_revoke(20_001).unwrap_err(),
        AuthError::ExhaustedSequence
    );
    assert!(session.access_token().is_none());
    assert!(session.pending_vault_write().is_none());
    // Overflow is an explicit incomplete operation. It is never represented as
    // a successful tombstone and requires platform vault recovery.
    assert!(durable_session(&max, 21).access_token().is_some());
}

#[test]
fn same_account_parallel_refresh_writes_have_distinct_durable_receipt_identities() {
    let record = ready_vault();
    let mut a = durable_session(&record, 30);
    let mut b = durable_session(&record, 31);
    let DurableSessionEffect::Persist(aw) = a.begin_refresh(20_001).unwrap() else {
        panic!()
    };
    let DurableSessionEffect::Persist(bw) = b.begin_refresh(20_001).unwrap() else {
        panic!()
    };
    assert_eq!(aw.record.account_id(), bw.record.account_id());
    assert_eq!(aw.record.revision(), bw.record.revision());
    assert_ne!(aw.ticket, bw.ticket);
    assert_ne!(aw.record.write_id(), bw.record.write_id());
    assert_ne!(
        aw.record.encode_for_vault().unwrap(),
        bw.record.encode_for_vault().unwrap()
    );
    aw.verify_committed(&aw.record.encode_for_vault().unwrap())
        .unwrap();
    assert_eq!(
        aw.verify_committed(&bw.record.encode_for_vault().unwrap()),
        Err(AuthError::VaultBindingMismatch)
    );
    assert_eq!(
        bw.verify_committed(&aw.record.encode_for_vault().unwrap()),
        Err(AuthError::VaultBindingMismatch)
    );
    assert_eq!(
        b.vault_committed(aw.ticket).unwrap_err(),
        AuthError::StaleResponse
    );
}

#[test]
fn restore_validates_mandatory_write_identity_and_content_binding() {
    let record = ready_vault();
    let encoded = record.encode_for_vault().unwrap();
    let restore = |body: &[u8]| {
        DurableAuthSession::restore(
            AccountId::parse(ALICE).unwrap(),
            record.revision(),
            7,
            [40; 16],
            body,
            100,
        )
    };
    for field in ["write_ticket", "write_id"] {
        let mut wire: Value = serde_json::from_slice(&encoded).unwrap();
        wire.as_object_mut().unwrap().remove(field);
        assert_eq!(
            restore(&bytes(wire)).unwrap_err(),
            AuthError::MalformedResponse
        );
    }
    for (field, value) in [
        ("write_id", json!("0".repeat(64))),
        ("access_token", json!("substituted")),
    ] {
        let mut wire: Value = serde_json::from_slice(&encoded).unwrap();
        wire[field] = value;
        assert_eq!(
            restore(&bytes(wire)).unwrap_err(),
            AuthError::VaultBindingMismatch
        );
    }
    for (field, value) in [
        ("generation", json!(8)),
        ("sequence", json!(0)),
        ("kind", json!("refresh")),
    ] {
        let mut wire: Value = serde_json::from_slice(&encoded).unwrap();
        wire["write_ticket"][field] = value;
        assert_eq!(
            restore(&bytes(wire)).unwrap_err(),
            AuthError::VaultBindingMismatch
        );
    }
    let mut flow = ready_code();
    let _candidate = candidate(&mut flow);
    let login = flow.prepare_credentials_write(9).unwrap();
    assert_eq!(login.record.write_ticket(), login.ticket);
    login
        .verify_committed(&login.record.encode_for_vault().unwrap())
        .unwrap();
}

#[test]
fn production_login_readback_requires_existing_write_and_exact_instance_bytes() {
    let mut a = ready_code();
    let candidate_a = candidate(&mut a);
    let mut b = AuthFlow::new(7, [99; 16]);
    let send = b
        .send_code("fixture@example.invalid", AuthMode::SignIn)
        .unwrap();
    b.receive(send.ticket, 200, br#"{"ttl":300}"#, 10_000)
        .unwrap();
    let _candidate_b = candidate(&mut b);
    let bw = b.prepare_credentials_write(10).unwrap();
    assert_eq!(
        a.credentials_vault_readback_committed(
            candidate_a.ticket,
            11,
            &bw.record.encode_for_vault().unwrap()
        ),
        Err(AuthError::InvalidTransition)
    );
    let aw = a.prepare_credentials_write(10).unwrap();
    assert_eq!(
        a.credentials_vault_readback_committed(
            aw.ticket,
            11,
            &bw.record.encode_for_vault().unwrap()
        ),
        Err(AuthError::VaultBindingMismatch)
    );
    assert_eq!(a.stage(), AuthStage::AwaitingVaultCommit);
    assert_eq!(a.prepare_credentials_write(10).unwrap(), aw);
    assert_eq!(
        a.credentials_vault_readback_committed(
            aw.ticket,
            10,
            &aw.record.encode_for_vault().unwrap()
        ),
        Err(AuthError::StaleResponse)
    );
    assert_eq!(
        a.credentials_vault_readback_committed(
            aw.ticket,
            11,
            &aw.record.encode_for_vault().unwrap()
        )
        .unwrap()
        .as_str(),
        ALICE
    );
}

#[test]
fn production_session_readback_cannot_consume_another_instances_durable_write() {
    let record = ready_vault();
    let mut a = durable_session(&record, 60);
    let mut b = durable_session(&record, 61);
    let DurableSessionEffect::Persist(aw) = a.begin_refresh(20_001).unwrap() else {
        panic!()
    };
    let DurableSessionEffect::Persist(bw) = b.begin_refresh(20_001).unwrap() else {
        panic!()
    };
    assert_eq!(
        a.vault_readback_committed(aw.ticket, &bw.record.encode_for_vault().unwrap())
            .unwrap_err(),
        AuthError::VaultBindingMismatch
    );
    assert_eq!(a.pending_vault_write().unwrap(), aw);
    assert_eq!(a.stage(), DurableSessionStage::AwaitingIntentCommit);
    assert_eq!(
        a.vault_readback_committed(bw.ticket, &aw.record.encode_for_vault().unwrap())
            .unwrap_err(),
        AuthError::StaleResponse
    );
    let DurableSessionEffect::Request(request) = a
        .vault_readback_committed(aw.ticket, &aw.record.encode_for_vault().unwrap())
        .unwrap()
    else {
        panic!()
    };
    let DurableSessionEffect::Persist(ready) = a
        .receive_refresh(
            request.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            &bytes(json!({"access_token":"committed-access","refresh_token":"committed-refresh"})),
            21_000,
        )
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(
        a.vault_readback_committed(ready.ticket, &aw.record.encode_for_vault().unwrap())
            .unwrap_err(),
        AuthError::VaultBindingMismatch
    );
    assert_eq!(a.pending_vault_write().unwrap(), ready);
    assert!(matches!(
        a.vault_readback_committed(ready.ticket, &ready.record.encode_for_vault().unwrap())
            .unwrap(),
        DurableSessionEffect::Ready
    ));
    assert_eq!(a.access_token().unwrap().expose(), "committed-access");
}
