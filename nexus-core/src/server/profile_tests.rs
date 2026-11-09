use super::{auth::*, profile::*};
use serde_json::{Value, json};

const ALICE: &str = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef";
const BOB: &str = "ae08ab27-f4be-4c98-8cc8-37be6238dbaa";

fn decode(value: Value) -> Result<ProfileSnapshot, ProfileIssue> {
    ProfileSnapshot::decode(
        &serde_json::to_vec(&value).unwrap(),
        &AccountId::parse(ALICE).unwrap(),
    )
}

fn minimal() -> Value {
    json!({"id":ALICE,"display_name":"Name fixture"})
}

fn issue(field: ProfileFieldName, reason: ProfileIssueReason) -> ProfileIssue {
    ProfileIssue { field, reason }
}

fn flow_read(nonce: u8, id: &str) -> (AuthFlow, AuthRequest) {
    let mut flow = AuthFlow::new(7, [nonce; 16]);
    let request = flow
        .send_code("fixture@example.invalid", AuthMode::SignIn)
        .unwrap();
    flow.receive(request.ticket, 200, br#"{"ttl":300}"#, 10)
        .unwrap();
    let request = flow.verify_code("000123", None, None, 11).unwrap();
    let body = serde_json::to_vec(
        &json!({"is_new":false,"access_token":"access-fixture","refresh_token":"refresh-fixture","user_id":id}),
    )
    .unwrap();
    let AuthEffect::Request(read) = flow.receive(request.ticket, 200, &body, 12).unwrap() else {
        panic!()
    };
    (flow, read)
}

fn accept(flow: &mut AuthFlow, read: &AuthRequest, value: Value) -> SessionCandidate {
    let AuthEffect::Persist(candidate) = flow
        .receive(read.ticket, 200, &serde_json::to_vec(&value).unwrap(), 13)
        .unwrap()
    else {
        panic!()
    };
    candidate
}

#[test]
fn all_known_fields_are_preserved_without_defaults_or_normalization() {
    let value = json!({"id":ALICE.to_uppercase(),"display_name":"  Имя 👨‍💻  ",
        "email":"mail@example.invalid","username":"No PATCH limits!","avatar_url":"relative/or not a URL",
        "bio":"\nAbout\n","created_at":"2024-02-29t12:34:56.000123456789-00:00",
        "is_online":true,"status":"","local_name":"Локальное имя",
        "last_seen":"legacy opaque timestamp","is_blocked":false,"blocked_me":true});
    let p = decode(value).unwrap();
    assert_eq!(p.account_id.as_str(), ALICE);
    assert_eq!(p.display_name, "  Имя 👨‍💻  ");
    assert_eq!(p.email, ProfileField::Value("mail@example.invalid".into()));
    assert_eq!(p.username, ProfileField::Value("No PATCH limits!".into()));
    assert_eq!(
        p.avatar_url,
        ProfileField::Value("relative/or not a URL".into())
    );
    assert_eq!(p.bio, ProfileField::Value("\nAbout\n".into()));
    let ProfileField::Value(date) = p.created_at else {
        panic!()
    };
    assert_eq!(date.as_str(), "2024-02-29t12:34:56.000123456789-00:00");
    assert_eq!(p.is_online, ProfileField::Value(true));
    assert_eq!(p.status, ProfileField::Value(String::new()));
    assert_eq!(
        p.compatibility.local_name,
        ProfileField::Value("Локальное имя".into())
    );
    assert_eq!(
        p.compatibility.last_seen,
        ProfileField::Value("legacy opaque timestamp".into())
    );
    assert_eq!(p.compatibility.is_blocked, ProfileField::Value(false));
    assert_eq!(p.compatibility.blocked_me, ProfileField::Value(true));
}

#[test]
fn missing_null_and_empty_are_distinct_and_defaults_are_not_applied() {
    let p = decode(minimal()).unwrap();
    assert_eq!(p.email, ProfileField::Missing);
    assert_eq!(p.username, ProfileField::Missing);
    assert_eq!(p.avatar_url, ProfileField::Missing);
    assert_eq!(p.bio, ProfileField::Missing);
    assert_eq!(p.created_at, ProfileField::Missing);
    assert_eq!(p.is_online, ProfileField::Missing);
    assert_eq!(p.status, ProfileField::Missing);
    assert_eq!(p.compatibility.local_name, ProfileField::Missing);
    assert_eq!(p.compatibility.last_seen, ProfileField::Missing);
    assert_eq!(p.compatibility.is_blocked, ProfileField::Missing);
    assert_eq!(p.compatibility.blocked_me, ProfileField::Missing);
    let mut value = minimal();
    for field in [
        "email",
        "username",
        "avatar_url",
        "bio",
        "created_at",
        "is_online",
        "local_name",
        "last_seen",
        "is_blocked",
        "blocked_me",
    ] {
        value[field] = Value::Null;
    }
    value["display_name"] = json!("");
    let p = decode(value).unwrap();
    assert!(p.display_name.is_empty());
    assert_eq!(p.email, ProfileField::Null);
    assert_eq!(p.username, ProfileField::Null);
    assert_eq!(p.avatar_url, ProfileField::Null);
    assert_eq!(p.bio, ProfileField::Null);
    assert_eq!(p.created_at, ProfileField::Null);
    assert_eq!(p.is_online, ProfileField::Null);
    assert_eq!(p.compatibility.local_name, ProfileField::Null);
    assert_eq!(p.compatibility.last_seen, ProfileField::Null);
    assert_eq!(p.compatibility.is_blocked, ProfileField::Null);
    assert_eq!(p.compatibility.blocked_me, ProfileField::Null);
}

#[test]
fn required_null_type_and_account_failures_have_static_codes() {
    use ProfileFieldName as F;
    use ProfileIssueReason as R;
    for (field, name) in [(F::Id, "id"), (F::DisplayName, "display_name")] {
        let mut value = minimal();
        value.as_object_mut().unwrap().remove(name);
        assert_eq!(decode(value).unwrap_err(), issue(field, R::MissingRequired));
        let mut value = minimal();
        value[name] = Value::Null;
        assert_eq!(decode(value).unwrap_err(), issue(field, R::NullNotAllowed));
    }
    let mut value = minimal();
    value["status"] = Value::Null;
    assert_eq!(
        decode(value).unwrap_err(),
        issue(F::Status, R::NullNotAllowed)
    );
    let mut value = minimal();
    value["id"] = json!("not-a-uuid");
    assert_eq!(decode(value).unwrap_err(), issue(F::Id, R::InvalidUuid));
    let mut value = minimal();
    value["id"] = json!(BOB);
    assert_eq!(decode(value).unwrap_err(), issue(F::Id, R::AccountMismatch));
    for (field, name) in [
        (F::Id, "id"),
        (F::DisplayName, "display_name"),
        (F::Email, "email"),
        (F::Username, "username"),
        (F::AvatarUrl, "avatar_url"),
        (F::Bio, "bio"),
        (F::CreatedAt, "created_at"),
        (F::Status, "status"),
        (F::LocalName, "local_name"),
        (F::LastSeen, "last_seen"),
    ] {
        let mut value = minimal();
        value[name] = json!(["wrong"]);
        assert_eq!(decode(value).unwrap_err(), issue(field, R::WrongType));
    }
    for (field, name) in [
        (F::IsOnline, "is_online"),
        (F::IsBlocked, "is_blocked"),
        (F::BlockedMe, "blocked_me"),
    ] {
        for wrong in [json!(0), json!(1), json!("true"), json!({})] {
            let mut value = minimal();
            value[name] = wrong;
            assert_eq!(decode(value).unwrap_err(), issue(field, R::WrongType));
        }
    }
    assert_eq!(F::DisplayName.code(), "display_name");
    assert_eq!(R::NullNotAllowed.code(), "null_not_allowed");
}

#[test]
fn duplicate_known_keys_are_rejected_even_with_equal_values() {
    for field in [
        "id",
        "display_name",
        "email",
        "username",
        "avatar_url",
        "bio",
        "created_at",
        "is_online",
        "status",
        "local_name",
        "last_seen",
        "is_blocked",
        "blocked_me",
    ] {
        let raw = format!(r#"{{"id":"{ALICE}","display_name":"x","{field}":null,"{field}":null}}"#);
        let error =
            ProfileSnapshot::decode(raw.as_bytes(), &AccountId::parse(ALICE).unwrap()).unwrap_err();
        assert_eq!(error.reason, ProfileIssueReason::DuplicateField);
        assert_eq!(error.field.code(), field);
    }
}

#[test]
fn unknown_fields_are_discarded_and_all_debug_output_is_redacted() {
    let mut value = minimal();
    value["email"] = json!("pii-mail-value");
    value["access_token"] = json!("unknown-access-secret");
    value["nested"] = json!({"refresh_token":"unknown-refresh-secret"});
    let profile = decode(value.clone()).unwrap();
    let debug = format!(
        "{profile:?} {:?} {:?} {:?}",
        profile.email,
        profile.compatibility,
        ProfileDateTime::parse("2020-01-01T00:00:00Z").unwrap()
    );
    for secret in [
        ALICE,
        "Name fixture",
        "pii-mail-value",
        "unknown-access-secret",
        "unknown-refresh-secret",
        "2020-01-01",
    ] {
        assert!(!debug.contains(secret));
    }
    value.as_object_mut().unwrap().remove("access_token");
    value.as_object_mut().unwrap().remove("nested");
    assert_eq!(profile, decode(value).unwrap());
    let (mut flow, read) = flow_read(1, ALICE);
    let candidate = accept(&mut flow, &read, minimal());
    let capture = flow.profile_capture(candidate.ticket).unwrap();
    let debug = format!("{capture:?} {:?}", capture.result());
    assert!(!debug.contains(ALICE) && !debug.contains("Name fixture"));
}

#[test]
fn payload_bounds_and_malformed_json_fail_closed() {
    let id = AccountId::parse(ALICE).unwrap();
    for bad in [b"null".as_slice(), b"[]", b"{} trailing", b"{", b"\xff"] {
        assert_eq!(
            ProfileSnapshot::decode(bad, &id).unwrap_err().reason,
            ProfileIssueReason::InvalidJson
        );
    }
    let mut raw = serde_json::to_vec(&minimal()).unwrap();
    raw.resize(MAX_PROFILE_RESPONSE_BYTES, b' ');
    assert!(ProfileSnapshot::decode(&raw, &id).is_ok());
    raw.push(b' ');
    assert_eq!(
        ProfileSnapshot::decode(&raw, &id).unwrap_err().reason,
        ProfileIssueReason::ResponseTooLarge
    );
    let nested = format!(
        r#"{{"id":"{ALICE}","display_name":"x","bio":{}{}}}"#,
        "[".repeat(150),
        "]".repeat(150)
    );
    assert_eq!(
        ProfileSnapshot::decode(nested.as_bytes(), &id)
            .unwrap_err()
            .reason,
        ProfileIssueReason::InvalidJson
    );
}

#[test]
fn avatar_unicode_scalar_limit_and_no_invented_patch_constraints() {
    let mut value = minimal();
    value["avatar_url"] = json!("🦀".repeat(2048));
    value["username"] = json!("x".repeat(100));
    value["display_name"] = json!("x".repeat(101));
    value["bio"] = json!("x".repeat(501));
    value["status"] = json!("x".repeat(51));
    assert!(decode(value.clone()).is_ok());
    value["avatar_url"] = json!("🦀".repeat(2049));
    assert_eq!(
        decode(value).unwrap_err(),
        issue(ProfileFieldName::AvatarUrl, ProfileIssueReason::TooLong)
    );
}

#[test]
fn rfc3339_keeps_timezone_fraction_case_and_special_offsets_exactly() {
    for value in [
        "2024-02-29T00:00:00Z",
        "2000-02-29t23:59:59z",
        "0000-02-29T12:34:56+00:00",
        "9999-12-31T23:59:59-23:59",
        "2026-11-05T12:34:56.123456789123456789+03:00",
        "2026-11-05T12:34:56-00:00",
        "2016-12-31T23:59:60Z",
        "2017-01-01T00:59:60+01:00",
        "1990-12-31T15:59:60-08:00",
        "2017-01-01T23:58:60+23:59",
    ] {
        assert_eq!(ProfileDateTime::parse(value).unwrap().as_str(), value);
    }
    let value = format!("2026-11-05T12:34:56.{}Z", "1".repeat(4096));
    assert_eq!(ProfileDateTime::parse(&value).unwrap().as_str(), value);
}

#[test]
fn rfc3339_rejects_invalid_calendar_time_offset_and_unbounded_strings() {
    for value in [
        "1900-02-29T00:00:00Z",
        "2100-02-29T00:00:00Z",
        "2023-02-29T00:00:00Z",
        "2024-04-31T00:00:00Z",
        "2024-00-01T00:00:00Z",
        "2024-13-01T00:00:00Z",
        "2024-01-00T00:00:00Z",
        "2024-01-01T24:00:00Z",
        "2024-01-01T12:60:00Z",
        "2024-01-01T12:00:61Z",
        "2024-01-01T12:00:60Z",
        "2024-01-30T23:59:60Z",
        "2017-01-02T00:59:60+01:00",
        "1990-12-31T15:59:60+08:00",
        "2024-01-01T12:00:00+24:00",
        "2024-01-01T12:00:00+00:60",
        "2024-01-01T12:00:00+0300",
        "2024-01-01T12:00:00",
        "2024-01-01 12:00:00Z",
        "2024-01-01T12:00:00.Z",
        "2024-01-01T12:00:00,1Z",
        "2024-01-01T12:00:00Z ",
        "2024-01-01T12:00:00+0a:00",
        "２０２４-01-01T12:00:00Z",
        "+2024-01-01T12:00:00Z",
        "-001-01-01T12:00:00Z",
        "",
    ] {
        assert!(ProfileDateTime::parse(value).is_err(), "{value}");
    }
    assert!(ProfileDateTime::parse(&"1".repeat(MAX_PROFILE_RESPONSE_BYTES + 1)).is_err());
    let mut value = minimal();
    value["created_at"] = json!("yesterday");
    assert_eq!(
        decode(value).unwrap_err(),
        issue(
            ProfileFieldName::CreatedAt,
            ProfileIssueReason::InvalidDateTime
        )
    );
}

#[test]
fn partial_or_invalid_profile_does_not_destroy_accepted_credentials() {
    for value in [
        json!({"id":ALICE}),
        json!({"id":ALICE,"display_name":null}),
        json!({"id":ALICE,"display_name":"x","is_online":"wrong"}),
        json!({"id":ALICE,"display_name":"x","created_at":"invalid"}),
    ] {
        let (mut flow, read) = flow_read(2, ALICE);
        let candidate = accept(&mut flow, &read, value);
        let capture = flow.profile_capture(candidate.ticket).unwrap();
        assert!(matches!(capture.result(), ProfileCapture::Unavailable(_)));
        assert_eq!(capture.current_user_ticket(), read.ticket);
        assert_eq!(capture.credentials_ticket(), candidate.ticket);
        assert_eq!(flow.pending_credentials().unwrap(), candidate);
        assert_eq!(flow.account_id(), None);
        let before = capture.clone();
        let write = flow.prepare_credentials_write(0).unwrap();
        let bytes = write.record.encode_for_vault().unwrap();
        flow.credentials_vault_readback_committed(candidate.ticket, 1, &bytes)
            .unwrap();
        assert_eq!(flow.profile_capture(candidate.ticket).unwrap(), &before);
        assert_eq!(flow.account_id().unwrap().as_str(), ALICE);
    }
}

#[test]
fn getter_rejects_every_ticket_component_without_mutating_capture() {
    let (mut flow, read) = flow_read(3, ALICE);
    let candidate = accept(&mut flow, &read, minimal());
    let before = flow.profile_capture(candidate.ticket).unwrap().clone();
    let mut wrong = candidate.ticket;
    wrong.owner[0] ^= 1;
    let mut generation = candidate.ticket;
    generation.generation += 1;
    let mut sequence = candidate.ticket;
    sequence.sequence += 1;
    for ticket in [wrong, generation, sequence, read.ticket] {
        assert_eq!(
            flow.profile_capture(ticket).unwrap_err(),
            AuthError::StaleResponse
        );
        assert_eq!(flow.profile_capture(candidate.ticket).unwrap(), &before);
    }
    let (mut other, other_read) = flow_read(4, ALICE);
    let other_candidate = accept(&mut other, &other_read, minimal());
    assert_eq!(
        flow.profile_capture(other_candidate.ticket).unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(
        other.profile_capture(candidate.ticket).unwrap_err(),
        AuthError::StaleResponse
    );
}

#[test]
fn rejected_operations_and_vault_failures_preserve_capture_before_and_after_commit() {
    let (mut flow, read) = flow_read(5, ALICE);
    let candidate = accept(&mut flow, &read, minimal());
    let before = flow.profile_capture(candidate.ticket).unwrap().clone();
    assert!(flow.invalidate(7).is_err());
    assert!(flow.send_code("bad", AuthMode::SignIn).is_err());
    assert!(
        flow.send_code("new@example.invalid", AuthMode::SignIn)
            .is_err()
    );
    assert!(flow.prepare_credentials_write(u64::MAX).is_err());
    assert_eq!(
        flow.credentials_write_failed(candidate.ticket).unwrap(),
        candidate
    );
    assert_eq!(flow.profile_capture(candidate.ticket).unwrap(), &before);
    let write = flow.prepare_credentials_write(2).unwrap();
    assert!(flow.prepare_credentials_write(3).is_err());
    assert!(
        flow.credentials_vault_readback_committed(candidate.ticket, 3, b"corrupted")
            .is_err()
    );
    assert!(
        flow.credentials_vault_committed(candidate.ticket, 4)
            .is_err()
    );
    assert_eq!(flow.profile_capture(candidate.ticket).unwrap(), &before);
    let bytes = write.record.encode_for_vault().unwrap();
    flow.credentials_vault_readback_committed(candidate.ticket, 3, &bytes)
        .unwrap();
    assert!(
        flow.send_code("new@example.invalid", AuthMode::SignIn)
            .is_err()
    );
    assert_eq!(flow.profile_capture(candidate.ticket).unwrap(), &before);
    flow.invalidate(8).unwrap();
    assert_eq!(
        flow.profile_capture(candidate.ticket).unwrap_err(),
        AuthError::InvalidTransition
    );
}

#[test]
fn stale_old_account_responses_do_not_replace_or_clear_new_capture() {
    let (mut flow, old_read) = flow_read(6, ALICE);
    flow.invalidate(8).unwrap();
    let request = flow
        .send_code_at("bob@example.invalid", AuthMode::SignIn, 14)
        .unwrap();
    flow.receive(request.ticket, 200, br#"{"ttl":300}"#, 15)
        .unwrap();
    let request = flow.verify_code("012345", None, None, 16).unwrap();
    let body = serde_json::to_vec(
        &json!({"is_new":false,"access_token":"bob-access","refresh_token":"bob-refresh","user_id":BOB}),
    )
    .unwrap();
    let AuthEffect::Request(read) = flow.receive(request.ticket, 200, &body, 17).unwrap() else {
        panic!()
    };
    let profile = serde_json::to_vec(&json!({"id":BOB,"display_name":"Bob"})).unwrap();
    let AuthEffect::Persist(candidate) = flow.receive(read.ticket, 200, &profile, 18).unwrap()
    else {
        panic!()
    };
    let before = flow.profile_capture(candidate.ticket).unwrap().clone();
    assert_eq!(
        flow.receive(
            old_read.ticket,
            200,
            &serde_json::to_vec(&minimal()).unwrap(),
            u64::MAX
        )
        .unwrap_err(),
        AuthError::StaleResponse
    );
    assert_eq!(flow.profile_capture(candidate.ticket).unwrap(), &before);
    assert_eq!(before.account_id().as_str(), BOB);
    assert_eq!(flow.stage(), AuthStage::AwaitingVaultCommit);
}

#[test]
fn only_latest_current_user_after_refresh_can_bind_capture() {
    let (mut flow, old_read) = flow_read(7, ALICE);
    let AuthEffect::Request(refresh) = flow.receive(old_read.ticket, 401, b"{}", 13).unwrap()
    else {
        panic!()
    };
    let body =
        serde_json::to_vec(&json!({"access_token":"new-access","refresh_token":"new-refresh"}))
            .unwrap();
    let AuthEffect::Request(read) = flow.receive(refresh.ticket, 200, &body, 14).unwrap() else {
        panic!()
    };
    let profile = serde_json::to_vec(&minimal()).unwrap();
    assert_eq!(
        flow.receive(old_read.ticket, 200, &profile, u64::MAX)
            .unwrap_err(),
        AuthError::StaleResponse
    );
    let AuthEffect::Persist(candidate) = flow.receive(read.ticket, 200, &profile, 15).unwrap()
    else {
        panic!()
    };
    let capture = flow.profile_capture(candidate.ticket).unwrap();
    assert_eq!(capture.current_user_ticket(), read.ticket);
    assert_ne!(capture.current_user_ticket(), old_read.ticket);
    assert_ne!(capture.current_user_ticket(), refresh.ticket);
}

#[test]
fn identity_failures_never_create_a_profile_capture() {
    for value in [
        json!({"id":BOB,"display_name":"Wrong account"}),
        json!({"id":"bad","display_name":"Bad id"}),
        json!({"display_name":"Missing id"}),
    ] {
        let (mut flow, read) = flow_read(8, ALICE);
        assert!(
            flow.receive(read.ticket, 200, &serde_json::to_vec(&value).unwrap(), 13)
                .is_err()
        );
        let ticket = RequestTicket {
            kind: RequestKind::PersistLogin,
            ..read.ticket
        };
        assert_eq!(
            flow.profile_capture(ticket).unwrap_err(),
            AuthError::InvalidTransition
        );
        assert!(flow.pending_credentials().is_none());
    }
}
