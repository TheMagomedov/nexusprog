#![deny(unsafe_op_in_unsafe_fn)]

use std::{
    ffi::{c_char, CString},
    panic::{catch_unwind, AssertUnwindSafe},
    slice,
};

use base64::{engine::general_purpose::STANDARD_NO_PAD, Engine as _};
use chacha20poly1305::{
    aead::{Aead, Payload},
    KeyInit, XChaCha20Poly1305, XNonce,
};
use rand::{rngs::OsRng, RngCore};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use thiserror::Error;
use vodozemac::{
    olm::{Account, AccountPickle, OlmMessage, Session, SessionConfig, SessionPickle},
    Curve25519PublicKey, Ed25519PublicKey, Ed25519Signature,
};
use zeroize::Zeroizing;

const API_VERSION: u8 = 2;
const ALGORITHM: &str = "vodozemac_olm_v1";
const KEY_SIGNATURE_DOMAIN: &[u8] = b"NEXUS-E2EE-DEVICE-KEY-V1\0";
const REPORT_COMMITMENT_DOMAIN: &[u8] = b"NEXUS-E2EE-REPORT-COMMITMENT-V1\0";
const LOCAL_CACHE_KEY_DOMAIN: &[u8] = b"NEXUS-E2EE-LOCAL-CACHE-KEY-V1\0";
const MAX_REQUEST_BYTES: usize = 2 * 1024 * 1024;
const MAX_PLAINTEXT_BYTES: usize = 128 * 1024;
const MAX_LOCAL_CACHE_BYTES: usize = 512 * 1024;
const MAX_ID_BYTES: usize = 160;
const MAX_CONTENT_TYPE_BYTES: usize = 64;
const MAX_ONE_TIME_KEYS: usize = 100;

#[derive(Debug, Error)]
enum CoreError {
    #[error("invalid_request")]
    InvalidRequest,
    #[error("request_too_large")]
    RequestTooLarge,
    #[error("invalid_storage_key")]
    InvalidStorageKey,
    #[error("invalid_pickle")]
    InvalidPickle,
    #[error("invalid_key")]
    InvalidKey,
    #[error("invalid_key_signature")]
    InvalidKeySignature,
    #[error("invalid_message")]
    InvalidMessage,
    #[error("invalid_payload")]
    InvalidPayload,
    #[error("envelope_mismatch")]
    EnvelopeMismatch,
    #[error("commitment_mismatch")]
    CommitmentMismatch,
    #[error("encrypt_failed")]
    EncryptFailed,
    #[error("decrypt_failed")]
    DecryptFailed,
    #[error("internal_error")]
    Internal,
}

