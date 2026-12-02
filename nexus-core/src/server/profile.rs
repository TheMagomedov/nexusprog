//! Lossless known profile fields from the accepted `/users/me` contract.
//!
//! This module does not fetch avatars, turn strings into platform dates, merge
//! caches, or authorize a session. Unknown fields are discarded, not exported.

use super::auth::{AccountId, RequestTicket};
use serde::de::{IgnoredAny, MapAccess, Visitor};
use serde::{Deserialize, Deserializer};
use serde_json::Value;
use std::{collections::BTreeMap, fmt};

pub const MAX_PROFILE_RESPONSE_BYTES: usize = 128 * 1024;

#[derive(Clone, PartialEq, Eq)]
pub enum ProfileField<T> {
    Missing,
    Null,
    Value(T),
}

impl<T> fmt::Debug for ProfileField<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::Missing => "Missing",
            Self::Null => "Null",
            Self::Value(_) => "Value([REDACTED])",
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum ProfileFieldName {
    Response,
    Id,
    DisplayName,
    Email,
    Username,
    AvatarUrl,
    Bio,
    CreatedAt,
    IsOnline,
    Status,
    LocalName,
    LastSeen,
    IsBlocked,
    BlockedMe,
}

impl ProfileFieldName {
    pub fn code(self) -> &'static str {
        match self {
            Self::Response => "response",
            Self::Id => "id",
            Self::DisplayName => "display_name",
            Self::Email => "email",
            Self::Username => "username",
            Self::AvatarUrl => "avatar_url",
            Self::Bio => "bio",
            Self::CreatedAt => "created_at",
            Self::IsOnline => "is_online",
            Self::Status => "status",
            Self::LocalName => "local_name",
            Self::LastSeen => "last_seen",
            Self::IsBlocked => "is_blocked",
            Self::BlockedMe => "blocked_me",
        }
    }

    fn from_wire(value: &str) -> Option<Self> {
        Some(match value {
            "id" => Self::Id,
            "display_name" => Self::DisplayName,
            "email" => Self::Email,
            "username" => Self::Username,
            "avatar_url" => Self::AvatarUrl,
            "bio" => Self::Bio,
            "created_at" => Self::CreatedAt,
            "is_online" => Self::IsOnline,
            "status" => Self::Status,
            "local_name" => Self::LocalName,
            "last_seen" => Self::LastSeen,
            "is_blocked" => Self::IsBlocked,
            "blocked_me" => Self::BlockedMe,
            _ => return None,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProfileIssueReason {
    MissingRequired,
    NullNotAllowed,
    WrongType,
    DuplicateField,
    InvalidUuid,
    AccountMismatch,
    InvalidDateTime,
    TooLong,
    InvalidJson,
    ResponseTooLarge,
}

impl ProfileIssueReason {
    pub fn code(self) -> &'static str {
        match self {
            Self::MissingRequired => "missing_required",
            Self::NullNotAllowed => "null_not_allowed",
            Self::WrongType => "wrong_type",
            Self::DuplicateField => "duplicate_field",
            Self::InvalidUuid => "invalid_uuid",
            Self::AccountMismatch => "account_mismatch",
            Self::InvalidDateTime => "invalid_date_time",
            Self::TooLong => "too_long",
            Self::InvalidJson => "invalid_json",
            Self::ResponseTooLarge => "response_too_large",
        }
    }
}

/// Static codes only: errors never retain or display server field values.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ProfileIssue {
    pub field: ProfileFieldName,
    pub reason: ProfileIssueReason,
}

impl ProfileIssue {
    fn new(field: ProfileFieldName, reason: ProfileIssueReason) -> Self {
        Self { field, reason }
    }
}

/// RFC3339 representation, kept byte-exact rather than converted into an instant.
/// `:60` remains a leap-second representation; no historical leap table is
/// claimed. `-00:00` remains an unknown local offset, never rewritten as UTC.
#[derive(Clone, PartialEq, Eq)]
pub struct ProfileDateTime(String);

impl ProfileDateTime {
    pub fn as_str(&self) -> &str {
        &self.0
    }

    pub fn parse(value: &str) -> Result<Self, ProfileIssue> {
        let invalid = || {
            ProfileIssue::new(
                ProfileFieldName::CreatedAt,
                ProfileIssueReason::InvalidDateTime,
            )
        };
        if value.len() > MAX_PROFILE_RESPONSE_BYTES || !valid_rfc3339(value.as_bytes()) {
            return Err(invalid());
        }
        Ok(Self(value.to_owned()))
    }
}

impl fmt::Debug for ProfileDateTime {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ProfileDateTime([REDACTED])")
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct CompatibilityProfile {
    pub local_name: ProfileField<String>,
    /// Compatibility only: the accepted UserResponse declares no last_seen format.
    pub last_seen: ProfileField<String>,
    pub is_blocked: ProfileField<bool>,
    pub blocked_me: ProfileField<bool>,
}

#[derive(Clone, PartialEq, Eq)]
pub struct ProfileSnapshot {
    pub account_id: AccountId,
    pub display_name: String,
    pub email: ProfileField<String>,
    pub username: ProfileField<String>,
    /// An opaque string, not an assertion that this is a safe fetchable URL.
    pub avatar_url: ProfileField<String>,
    pub bio: ProfileField<String>,
    pub created_at: ProfileField<ProfileDateTime>,
    pub is_online: ProfileField<bool>,
    pub status: ProfileField<String>,
    pub compatibility: CompatibilityProfile,
}

#[derive(Clone, PartialEq, Eq)]
pub enum ProfileCapture {
    Available(Box<ProfileSnapshot>),
    Unavailable(ProfileIssue),
}

/// Only AuthFlow creates a bound capture after its own accepted identity read.
/// Public accessors are read-only; an unbound decoder result is not auth proof.
#[derive(Clone, PartialEq, Eq)]
pub struct BoundProfileCapture {
    current_user_ticket: RequestTicket,
    credentials_ticket: RequestTicket,
    account_id: AccountId,
    result: ProfileCapture,
}

impl BoundProfileCapture {
    pub(super) fn new(
        current_user_ticket: RequestTicket,
        credentials_ticket: RequestTicket,
        account_id: AccountId,
        bytes: &[u8],
    ) -> Self {
        let result = match ProfileSnapshot::decode(bytes, &account_id) {
            Ok(value) => ProfileCapture::Available(Box::new(value)),
            Err(issue) => ProfileCapture::Unavailable(issue),
        };
        Self {
            current_user_ticket,
            credentials_ticket,
            account_id,
            result,
        }
    }

    pub fn current_user_ticket(&self) -> RequestTicket {
        self.current_user_ticket
    }
    pub fn credentials_ticket(&self) -> RequestTicket {
        self.credentials_ticket
    }
    pub fn account_id(&self) -> &AccountId {
        &self.account_id
    }
    pub fn result(&self) -> &ProfileCapture {
        &self.result
    }
}

macro_rules! redacted_debug {
    ($($name:ty),+ $(,)?) => {$(
        impl fmt::Debug for $name {
            fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
                f.write_str(concat!(stringify!($name), "([REDACTED])"))
            }
        }
    )+};
}

redacted_debug!(
    CompatibilityProfile,
    ProfileSnapshot,
    ProfileCapture,
    BoundProfileCapture
);

impl ProfileSnapshot {
    pub fn decode(bytes: &[u8], expected_account: &AccountId) -> Result<Self, ProfileIssue> {
        use ProfileFieldName as F;
        use ProfileIssueReason as R;
        if bytes.len() > MAX_PROFILE_RESPONSE_BYTES {
            return Err(ProfileIssue::new(F::Response, R::ResponseTooLarge));
        }
        let mut raw: RawProfile = serde_json::from_slice(bytes)
            .map_err(|_| ProfileIssue::new(F::Response, R::InvalidJson))?;
        if let Some(field) = raw.duplicate {
            return Err(ProfileIssue::new(field, R::DuplicateField));
        }
        let id = required_string(&mut raw, F::Id)?;
        let account_id =
            AccountId::parse(&id).map_err(|_| ProfileIssue::new(F::Id, R::InvalidUuid))?;
        if &account_id != expected_account {
            return Err(ProfileIssue::new(F::Id, R::AccountMismatch));
        }
        let display_name = required_string(&mut raw, F::DisplayName)?;
        let avatar_url = string_field(&mut raw, F::AvatarUrl, true)?;
        if matches!(&avatar_url, ProfileField::Value(value) if value.chars().count() > 2048) {
            return Err(ProfileIssue::new(F::AvatarUrl, R::TooLong));
        }
        let created_at = match string_field(&mut raw, F::CreatedAt, true)? {
            ProfileField::Missing => ProfileField::Missing,
            ProfileField::Null => ProfileField::Null,
            ProfileField::Value(value) => ProfileField::Value(ProfileDateTime::parse(&value)?),
        };
        Ok(Self {
            account_id,
            display_name,
            email: string_field(&mut raw, F::Email, true)?,
            username: string_field(&mut raw, F::Username, true)?,
            avatar_url,
            bio: string_field(&mut raw, F::Bio, true)?,
            created_at,
            is_online: bool_field(&mut raw, F::IsOnline)?,
            status: string_field(&mut raw, F::Status, false)?,
            compatibility: CompatibilityProfile {
                local_name: string_field(&mut raw, F::LocalName, true)?,
                last_seen: string_field(&mut raw, F::LastSeen, true)?,
                is_blocked: bool_field(&mut raw, F::IsBlocked)?,
                blocked_me: bool_field(&mut raw, F::BlockedMe)?,
            },
        })
    }
}

#[derive(Default)]
struct RawProfile {
    fields: BTreeMap<ProfileFieldName, Value>,
    duplicate: Option<ProfileFieldName>,
}

impl<'de> Deserialize<'de> for RawProfile {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct ProfileVisitor;
        impl<'de> Visitor<'de> for ProfileVisitor {
            type Value = RawProfile;
            fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
                f.write_str("a profile object")
            }
            fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<Self::Value, A::Error> {
                let mut result = RawProfile::default();
                while let Some(key) = map.next_key::<String>()? {
                    if let Some(field) = ProfileFieldName::from_wire(&key) {
                        if let std::collections::btree_map::Entry::Vacant(entry) =
                            result.fields.entry(field)
                        {
                            entry.insert(map.next_value()?);
                        } else {
                            result.duplicate.get_or_insert(field);
                            map.next_value::<IgnoredAny>()?;
                        }
                    } else {
                        map.next_value::<IgnoredAny>()?;
                    }
                }
                Ok(result)
            }
        }
        deserializer.deserialize_map(ProfileVisitor)
    }
}

