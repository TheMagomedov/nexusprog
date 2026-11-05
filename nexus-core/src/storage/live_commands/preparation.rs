//! Durable, nonconsuming input escrow before asynchronous native conversion.
//! An abandoned/failed conversion retains its original payload and owned media.
use super::*;

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Prepare {
    #[serde(rename = "operationID")]
    pub operation_id: String,
    pub scope: Scope,
    #[serde(deserialize_with = "nullable")]
    pub draft: Option<DraftWitness>,
    #[serde(deserialize_with = "nullable")]
    pub consumption_projection_base64: Option<String>,
    pub input_fingerprint: String,
    pub codec: String,
    pub payload_base64: String,
    pub media: Vec<MediaSource>,
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Prepared {
    context: DraftContext,
    #[serde(rename = "sourceID")]
    source_id: String,
    source_epoch: String,
    request: Prepare,
    fingerprint: String,
    leases: Vec<MediaLease>,
}
impl LiveCommandRepository {
    pub fn prepare(&mut self, request: &Prepare) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            validate(request)?;
            let fingerprint =
                preparation_fingerprint(&self.context, &self.source, &self.epoch, request)?;
            if let Some(prepared) = read(&self.connection, &request.operation_id)? {
                if prepared.fingerprint != fingerprint {
                    return Err(Error::Conflict);
                }
                verify_leases(&self.media_path, &prepared.leases)?;
                return value(&self.connection, &prepared);
            }
            if read_command(&self.connection, &request.operation_id)?.is_some() {
                return Err(Error::Conflict);
            }
            let leases = stage_media(&self.media_path, &request.media)?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            if let Some(w) = &request.draft {
                let (saved, consumed) =
                    find_draft(&tx, &w.scope.key()?, &w.editor_id, w.generation)?
                        .ok_or(Error::StaleDraft)?;
                if &saved.witness != w {
                    return Err(Error::StaleDraft);
                }
                if consumed.is_some() {
                    return Err(Error::AlreadyConsumed);
                }
            }
            register_resources(&tx, &leases)?;
            let prepared = Prepared {
                context: self.context.clone(),
                source_id: self.source.clone(),
                source_epoch: self.epoch.clone(),
                request: request.clone(),
                fingerprint,
                leases,
            };
            let bytes = encode(&prepared)?;
            tx.execute(
                "INSERT INTO preparations VALUES(?1,?2,?3,?4)",
                params![
                    request.operation_id,
                    prepared.fingerprint,
                    bytes,
                    hash(&bytes)
                ],
            )?;
            let result = value(&tx, &prepared)?;
            tx.commit()?;
            Ok(result)
        })();
        self.finish(result)
    }
    pub fn preparation(&mut self, operation_id: &str) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            identifier(operation_id)?;
            let prepared = read(&self.connection, operation_id)?.ok_or(Error::NotFound)?;
            verify_leases(&self.media_path, &prepared.leases)?;
            value(&self.connection, &prepared)
        })();
        self.finish(result)
    }
    pub fn preparations(&mut self, after: Option<&str>) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            if let Some(after) = after {
                identifier(after)?;
            }
            let mut stmt=self.connection.prepare("SELECT operation_id FROM preparations p WHERE NOT EXISTS(SELECT 1 FROM commands c WHERE c.operation_id=p.operation_id) AND (?1 IS NULL OR operation_id>?1) ORDER BY operation_id LIMIT 201")?;
            let ids = stmt
                .query_map([after], |r| r.get::<_, String>(0))?
                .collect::<std::result::Result<Vec<_>, _>>()?;
            let mut values = Vec::new();
            let mut bytes = 0;
            let mut last = None;
            let mut next = None;
            for id in ids {
                let prepared = read(&self.connection, &id)?.ok_or(Error::InvalidDatabase)?;
                verify_leases(&self.media_path, &prepared.leases)?;
                let v = value(&self.connection, &prepared)?;
                let n = v.to_string().len();
                if values.len() == 200 || (!values.is_empty() && bytes + n > 64 * 1024 * 1024) {
                    next = last;
                    break;
                }
                bytes += n;
                last = Some(id);
                values.push(v);
            }
            Ok(json!({"preparations":values,"nextOperationID":next}))
        })();
        self.finish(result)
    }
}
fn validate(r: &Prepare) -> Result<()> {
    identifier(&r.operation_id)?;
    r.scope.validate()?;
    if !is_hash(&r.input_fingerprint)
        || r.codec != "nexus.native.enqueue.prepare.v1"
        || decode_base64(&r.payload_base64)?.is_empty()
        || r.media.len() > MAX_MEDIA
    {
        return Err(Error::InvalidInput);
    }
    match (&r.draft, &r.consumption_projection_base64) {
        (Some(w), Some(snapshot)) => {
            if w.scope != r.scope
                || w.generation < 0
                || w.revision < 1
                || !is_hash(&w.snapshot_hash)
            {
                return Err(Error::InvalidInput);
            }
            identifier(&w.editor_id)?;
            identifier(&w.draft_id)?;
            decode_base64(snapshot)?;
        }
        (None, None) => {}
        _ => return Err(Error::InvalidInput),
    }
    let mut ids = BTreeSet::new();
    for m in &r.media {
        identifier(&m.resource_id)?;
        if !ids.insert(&m.resource_id) || m.size < 0 || !Path::new(&m.source_path).is_absolute() {
            return Err(Error::InvalidInput);
        }
    }
    encode(r)?;
    Ok(())
}
fn preparation_fingerprint(
    context: &DraftContext,
    source: &str,
    epoch: &str,
    request: &Prepare,
) -> Result<String> {
    Ok(hash(&encode(&json!([
        "NXC1.preparation.v1",
        context,
        source,
        epoch,
        request
    ]))?))
}
fn read(c: &Connection, id: &str) -> Result<Option<Prepared>> {
    let row: Option<(String, Vec<u8>, String)> = c
        .query_row(
            "SELECT fingerprint,payload,payload_hash FROM preparations WHERE operation_id=?1",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()?;
    let Some((fingerprint, bytes, digest)) = row else {
        return Ok(None);
    };
    if hash(&bytes) != digest {
        return Err(Error::InvalidDatabase);
    }
    let p: Prepared = parse(&bytes).map_err(|_| Error::InvalidDatabase)?;
    validate(&p.request).map_err(|_| Error::InvalidDatabase)?;
    if p.request.operation_id != id
        || p.fingerprint != fingerprint
        || preparation_fingerprint(&p.context, &p.source_id, &p.source_epoch, &p.request)?
            != fingerprint
        || p.leases.len() != p.request.media.len()
    {
        return Err(Error::InvalidDatabase);
    }
    for (source, lease) in p.request.media.iter().zip(&p.leases) {
        if source.resource_id != lease.resource_id || source.size != lease.size {
            return Err(Error::InvalidDatabase);
        }
        let registered: Option<(String, i64, String)> = c
            .query_row(
                "SELECT digest,size,owned_path FROM resources WHERE resource_id=?1",
                [&lease.resource_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?;
        if registered != Some((lease.sha256.clone(), lease.size, lease.owned_path.clone())) {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(Some(p))
}
fn value(c: &Connection, p: &Prepared) -> Result<Value> {
    let admitted: bool = c.query_row(
        "SELECT EXISTS(SELECT 1 FROM commands WHERE operation_id=?1)",
        [&p.request.operation_id],
        |r| r.get(0),
    )?;
    Ok(
        json!({"operationID":p.request.operation_id,"fingerprint":p.fingerprint,"inputFingerprint":p.request.input_fingerprint,"scope":p.request.scope,"draft":p.request.draft,"consumptionProjectionBase64":p.request.consumption_projection_base64,"codec":p.request.codec,"payloadBase64":p.request.payload_base64,"leases":p.leases,"admitted":admitted}),
    )
}
pub(super) fn validate_command_preparation(c: &Connection, r: &Admit) -> Result<()> {
    match (read(c, &r.operation_id)?, &r.preparation_fingerprint) {
        (None, None) => Ok(()),
        (Some(p), Some(fingerprint))
            if p.fingerprint == *fingerprint
                && p.request.scope == r.scope
                && p.request.draft == r.draft
                && p.request.consumption_projection_base64 == r.consumption_projection_base64 =>
        {
            Ok(())
        }
        _ => Err(Error::Conflict),
    }
}
pub(super) fn validate_preparations(
    c: &Connection,
    context: &DraftContext,
    source: &str,
    epoch: &str,
    media_path: &Path,
) -> Result<BTreeSet<String>> {
    let ids = c
        .prepare("SELECT operation_id FROM preparations")?
        .query_map([], |r| r.get::<_, String>(0))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    let mut resources = BTreeSet::new();
    for id in ids {
        let prepared = read(c, &id)?.ok_or(Error::InvalidDatabase)?;
        if &prepared.context != context
            || prepared.source_id != source
            || prepared.source_epoch != epoch
        {
            return Err(Error::InvalidDatabase);
        }
        verify_leases(media_path, &prepared.leases)?;
        if let Some(w) = &prepared.request.draft {
            let (draft, _) = draft_by_revision(c, w.revision)?;
            if &draft.witness != w {
                return Err(Error::InvalidDatabase);
            }
        }
        for lease in prepared.leases {
            resources.insert(lease.resource_id);
        }
    }
    Ok(resources)
}