impl CoreError {
    fn code(&self) -> &'static str {
        match self {
            Self::InvalidRequest => "invalid_request",
            Self::RequestTooLarge => "request_too_large",
            Self::InvalidStorageKey => "invalid_storage_key",
            Self::InvalidPickle => "invalid_pickle",
            Self::InvalidKey => "invalid_key",
            Self::InvalidKeySignature => "invalid_key_signature",
            Self::InvalidMessage => "invalid_message",
            Self::InvalidPayload => "invalid_payload",
            Self::EnvelopeMismatch => "envelope_mismatch",
            Self::CommitmentMismatch => "commitment_mismatch",
            Self::EncryptFailed => "encrypt_failed",
            Self::DecryptFailed => "decrypt_failed",
            Self::Internal => "internal_error",
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct CleartextPayload {
    pub body_b64: String,
    pub chat_id: String,
    pub client_temp_id: String,
    pub content_type: String,
    pub envelope_type: String,
    pub recipient_device_id: String,
    pub sender_device_id: String,
    pub sender_user_id: String,
    pub sent_at_ms: i64,
}

impl CleartextPayload {
    fn validate(&self) -> Result<(), CoreError> {
        validate_id(&self.chat_id)?;
        validate_id(&self.client_temp_id)?;
        validate_id(&self.recipient_device_id)?;
        validate_id(&self.sender_device_id)?;
        validate_id(&self.sender_user_id)?;
        validate_short_text(&self.content_type, MAX_CONTENT_TYPE_BYTES)?;
        validate_short_text(&self.envelope_type, MAX_CONTENT_TYPE_BYTES)?;
        let body = decode_b64(&self.body_b64).map_err(|_| CoreError::InvalidPayload)?;
        if body.len() > MAX_PLAINTEXT_BYTES {
            return Err(CoreError::InvalidPayload);
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ExpectedEnvelope {
    pub chat_id: String,
    pub client_temp_id: String,
    pub content_commitment: String,
    pub envelope_type: String,
    pub recipient_device_id: String,
    pub sender_device_id: String,
    pub sender_user_id: String,
}

impl ExpectedEnvelope {
    fn validate(&self) -> Result<(), CoreError> {
        validate_id(&self.chat_id)?;
        validate_id(&self.client_temp_id)?;
        validate_id(&self.recipient_device_id)?;
        validate_id(&self.sender_device_id)?;
        validate_id(&self.sender_user_id)?;
        validate_short_text(&self.envelope_type, MAX_CONTENT_TYPE_BYTES)?;
        Ok(())
    }
}

#[derive(Debug, Serialize, Deserialize)]
struct EncryptedPayload {
    payload: CleartextPayload,
    report_opening_b64: String,
    version: u8,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct KeyObjectUnsigned {
    pub algorithm: String,
    pub device_id: String,
    pub identity_curve25519: String,
    pub identity_ed25519: String,
    pub key: String,
    pub key_id: String,
    pub key_type: String,
    pub version: u8,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct SignedKeyObject {
    #[serde(flatten)]
    pub unsigned: KeyObjectUnsigned,
    pub signature_ed25519: String,
}

#[derive(Debug, Serialize)]
struct DeviceIdentity {
    curve25519: String,
    ed25519: String,
}

#[derive(Debug, Serialize)]
struct DeviceKeyBundle {
    algorithm: &'static str,
    device_id: String,
    identity_key: DeviceIdentity,
    one_time_keys: Vec<SignedKeyObject>,
    signed_prekey: SignedKeyObject,
    version: u8,
}

#[derive(Debug, Serialize)]
struct CommitmentMetadata<'a> {
    chat_id: &'a str,
    client_temp_id: &'a str,
    envelope_type: &'a str,
    recipient_device_id: &'a str,
    sender_device_id: &'a str,
    v: u8,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
enum Request {
    Version,
    CreateAccount {
        device_id: String,
        #[serde(default = "default_one_time_key_count")]
        one_time_key_count: usize,
    },
    ExportUnpublishedKeys {
        account_pickle: String,
        device_id: String,
        #[serde(default)]
        generate_one_time_keys: usize,
    },
    MarkKeysPublished {
        account_pickle: String,
    },
    VerifyKeyObject {
        object: SignedKeyObject,
    },
    OutboundEncrypt {
        account_pickle: String,
        payload: CleartextPayload,
        peer_key: SignedKeyObject,
    },
    InboundDecrypt {
        account_pickle: String,
        ciphertext_b64: String,
        expected: ExpectedEnvelope,
        message_type: usize,
        peer_curve25519: String,
    },
    SessionEncrypt {
        payload: CleartextPayload,
        session_pickle: String,
    },
    SessionDecrypt {
        ciphertext_b64: String,
        expected: ExpectedEnvelope,
        message_type: usize,
        session_pickle: String,
    },
    SealLocalCache {
        aad_b64: String,
        plaintext_b64: String,
    },
    OpenLocalCache {
        aad_b64: String,
        sealed_b64: String,
    },
    VerifyDisclosure {
        body_b64: String,
        commitment: String,
        metadata: ExpectedEnvelope,
        opening_b64: String,
    },
}

fn default_one_time_key_count() -> usize {
    50
}

fn validate_id(value: &str) -> Result<(), CoreError> {
    if value.is_empty() || value.len() > MAX_ID_BYTES || value.chars().any(char::is_control) {
        return Err(CoreError::InvalidPayload);
    }
    Ok(())
}

fn validate_short_text(value: &str, max: usize) -> Result<(), CoreError> {
    if value.is_empty() || value.len() > max || value.chars().any(char::is_control) {
        return Err(CoreError::InvalidPayload);
    }
    Ok(())
}

fn decode_b64(value: &str) -> Result<Zeroizing<Vec<u8>>, CoreError> {
    STANDARD_NO_PAD
        .decode(value)
        .map(Zeroizing::new)
        .map_err(|_| CoreError::InvalidPayload)
}

fn local_cache_cipher(storage_key: &[u8; 32]) -> XChaCha20Poly1305 {
    let mut digest = Sha256::new();
    digest.update(LOCAL_CACHE_KEY_DOMAIN);
    digest.update(storage_key);
    let derived = Zeroizing::new(<[u8; 32]>::from(digest.finalize()));
    XChaCha20Poly1305::new((&*derived).into())
}

fn load_account(ciphertext: &str, key: &[u8; 32]) -> Result<Account, CoreError> {
    let pickle =
        AccountPickle::from_encrypted(ciphertext, key).map_err(|_| CoreError::InvalidPickle)?;
    Ok(Account::from_pickle(pickle))
}

fn load_session(ciphertext: &str, key: &[u8; 32]) -> Result<Session, CoreError> {
    let pickle =
        SessionPickle::from_encrypted(ciphertext, key).map_err(|_| CoreError::InvalidPickle)?;
    Ok(Session::from_pickle(pickle))
}

fn length_prefixed(domain: &[u8], canonical: &[u8]) -> Vec<u8> {
    let mut output = Vec::with_capacity(domain.len() + 4 + canonical.len());
    output.extend_from_slice(domain);
    output.extend_from_slice(&(canonical.len() as u32).to_be_bytes());
    output.extend_from_slice(canonical);
    output
}

fn key_object_signing_bytes(unsigned: &KeyObjectUnsigned) -> Result<Vec<u8>, CoreError> {
    let canonical = serde_json::to_vec(unsigned).map_err(|_| CoreError::Internal)?;
    Ok(length_prefixed(KEY_SIGNATURE_DOMAIN, &canonical))
}

fn sign_key_object(
    account: &Account,
    device_id: &str,
    key_type: &str,
    key_id: String,
    key: String,
) -> Result<SignedKeyObject, CoreError> {
    let identity = account.identity_keys();
    let unsigned = KeyObjectUnsigned {
        algorithm: ALGORITHM.to_owned(),
        device_id: device_id.to_owned(),
        identity_curve25519: identity.curve25519.to_base64(),
        identity_ed25519: identity.ed25519.to_base64(),
        key,
        key_id,
        key_type: key_type.to_owned(),
        version: 1,
    };
    let signature_ed25519 = account
        .sign(&key_object_signing_bytes(&unsigned)?)
        .to_base64();
    Ok(SignedKeyObject {
        unsigned,
        signature_ed25519,
    })
}

fn verify_key_object(object: &SignedKeyObject) -> Result<(), CoreError> {
    if object.unsigned.version != 1
        || object.unsigned.algorithm != ALGORITHM
        || !matches!(
            object.unsigned.key_type.as_str(),
            "signed_prekey" | "one_time_key"
        )
    {
        return Err(CoreError::InvalidKeySignature);
    }
    validate_id(&object.unsigned.device_id).map_err(|_| CoreError::InvalidKeySignature)?;
    Curve25519PublicKey::from_base64(&object.unsigned.identity_curve25519)
        .map_err(|_| CoreError::InvalidKeySignature)?;
    Curve25519PublicKey::from_base64(&object.unsigned.key)
        .map_err(|_| CoreError::InvalidKeySignature)?;
    let identity = Ed25519PublicKey::from_base64(&object.unsigned.identity_ed25519)
        .map_err(|_| CoreError::InvalidKeySignature)?;
    let signature = Ed25519Signature::from_base64(&object.signature_ed25519)
        .map_err(|_| CoreError::InvalidKeySignature)?;
    identity
        .verify(&key_object_signing_bytes(&object.unsigned)?, &signature)
        .map_err(|_| CoreError::InvalidKeySignature)
}

fn export_key_bundle(account: &Account, device_id: String) -> Result<DeviceKeyBundle, CoreError> {
    validate_id(&device_id)?;
    let identity = account.identity_keys();
    let mut one_time_keys = account
        .one_time_keys()
        .into_iter()
        .map(|(id, key)| {
            sign_key_object(
                account,
                &device_id,
                "one_time_key",
                id.to_base64(),
                key.to_base64(),
            )
        })
        .collect::<Result<Vec<_>, _>>()?;
    one_time_keys.sort_by(|a, b| a.unsigned.key_id.cmp(&b.unsigned.key_id));

    let fallback = account
        .fallback_key()
        .into_iter()
        .map(|(id, key)| (id.to_base64(), key.to_base64()))
        .min_by(|a, b| a.0.cmp(&b.0))
        .ok_or(CoreError::InvalidKey)?;
    let signed_prekey =
        sign_key_object(account, &device_id, "signed_prekey", fallback.0, fallback.1)?;

    Ok(DeviceKeyBundle {
        algorithm: ALGORITHM,
        device_id,
        identity_key: DeviceIdentity {
            curve25519: identity.curve25519.to_base64(),
            ed25519: identity.ed25519.to_base64(),
        },
        one_time_keys,
        signed_prekey,
        version: 1,
    })
}

fn commitment_metadata(payload: &CleartextPayload) -> CommitmentMetadata<'_> {
    CommitmentMetadata {
        chat_id: &payload.chat_id,
        client_temp_id: &payload.client_temp_id,
        envelope_type: &payload.envelope_type,
        recipient_device_id: &payload.recipient_device_id,
        sender_device_id: &payload.sender_device_id,
        v: 1,
    }
}

fn report_commitment(
    payload: &CleartextPayload,
    opening: &[u8; 32],
) -> Result<[u8; 32], CoreError> {
    payload.validate()?;
    let metadata =
        serde_json::to_vec(&commitment_metadata(payload)).map_err(|_| CoreError::Internal)?;
    let body = decode_b64(&payload.body_b64)?;
    let mut hasher = Sha256::new();
    hasher.update(REPORT_COMMITMENT_DOMAIN);
    hasher.update((metadata.len() as u32).to_be_bytes());
    hasher.update(&metadata);
    hasher.update((body.len() as u64).to_be_bytes());
    hasher.update(&*body);
    hasher.update(opening);
    Ok(hasher.finalize().into())
}

fn new_encrypted_payload(
    payload: CleartextPayload,
) -> Result<(Zeroizing<Vec<u8>>, String), CoreError> {
    payload.validate()?;
    let mut opening = Zeroizing::new([0_u8; 32]);
    OsRng.fill_bytes(&mut *opening);
    let commitment = report_commitment(&payload, &opening)?;
    let plaintext = serde_json::to_vec(&EncryptedPayload {
        payload,
        report_opening_b64: STANDARD_NO_PAD.encode(&*opening),
        version: API_VERSION,
    })
    .map(Zeroizing::new)
    .map_err(|_| CoreError::Internal)?;
    Ok((plaintext, STANDARD_NO_PAD.encode(commitment)))
}

fn verify_disclosure(
    payload: &CleartextPayload,
    opening_b64: &str,
    expected_commitment: &str,
) -> Result<(), CoreError> {
    let opening = decode_b64(opening_b64)?;
    let opening: [u8; 32] = opening
        .as_slice()
        .try_into()
        .map_err(|_| CoreError::CommitmentMismatch)?;
    let expected = decode_b64(expected_commitment)?;
    let expected: [u8; 32] = expected
        .as_slice()
        .try_into()
        .map_err(|_| CoreError::CommitmentMismatch)?;
    let actual = report_commitment(payload, &opening)?;
    if bool::from(actual.ct_eq(&expected)) {
        Ok(())
    } else {
        Err(CoreError::CommitmentMismatch)
    }
}

fn verify_expected_payload(
    encrypted: EncryptedPayload,
    expected: &ExpectedEnvelope,
) -> Result<EncryptedPayload, CoreError> {
    expected.validate()?;
    if encrypted.version != API_VERSION
        || encrypted.payload.chat_id != expected.chat_id
        || encrypted.payload.client_temp_id != expected.client_temp_id
        || encrypted.payload.envelope_type != expected.envelope_type
        || encrypted.payload.recipient_device_id != expected.recipient_device_id
        || encrypted.payload.sender_device_id != expected.sender_device_id
        || encrypted.payload.sender_user_id != expected.sender_user_id
    {
        return Err(CoreError::EnvelopeMismatch);
    }
    verify_disclosure(
        &encrypted.payload,
        &encrypted.report_opening_b64,
        &expected.content_commitment,
    )?;
    Ok(encrypted)
}

fn decode_and_verify_payload(
    plaintext: Vec<u8>,
    expected: &ExpectedEnvelope,
) -> Result<EncryptedPayload, CoreError> {
    let plaintext = Zeroizing::new(plaintext);
    let encrypted: EncryptedPayload =
        serde_json::from_slice(&plaintext).map_err(|_| CoreError::InvalidPayload)?;
    encrypted.payload.validate()?;
    verify_expected_payload(encrypted, expected)
}

fn parse_message(message_type: usize, ciphertext_b64: &str) -> Result<OlmMessage, CoreError> {
    let ciphertext = decode_b64(ciphertext_b64).map_err(|_| CoreError::InvalidMessage)?;
    OlmMessage::from_parts(message_type, &ciphertext).map_err(|_| CoreError::InvalidMessage)
}

fn sealed_message_json(message: OlmMessage, commitment: String, envelope_id: &str) -> Value {
    let (message_type, ciphertext) = message.to_parts();
    let ciphertext_hash: [u8; 32] = Sha256::digest(&ciphertext).into();
    json!({
        "algorithm": ALGORITHM,
        "content_commitment": commitment,
        "ciphertext_b64": STANDARD_NO_PAD.encode(ciphertext),
        "ciphertext_hash": STANDARD_NO_PAD.encode(ciphertext_hash),
        "envelope_id": envelope_id,
        "message_type": message_type,
    })
}

fn decrypted_json(encrypted: EncryptedPayload) -> Value {
    json!({
        "payload": encrypted.payload,
        "report_opening_b64": encrypted.report_opening_b64,
    })
}

fn execute(request: Request, key: &[u8; 32]) -> Result<Value, CoreError> {
    match request {
        Request::Version => Ok(json!({
            "api_version": API_VERSION,
            "algorithm": ALGORITHM,
            "vodozemac": vodozemac::VERSION,
        })),
        Request::CreateAccount {
            device_id,
            one_time_key_count,
        } => {
            if one_time_key_count == 0 || one_time_key_count > MAX_ONE_TIME_KEYS {
                return Err(CoreError::InvalidRequest);
            }
            let mut account = Account::new();
            account.generate_one_time_keys(one_time_key_count);
            account.generate_fallback_key();
            let bundle = export_key_bundle(&account, device_id)?;
            Ok(json!({
                "account_pickle": account.pickle().encrypt(key),
                "bundle": bundle,
            }))
        }
        Request::ExportUnpublishedKeys {
            account_pickle,
            device_id,
            generate_one_time_keys,
        } => {
            if generate_one_time_keys > MAX_ONE_TIME_KEYS {
                return Err(CoreError::InvalidRequest);
            }
            let mut account = load_account(&account_pickle, key)?;
            if generate_one_time_keys > 0 {
                account.generate_one_time_keys(generate_one_time_keys);
            }
            if account.fallback_key().is_empty() {
                account.generate_fallback_key();
            }
            let bundle = export_key_bundle(&account, device_id)?;
            Ok(json!({
                "account_pickle": account.pickle().encrypt(key),
                "bundle": bundle,
            }))
        }
        Request::MarkKeysPublished { account_pickle } => {
            let mut account = load_account(&account_pickle, key)?;
            account.mark_keys_as_published();
            Ok(json!({ "account_pickle": account.pickle().encrypt(key) }))
        }
        Request::VerifyKeyObject { object } => {
            verify_key_object(&object)?;
            Ok(json!({ "valid": true }))
        }
        Request::OutboundEncrypt {
            account_pickle,
            payload,
            peer_key,
        } => {
            verify_key_object(&peer_key)?;
            let account = load_account(&account_pickle, key)?;
            let peer_curve =
                Curve25519PublicKey::from_base64(&peer_key.unsigned.identity_curve25519)
                    .map_err(|_| CoreError::InvalidKey)?;
            let prekey = Curve25519PublicKey::from_base64(&peer_key.unsigned.key)
                .map_err(|_| CoreError::InvalidKey)?;
            let mut session = account
                .create_outbound_session(SessionConfig::version_1(), peer_curve, prekey)
                .map_err(|_| CoreError::InvalidKey)?;
            let envelope_id = payload.client_temp_id.clone();
            let (plaintext, commitment) = new_encrypted_payload(payload)?;
            let message = session
                .encrypt(&plaintext)
                .map_err(|_| CoreError::EncryptFailed)?;
            Ok(json!({
                "message": sealed_message_json(message, commitment, &envelope_id),
                "session_generation": 1,
                "session_id": session.session_id(),
                "session_pickle": session.pickle().encrypt(key),
            }))
        }
        Request::InboundDecrypt {
            account_pickle,
            ciphertext_b64,
            expected,
            message_type,
            peer_curve25519,
        } => {
            let mut account = load_account(&account_pickle, key)?;
            let peer_curve = Curve25519PublicKey::from_base64(&peer_curve25519)
                .map_err(|_| CoreError::InvalidKey)?;
            let message = parse_message(message_type, &ciphertext_b64)?;
            let pre_key = match message {
                OlmMessage::PreKey(ref value) => value,
                OlmMessage::Normal(_) => return Err(CoreError::InvalidMessage),
            };
            let result = account
                .create_inbound_session(SessionConfig::version_1(), peer_curve, pre_key)
                .map_err(|_| CoreError::DecryptFailed)?;
            let encrypted = decode_and_verify_payload(result.plaintext, &expected)?;
            let session = result.session;
            Ok(json!({
                "account_pickle": account.pickle().encrypt(key),
                "decrypted": decrypted_json(encrypted),
                "session_generation": 1,
                "session_id": session.session_id(),
                "session_pickle": session.pickle().encrypt(key),
            }))
        }
        Request::SessionEncrypt {
            payload,
            session_pickle,
        } => {
            let mut session = load_session(&session_pickle, key)?;
            let envelope_id = payload.client_temp_id.clone();
            let (plaintext, commitment) = new_encrypted_payload(payload)?;
            let message = session
                .encrypt(&plaintext)
                .map_err(|_| CoreError::EncryptFailed)?;
            Ok(json!({
                "message": sealed_message_json(message, commitment, &envelope_id),
                "session_id": session.session_id(),
                "session_pickle": session.pickle().encrypt(key),
            }))
        }
        Request::SessionDecrypt {
            ciphertext_b64,
            expected,
            message_type,
            session_pickle,
        } => {
            let mut session = load_session(&session_pickle, key)?;
            let message = parse_message(message_type, &ciphertext_b64)?;
            let plaintext = session
                .decrypt(&message)
                .map_err(|_| CoreError::DecryptFailed)?;
            let encrypted = decode_and_verify_payload(plaintext, &expected)?;
            Ok(json!({
                "decrypted": decrypted_json(encrypted),
                "session_id": session.session_id(),
                "session_pickle": session.pickle().encrypt(key),
            }))
        }
        Request::SealLocalCache {
            aad_b64,
            plaintext_b64,
        } => {
            let aad = decode_b64(&aad_b64).map_err(|_| CoreError::InvalidPayload)?;
            let plaintext = decode_b64(&plaintext_b64).map_err(|_| CoreError::InvalidPayload)?;
            if aad.len() > 4096 || plaintext.len() > MAX_LOCAL_CACHE_BYTES {
                return Err(CoreError::InvalidPayload);
            }
            let mut nonce = [0_u8; 24];
            OsRng.fill_bytes(&mut nonce);
            let encrypted = local_cache_cipher(key)
                .encrypt(
                    XNonce::from_slice(&nonce),
                    Payload {
                        msg: plaintext.as_slice(),
                        aad: aad.as_slice(),
                    },
                )
                .map_err(|_| CoreError::EncryptFailed)?;
            let mut sealed = Vec::with_capacity(nonce.len() + encrypted.len());
            sealed.extend_from_slice(&nonce);
            sealed.extend_from_slice(&encrypted);
            Ok(json!({ "sealed_b64": STANDARD_NO_PAD.encode(sealed) }))
        }
        Request::OpenLocalCache {
            aad_b64,
            sealed_b64,
        } => {
            let aad = decode_b64(&aad_b64).map_err(|_| CoreError::InvalidPayload)?;
            let sealed = decode_b64(&sealed_b64).map_err(|_| CoreError::InvalidPayload)?;
            if aad.len() > 4096 || sealed.len() < 40 || sealed.len() > MAX_LOCAL_CACHE_BYTES + 40 {
                return Err(CoreError::InvalidPayload);
            }
            let plaintext = Zeroizing::new(
                local_cache_cipher(key)
                    .decrypt(
                        XNonce::from_slice(&sealed[..24]),
                        Payload {
                            msg: &sealed[24..],
                            aad: aad.as_slice(),
                        },
                    )
                    .map_err(|_| CoreError::DecryptFailed)?,
            );
            Ok(json!({
                "plaintext_b64": STANDARD_NO_PAD.encode(plaintext.as_slice())
            }))
        }
        Request::VerifyDisclosure {
            body_b64,
            commitment,
            metadata,
            opening_b64,
        } => {
            let payload = CleartextPayload {
                body_b64,
                chat_id: metadata.chat_id,
                client_temp_id: metadata.client_temp_id,
                content_type: "application/octet-stream".to_owned(),
                envelope_type: metadata.envelope_type,
                recipient_device_id: metadata.recipient_device_id,
                sender_device_id: metadata.sender_device_id,
                sender_user_id: metadata.sender_user_id,
                sent_at_ms: 0,
            };
            verify_disclosure(&payload, &opening_b64, &commitment)?;
            Ok(json!({ "valid": true }))
        }
    }
}

fn response_json(result: Result<Value, CoreError>) -> String {
    let value = match result {
        Ok(result) => json!({ "ok": true, "result": result }),
        Err(error) => json!({ "ok": false, "error": { "code": error.code() } }),
    };
    serde_json::to_string(&value)
        .unwrap_or_else(|_| r#"{"ok":false,"error":{"code":"internal_error"}}"#.to_owned())
}

fn execute_bytes(request: &[u8], storage_key: &[u8]) -> String {
    if request.len() > MAX_REQUEST_BYTES {
        return response_json(Err(CoreError::RequestTooLarge));
    }
    if storage_key.len() != 32 {
        return response_json(Err(CoreError::InvalidStorageKey));
    }
    let mut key = Zeroizing::new([0_u8; 32]);
    key.copy_from_slice(storage_key);
    let request = serde_json::from_slice::<Request>(request).map_err(|_| CoreError::InvalidRequest);
    response_json(request.and_then(|request| execute(request, &key)))
}

/// Execute a bounded JSON request through a panic-safe C ABI.
///
/// # Safety
/// `request` must point to `request_len` readable bytes and `storage_key` must
/// point to `storage_key_len` readable bytes for this synchronous call.
#[no_mangle]
pub unsafe extern "C" fn nexus_e2ee_call(
    request: *const u8,
    request_len: usize,
    storage_key: *const u8,
    storage_key_len: usize,
) -> *mut c_char {
    let output = catch_unwind(AssertUnwindSafe(|| {
        if request.is_null() || storage_key.is_null() {
            return response_json(Err(CoreError::InvalidRequest));
        }
        if request_len > MAX_REQUEST_BYTES {
            return response_json(Err(CoreError::RequestTooLarge));
        }
        // SAFETY: pointer lifetime and lengths are part of the C ABI contract.
        let request = unsafe { slice::from_raw_parts(request, request_len) };
        // SAFETY: pointer lifetime and lengths are part of the C ABI contract.
        let storage_key = unsafe { slice::from_raw_parts(storage_key, storage_key_len) };
        execute_bytes(request, storage_key)
    }))
    .unwrap_or_else(|_| response_json(Err(CoreError::Internal)));

    CString::new(output)
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

/// Release a string returned by [`nexus_e2ee_call`].
///
/// # Safety
/// `value` must be NULL or a live pointer returned by [`nexus_e2ee_call`].
#[no_mangle]
pub unsafe extern "C" fn nexus_e2ee_string_free(value: *mut c_char) {
    if !value.is_null() {
        // SAFETY: required by this function's public contract.
        drop(unsafe { CString::from_raw(value) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(byte: u8) -> [u8; 32] {
        [byte; 32]
    }

    fn payload(
        id: &str,
        sender: &str,
        sender_device: &str,
        recipient: &str,
        text: &str,
    ) -> CleartextPayload {
        CleartextPayload {
            body_b64: STANDARD_NO_PAD.encode(text.as_bytes()),
            chat_id: "chat-1".to_owned(),
            client_temp_id: id.to_owned(),
            content_type: "text/plain; charset=utf-8".to_owned(),
            envelope_type: "message".to_owned(),
            recipient_device_id: recipient.to_owned(),
            sender_device_id: sender_device.to_owned(),
            sender_user_id: sender.to_owned(),
            sent_at_ms: 1_720_000_000_000,
        }
    }

    fn create_account(device_id: &str, key: &[u8; 32]) -> Value {
        execute(
            Request::CreateAccount {
                device_id: device_id.to_owned(),
                one_time_key_count: 4,
            },
            key,
        )
        .unwrap()
    }

    fn peer_otk(account: &Value) -> SignedKeyObject {
        serde_json::from_value(account["bundle"]["one_time_keys"][0].clone()).unwrap()
    }

    fn expected_from(payload: &CleartextPayload, message: &Value) -> ExpectedEnvelope {
        ExpectedEnvelope {
            chat_id: payload.chat_id.clone(),
            client_temp_id: payload.client_temp_id.clone(),
            content_commitment: message["content_commitment"].as_str().unwrap().to_owned(),
            envelope_type: payload.envelope_type.clone(),
            recipient_device_id: payload.recipient_device_id.clone(),
            sender_device_id: payload.sender_device_id.clone(),
            sender_user_id: payload.sender_user_id.clone(),
        }
    }

    #[test]
    fn c_abi_version_probe_is_bounded_owned_and_releasable() {
        let request = br#"{"op":"version"}"#;
        let storage_key = key(0);
        // SAFETY: both byte slices stay alive for the complete synchronous C
        // call and the returned string is released exactly once below.
        let response_pointer = unsafe {
            nexus_e2ee_call(
                request.as_ptr(),
                request.len(),
                storage_key.as_ptr(),
                storage_key.len(),
            )
        };
        assert!(!response_pointer.is_null());
        // SAFETY: a successful nexus_e2ee_call always returns a NUL-terminated
        // CString allocated by the core.
        let response = unsafe { std::ffi::CStr::from_ptr(response_pointer) }
            .to_str()
            .unwrap();
        assert!(response.contains(r#""api_version":2"#));
        assert!(response.contains(r#""algorithm":"vodozemac_olm_v1""#));
        // SAFETY: this pointer is live and came from nexus_e2ee_call above.
        unsafe { nexus_e2ee_string_free(response_pointer) };

        // A malformed Swift/FFI caller receives a structured failure rather
        // than a crash or an unbounded read.
        // SAFETY: NULL is explicitly accepted and checked by the C ABI.
        let null_response = unsafe {
            nexus_e2ee_call(std::ptr::null(), 0, storage_key.as_ptr(), storage_key.len())
        };
        assert!(!null_response.is_null());
        // SAFETY: same ownership contract as the successful call.
        let null_text = unsafe { std::ffi::CStr::from_ptr(null_response) }
            .to_str()
            .unwrap();
        assert!(null_text.contains("invalid_request"));
        // SAFETY: this pointer is live and came from nexus_e2ee_call above.
        unsafe { nexus_e2ee_string_free(null_response) };
    }

    #[test]
    fn signed_key_objects_verify_and_tampering_fails() {
        let account = create_account("ios-b", &key(1));
        let mut object = peer_otk(&account);
        verify_key_object(&object).unwrap();
        object.unsigned.device_id = "attacker-device".to_owned();
        assert!(matches!(
            verify_key_object(&object),
            Err(CoreError::InvalidKeySignature)
        ));
    }

    #[test]
    fn disclosure_vector_accepts_exact_data_only() {
        let original = payload("tmp-1", "alice", "android-a", "ios-b", "evidence");
        let opening = [0xA5_u8; 32];
        let commitment = STANDARD_NO_PAD.encode(report_commitment(&original, &opening).unwrap());
        let opening_b64 = STANDARD_NO_PAD.encode(opening);
        verify_disclosure(&original, &opening_b64, &commitment).unwrap();

        let mut changed_plaintext = original.clone();
        changed_plaintext.body_b64 = STANDARD_NO_PAD.encode(b"forged");
        assert!(verify_disclosure(&changed_plaintext, &opening_b64, &commitment).is_err());

        let changed_opening = STANDARD_NO_PAD.encode([0xA4_u8; 32]);
        assert!(verify_disclosure(&original, &changed_opening, &commitment).is_err());

        let mut changed_metadata = original.clone();
        changed_metadata.chat_id = "chat-2".to_owned();
        assert!(verify_disclosure(&changed_metadata, &opening_b64, &commitment).is_err());
    }

    #[test]
    fn two_devices_exchange_and_survive_restart() {
        let alice_key = key(7);
        let bob_key = key(9);
        let alice = create_account("android-a", &alice_key);
        let bob = create_account("ios-b", &bob_key);
        let first_payload = payload("m1", "alice", "android-a", "ios-b", "hello from Android");
        let first = execute(
            Request::OutboundEncrypt {
                account_pickle: alice["account_pickle"].as_str().unwrap().to_owned(),
                payload: first_payload.clone(),
                peer_key: peer_otk(&bob),
            },
            &alice_key,
        )
        .unwrap();
        let expected = expected_from(&first_payload, &first["message"]);
        let inbound = execute(
            Request::InboundDecrypt {
                account_pickle: bob["account_pickle"].as_str().unwrap().to_owned(),
                ciphertext_b64: first["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected,
                message_type: first["message"]["message_type"].as_u64().unwrap() as usize,
                peer_curve25519: alice["bundle"]["identity_key"]["curve25519"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
            },
            &bob_key,
        )
        .unwrap();
        assert_eq!(inbound["decrypted"]["payload"]["client_temp_id"], "m1");

        let reply_payload = payload("m2", "bob", "ios-b", "android-a", "hello from iOS");
        let reply = execute(
            Request::SessionEncrypt {
                payload: reply_payload.clone(),
                session_pickle: inbound["session_pickle"].as_str().unwrap().to_owned(),
            },
            &bob_key,
        )
        .unwrap();
        let decrypted = execute(
            Request::SessionDecrypt {
                ciphertext_b64: reply["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected: expected_from(&reply_payload, &reply["message"]),
                message_type: reply["message"]["message_type"].as_u64().unwrap() as usize,
                session_pickle: first["session_pickle"].as_str().unwrap().to_owned(),
            },
            &alice_key,
        )
        .unwrap();
        let body = decode_b64(
            decrypted["decrypted"]["payload"]["body_b64"]
                .as_str()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(&*body, b"hello from iOS");
    }

    /// Platform-neutral protocol vectors consumed by the Rust suite and the
    /// iOS XCTest target. Android and iOS must build this exact locked core;
    /// platform-specific cryptography or wire-format forks are forbidden.
    #[test]
    fn android_ios_v2_interop_vectors_cover_identity_ratchet_and_failures() {
        let vectors: Value =
            serde_json::from_str(include_str!("../interop_vectors/android_ios_v2.json")).unwrap();
        assert_eq!(vectors["schema"], "nexus-e2ee-android-ios-v2");
        assert_eq!(vectors["protocol"]["api_version"], API_VERSION);
        assert_eq!(vectors["protocol"]["algorithm"], ALGORITHM);

        fn vector_key(actor: &Value) -> [u8; 32] {
            hex::decode(actor["storage_key_hex"].as_str().unwrap())
                .unwrap()
                .try_into()
                .unwrap()
        }

        fn vector_payload(
            vectors: &Value,
            message_index: usize,
            sender: &Value,
            recipient: &Value,
        ) -> CleartextPayload {
            let message = &vectors["messages"][message_index];
            CleartextPayload {
                body_b64: STANDARD_NO_PAD.encode(message["body_utf8"].as_str().unwrap().as_bytes()),
                chat_id: vectors["chat_id"].as_str().unwrap().to_owned(),
                client_temp_id: message["client_temp_id"].as_str().unwrap().to_owned(),
                content_type: "text/plain; charset=utf-8".to_owned(),
                envelope_type: "message".to_owned(),
                recipient_device_id: recipient["server_device_id"].as_str().unwrap().to_owned(),
                sender_device_id: sender["server_device_id"].as_str().unwrap().to_owned(),
                sender_user_id: sender["user_id"].as_str().unwrap().to_owned(),
                sent_at_ms: message["sent_at_ms"].as_i64().unwrap(),
            }
        }

        let android_vector = &vectors["actors"]["android"];
        let ios_vector = &vectors["actors"]["ios"];
        let android_key = vector_key(android_vector);
        let ios_key = vector_key(ios_vector);
        let android = create_account(
            android_vector["registration_id"].as_str().unwrap(),
            &android_key,
        );
        let ios = create_account(ios_vector["registration_id"].as_str().unwrap(), &ios_key);

        // Signed identity/prekey objects are portable and verification rejects
        // any identity mutation before an Olm session is created.
        let mut tampered_key = peer_otk(&ios);
        tampered_key.unsigned.device_id = "attacker-registration".to_owned();
        assert_eq!(
            verify_key_object(&tampered_key).unwrap_err().code(),
            vectors["expected_failures"]["tampered_identity_signature"]
                .as_str()
                .unwrap()
        );

        let android_to_ios = vector_payload(&vectors, 0, android_vector, ios_vector);
        let first = execute(
            Request::OutboundEncrypt {
                account_pickle: android["account_pickle"].as_str().unwrap().to_owned(),
                payload: android_to_ios.clone(),
                peer_key: peer_otk(&ios),
            },
            &android_key,
        )
        .unwrap();

        let inbound = execute(
            Request::InboundDecrypt {
                account_pickle: ios["account_pickle"].as_str().unwrap().to_owned(),
                ciphertext_b64: first["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected: expected_from(&android_to_ios, &first["message"]),
                message_type: first["message"]["message_type"].as_u64().unwrap() as usize,
                peer_curve25519: android["bundle"]["identity_key"]["curve25519"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
            },
            &ios_key,
        )
        .unwrap();
        assert_eq!(
            decode_b64(
                inbound["decrypted"]["payload"]["body_b64"]
                    .as_str()
                    .unwrap()
            )
            .unwrap()
            .as_slice(),
            vectors["messages"][0]["body_utf8"]
                .as_str()
                .unwrap()
                .as_bytes()
        );

        // The persisted session pickles are directly interchangeable: iOS
        // advances the receive ratchet and sends a normal Olm reply that the
        // Android-side pickle decrypts after a simulated process restart.
        let ios_to_android = vector_payload(&vectors, 1, ios_vector, android_vector);
        let reply = execute(
            Request::SessionEncrypt {
                payload: ios_to_android.clone(),
                session_pickle: inbound["session_pickle"].as_str().unwrap().to_owned(),
            },
            &ios_key,
        )
        .unwrap();
        let reply_decrypted = execute(
            Request::SessionDecrypt {
                ciphertext_b64: reply["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected: expected_from(&ios_to_android, &reply["message"]),
                message_type: reply["message"]["message_type"].as_u64().unwrap() as usize,
                session_pickle: first["session_pickle"].as_str().unwrap().to_owned(),
            },
            &android_key,
        )
        .unwrap();
        assert_eq!(
            decode_b64(
                reply_decrypted["decrypted"]["payload"]["body_b64"]
                    .as_str()
                    .unwrap()
            )
            .unwrap()
            .as_slice(),
            vectors["messages"][1]["body_utf8"]
                .as_str()
                .unwrap()
                .as_bytes()
        );

        let wrong_key_error =
            match load_account(android["account_pickle"].as_str().unwrap(), &ios_key) {
                Ok(_) => panic!("wrong iOS storage key opened an Android pickle"),
                Err(error) => error,
            };
        assert_eq!(
            wrong_key_error.code(),
            vectors["expected_failures"]["wrong_storage_key"]
                .as_str()
                .unwrap()
        );

        let mut mismatched = expected_from(&android_to_ios, &first["message"]);
        mismatched.chat_id = "44444444-4444-4444-8444-444444444444".to_owned();
        let mismatch_error = execute(
            Request::InboundDecrypt {
                account_pickle: ios["account_pickle"].as_str().unwrap().to_owned(),
                ciphertext_b64: first["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected: mismatched,
                message_type: first["message"]["message_type"].as_u64().unwrap() as usize,
                peer_curve25519: android["bundle"]["identity_key"]["curve25519"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
            },
            &ios_key,
        )
        .unwrap_err();
        assert_eq!(
            mismatch_error.code(),
            vectors["expected_failures"]["metadata_mismatch"]
                .as_str()
                .unwrap()
        );

        let replay_error = execute(
            Request::SessionDecrypt {
                ciphertext_b64: first["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected: expected_from(&android_to_ios, &first["message"]),
                message_type: first["message"]["message_type"].as_u64().unwrap() as usize,
                session_pickle: inbound["session_pickle"].as_str().unwrap().to_owned(),
            },
            &ios_key,
        )
        .unwrap_err();
        assert_eq!(
            replay_error.code(),
            vectors["expected_failures"]["replay_after_ratchet_persist"]
                .as_str()
                .unwrap()
        );

        // Publishing then refilling rotates the one-time-key material without
        // changing the long-lived, pinned identity keys.
        let marked = execute(
            Request::MarkKeysPublished {
                account_pickle: ios["account_pickle"].as_str().unwrap().to_owned(),
            },
            &ios_key,
        )
        .unwrap();
        let refill_count = vectors["key_lifecycle"]["refill_one_time_keys"]
            .as_u64()
            .unwrap() as usize;
        let refilled = execute(
            Request::ExportUnpublishedKeys {
                account_pickle: marked["account_pickle"].as_str().unwrap().to_owned(),
                device_id: ios_vector["registration_id"].as_str().unwrap().to_owned(),
                generate_one_time_keys: refill_count,
            },
            &ios_key,
        )
        .unwrap();
        assert_eq!(
            refilled["bundle"]["one_time_keys"]
                .as_array()
                .unwrap()
                .len(),
            refill_count
        );
        assert_eq!(
            refilled["bundle"]["identity_key"],
            ios["bundle"]["identity_key"]
        );
        assert_ne!(
            refilled["bundle"]["one_time_keys"][0]["key"],
            ios["bundle"]["one_time_keys"][0]["key"]
        );
    }

    #[test]
    fn decrypted_outer_metadata_mismatch_is_rejected() {
        let alice_key = key(3);
        let bob_key = key(4);
        let alice = create_account("android-a", &alice_key);
        let bob = create_account("ios-b", &bob_key);
        let first_payload = payload("m1", "alice", "android-a", "ios-b", "bound");
        let first = execute(
            Request::OutboundEncrypt {
                account_pickle: alice["account_pickle"].as_str().unwrap().to_owned(),
                payload: first_payload.clone(),
                peer_key: peer_otk(&bob),
            },
            &alice_key,
        )
        .unwrap();
        let mut expected = expected_from(&first_payload, &first["message"]);
        expected.chat_id = "other-chat".to_owned();
        let result = execute(
            Request::InboundDecrypt {
                account_pickle: bob["account_pickle"].as_str().unwrap().to_owned(),
                ciphertext_b64: first["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected,
                message_type: first["message"]["message_type"].as_u64().unwrap() as usize,
                peer_curve25519: alice["bundle"]["identity_key"]["curve25519"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
            },
            &bob_key,
        );
        assert!(matches!(result, Err(CoreError::EnvelopeMismatch)));
    }

    #[test]
    fn replay_is_rejected_after_latest_pickle_is_persisted() {
        let alice_key = key(11);
        let bob_key = key(12);
        let alice = create_account("android-a", &alice_key);
        let bob = create_account("ios-b", &bob_key);
        let first_payload = payload("m1", "alice", "android-a", "ios-b", "one time");
        let first = execute(
            Request::OutboundEncrypt {
                account_pickle: alice["account_pickle"].as_str().unwrap().to_owned(),
                payload: first_payload.clone(),
                peer_key: peer_otk(&bob),
            },
            &alice_key,
        )
        .unwrap();
        let inbound = execute(
            Request::InboundDecrypt {
                account_pickle: bob["account_pickle"].as_str().unwrap().to_owned(),
                ciphertext_b64: first["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected: expected_from(&first_payload, &first["message"]),
                message_type: first["message"]["message_type"].as_u64().unwrap() as usize,
                peer_curve25519: alice["bundle"]["identity_key"]["curve25519"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
            },
            &bob_key,
        )
        .unwrap();
        let replay = execute(
            Request::SessionDecrypt {
                ciphertext_b64: first["message"]["ciphertext_b64"]
                    .as_str()
                    .unwrap()
                    .to_owned(),
                expected: expected_from(&first_payload, &first["message"]),
                message_type: first["message"]["message_type"].as_u64().unwrap() as usize,
                session_pickle: inbound["session_pickle"].as_str().unwrap().to_owned(),
            },
            &bob_key,
        );
        assert!(matches!(replay, Err(CoreError::DecryptFailed)));
    }

    #[test]
    fn server_recipient_uuid_is_independent_from_signed_registration_id() {
        let alice_key = key(21);
        let bob_key = key(22);
        let alice = create_account("101", &alice_key);
        let bob = create_account("202", &bob_key);
        let clear = payload(
            "uuid-bound",
            "alice-user-uuid",
            "alice-server-device-uuid",
            "bob-server-device-uuid",
            "hello",
        );
        let result = execute(
            Request::OutboundEncrypt {
                account_pickle: alice["account_pickle"].as_str().unwrap().to_owned(),
                payload: clear,
                peer_key: peer_otk(&bob),
            },
            &alice_key,
        );
        assert!(result.is_ok());
    }

    #[test]
    fn local_cache_aead_binds_key_aad_and_ciphertext() {
        let storage_key = key(31);
        let aad = STANDARD_NO_PAD.encode(b"user/chat/envelope");
        let plaintext = STANDARD_NO_PAD.encode(b"verified plaintext cache");
        let sealed = execute(
            Request::SealLocalCache {
                aad_b64: aad.clone(),
                plaintext_b64: plaintext.clone(),
            },
            &storage_key,
        )
        .unwrap()["sealed_b64"]
            .as_str()
            .unwrap()
            .to_owned();

        let opened = execute(
            Request::OpenLocalCache {
                aad_b64: aad.clone(),
                sealed_b64: sealed.clone(),
            },
            &storage_key,
        )
        .unwrap();
        assert_eq!(opened["plaintext_b64"], plaintext);

        let wrong_aad = execute(
            Request::OpenLocalCache {
                aad_b64: STANDARD_NO_PAD.encode(b"other-envelope"),
                sealed_b64: sealed.clone(),
            },
            &storage_key,
        );
        assert!(matches!(wrong_aad, Err(CoreError::DecryptFailed)));

        let wrong_key = execute(
            Request::OpenLocalCache {
                aad_b64: aad.clone(),
                sealed_b64: sealed.clone(),
            },
            &key(32),
        );
        assert!(matches!(wrong_key, Err(CoreError::DecryptFailed)));

        let mut tampered = STANDARD_NO_PAD.decode(sealed).unwrap();
        let last = tampered.len() - 1;
        tampered[last] ^= 1;
        let tampered_result = execute(
            Request::OpenLocalCache {
                aad_b64: aad,
                sealed_b64: STANDARD_NO_PAD.encode(tampered),
            },
            &storage_key,
        );
        assert!(matches!(tampered_result, Err(CoreError::DecryptFailed)));
    }

    #[test]
    fn wrong_storage_key_and_oversized_input_fail_closed() {
        let account = create_account("android-a", &key(1));
        assert!(matches!(
            load_account(account["account_pickle"].as_str().unwrap(), &key(2)),
            Err(CoreError::InvalidPickle)
        ));
        let output = execute_bytes(&vec![b'x'; MAX_REQUEST_BYTES + 1], &key(1));
        assert!(output.contains("request_too_large"));
    }
}