fn required_string(raw: &mut RawProfile, field: ProfileFieldName) -> Result<String, ProfileIssue> {
    match string_field(raw, field, false)? {
        ProfileField::Value(value) => Ok(value),
        ProfileField::Missing => Err(ProfileIssue::new(
            field,
            ProfileIssueReason::MissingRequired,
        )),
        ProfileField::Null => unreachable!("nonnull decoder never returns Null"),
    }
}

fn string_field(
    raw: &mut RawProfile,
    field: ProfileFieldName,
    nullable: bool,
) -> Result<ProfileField<String>, ProfileIssue> {
    match raw.fields.remove(&field) {
        None => Ok(ProfileField::Missing),
        Some(Value::Null) if nullable => Ok(ProfileField::Null),
        Some(Value::Null) => Err(ProfileIssue::new(field, ProfileIssueReason::NullNotAllowed)),
        Some(Value::String(value)) => Ok(ProfileField::Value(value)),
        Some(_) => Err(ProfileIssue::new(field, ProfileIssueReason::WrongType)),
    }
}

fn bool_field(
    raw: &mut RawProfile,
    field: ProfileFieldName,
) -> Result<ProfileField<bool>, ProfileIssue> {
    match raw.fields.remove(&field) {
        None => Ok(ProfileField::Missing),
        Some(Value::Null) => Ok(ProfileField::Null),
        Some(Value::Bool(value)) => Ok(ProfileField::Value(value)),
        Some(_) => Err(ProfileIssue::new(field, ProfileIssueReason::WrongType)),
    }
}

pub(super) fn valid_rfc3339(bytes: &[u8]) -> bool {
    if bytes.len() < 20
        || !bytes.is_ascii()
        || bytes[4] != b'-'
        || bytes[7] != b'-'
        || !matches!(bytes[10], b'T' | b't')
        || bytes[13] != b':'
        || bytes[16] != b':'
    {
        return false;
    }
    let number = |start: usize, count: usize| -> Option<u32> {
        bytes
            .get(start..start + count)?
            .iter()
            .try_fold(0, |value, byte| {
                byte.is_ascii_digit()
                    .then(|| value * 10 + u32::from(byte - b'0'))
            })
    };
    let (Some(year), Some(month), Some(day), Some(hour), Some(minute), Some(second)) = (
        number(0, 4),
        number(5, 2),
        number(8, 2),
        number(11, 2),
        number(14, 2),
        number(17, 2),
    ) else {
        return false;
    };
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    let days = match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 if leap => 29,
        2 => 28,
        _ => return false,
    };
    if day == 0 || day > days || hour > 23 || minute > 59 || second > 60 {
        return false;
    }
    let mut offset = 19;
    if bytes.get(offset) == Some(&b'.') {
        offset += 1;
        let start = offset;
        while bytes.get(offset).is_some_and(u8::is_ascii_digit) {
            offset += 1;
        }
        if start == offset {
            return false;
        }
    }
    let offset_minutes = match bytes.get(offset) {
        Some(b'Z' | b'z') if offset + 1 == bytes.len() => 0,
        Some(sign @ (b'+' | b'-')) if offset + 6 == bytes.len() && bytes[offset + 3] == b':' => {
            let (Some(hours), Some(minutes)) = (number(offset + 1, 2), number(offset + 4, 2))
            else {
                return false;
            };
            if hours > 23 || minutes > 59 {
                return false;
            }
            let magnitude = (hours * 60 + minutes) as i32;
            if *sign == b'-' { -magnitude } else { magnitude }
        }
        _ => return false,
    };
    if second == 60 {
        // RFC3339 §5.7: the inserted second is at a UTC month boundary,
        // shifted by the stated offset. No historical leap table is inferred.
        let utc_minutes = (hour * 60 + minute) as i32 - offset_minutes;
        utc_minutes.rem_euclid(1440) == 1439
            && if utc_minutes < 0 {
                day == 1
            } else {
                day == days
            }
    } else {
        true
    }
}

// Private adoption prototype: canonical known-field snapshot. It reuses the
// existing decoder for validation, retains Missing/Null/Value, and discards no
// known profile field. This is not a server response authority constructor.
impl ProfileSnapshot {
    pub(crate) fn encode_for_local_snapshot(&self) -> Result<Vec<u8>, ProfileIssue> {
        use serde_json::{Map, Value};
        fn field<T>(
            map: &mut Map<String, Value>,
            key: &str,
            value: &ProfileField<T>,
            encode: impl Fn(&T) -> Value,
        ) {
            match value {
                ProfileField::Missing => {}
                ProfileField::Null => {
                    map.insert(key.into(), Value::Null);
                }
                ProfileField::Value(v) => {
                    map.insert(key.into(), encode(v));
                }
            }
        }
        let mut map = Map::new();
        map.insert("id".into(), Value::String(self.account_id.as_str().into()));
        map.insert(
            "display_name".into(),
            Value::String(self.display_name.clone()),
        );
        for (key, value) in [
            ("email", &self.email),
            ("username", &self.username),
            ("avatar_url", &self.avatar_url),
            ("bio", &self.bio),
            ("status", &self.status),
            ("local_name", &self.compatibility.local_name),
            ("last_seen", &self.compatibility.last_seen),
        ] {
            field(&mut map, key, value, |v| Value::String(v.clone()));
        }
        field(&mut map, "created_at", &self.created_at, |v| {
            Value::String(v.as_str().into())
        });
        for (key, value) in [
            ("is_online", &self.is_online),
            ("is_blocked", &self.compatibility.is_blocked),
            ("blocked_me", &self.compatibility.blocked_me),
        ] {
            field(&mut map, key, value, |v| Value::Bool(*v));
        }
        let bytes = serde_json::to_vec(&map).map_err(|_| {
            ProfileIssue::new(ProfileFieldName::Response, ProfileIssueReason::InvalidJson)
        })?;
        let restored = Self::decode(&bytes, &self.account_id)?;
        if restored != *self {
            return Err(ProfileIssue::new(
                ProfileFieldName::Response,
                ProfileIssueReason::InvalidJson,
            ));
        }
        Ok(bytes)
    }
}
