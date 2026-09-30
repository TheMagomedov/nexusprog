import Foundation
import NexusDomain
import Security
import Testing
@testable import NexusSecurity

@Suite("Legacy Flutter credential migration")
struct LegacyFlutterCredentialMigrationTests {
    private let migrationDate = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("No visible rows leaves the marker unset so a later launch retries")
    func noRowsRemainRetryable() async throws {
        let backing = MigrationKeychainBacking()
        let vault = makeVault(backing)

        let first = try await vault.migrateLegacyFlutterValuesIfNeeded()
        #expect(first == CredentialMigrationReport(
            migratedAccountCount: 0,
            migratedPendingChallenge: false,
            foundLegacyCredentials: false
        ))
        #expect(backing.nativeString(MigrationKey.marker) == nil)

        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("late")])
        )
        let retry = try await vault.migrateLegacyFlutterValuesIfNeeded()
        #expect(retry.migratedAccountCount == 1)
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
    }

    @Test("An authoritative zero-account container is marked without guessing")
    func zeroAccounts() async throws {
        let backing = MigrationKeychainBacking()
        let empty = try encodeAccounts([])
        backing.seedLegacy(key: MigrationKey.accounts, data: empty)
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: empty,
            service: "duplicate.fixture"
        )
        let legacyBefore = backing.snapshot().legacy

        let report = try await makeVault(backing)
            .migrateLegacyFlutterValuesIfNeeded()

        #expect(report == CredentialMigrationReport(
            migratedAccountCount: 0,
            migratedPendingChallenge: false,
            foundLegacyCredentials: true
        ))
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
        #expect(backing.snapshot().legacy == legacyBefore)
    }

    @Test("Standalone legacy pair keeps the provisional recovery path")
    func standalonePairRecovery() async throws {
        let backing = MigrationKeychainBacking()
        let pair = fixturePair("standalone")
        backing.seedLegacy(
            key: MigrationKey.access,
            data: Data(pair.accessToken.utf8)
        )
        backing.seedLegacy(
            key: MigrationKey.refresh,
            data: Data(pair.refreshToken.utf8)
        )
        let legacyBefore = backing.snapshot().legacy
        let vault = makeVault(backing)

        let report = try await vault.migrateLegacyFlutterValuesIfNeeded()

        let provisional = AccountID("legacy-active")
        #expect(report.migratedAccountCount == 1)
        #expect(try await vault.activeAccountID() == provisional)
        #expect(try await vault.tokenPair(for: provisional) == pair)
        #expect(backing.snapshot().legacy == legacyBefore)
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
    }

    @Test("One account, active owner and pending challenge migrate together")
    func oneAccountAndActiveOwner() async throws {
        let backing = MigrationKeychainBacking()
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("one")])
        )
        backing.seedLegacy(
            key: MigrationKey.active,
            data: Data("one".utf8)
        )
        backing.seedLegacy(
            key: MigrationKey.pending,
            data: try JSONSerialization.data(withJSONObject: [
                "email": "fixture@example.test",
                "isLogin": true,
                "expiresAt": "2027-02-01T00:00:00Z",
            ])
        )

        let vault = makeVault(backing)
        let report = try await vault.migrateLegacyFlutterValuesIfNeeded()

        #expect(report.migratedAccountCount == 1)
        #expect(report.migratedPendingChallenge)
        #expect(try await vault.accounts().map(\.accountID) == [AccountID("one")])
        #expect(try await vault.activeAccountID() == AccountID("one"))
        #expect(try await vault.tokenPair(for: AccountID("one"))
            == fixturePair("one"))
        #expect(try await vault.pendingChallenge()?.email
            == "fixture@example.test")
    }

    @Test("The canonical three-account maximum migrates without truncation")
    func threeAccounts() async throws {
        let backing = MigrationKeychainBacking()
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([
                fixtureAccount("one"),
                fixtureAccount("two"),
                fixtureAccount("three"),
            ])
        )
        backing.seedLegacy(
            key: MigrationKey.active,
            data: Data("three".utf8)
        )
        let vault = makeVault(backing)

        let report = try await vault.migrateLegacyFlutterValuesIfNeeded()

        #expect(report.migratedAccountCount == 3)
        #expect(try await vault.accounts().map(\.accountID) == [
            AccountID("one"), AccountID("three"), AccountID("two"),
        ])
        #expect(try await vault.activeAccountID() == AccountID("three"))
        for id in ["one", "two", "three"] {
            #expect(try await vault.tokenPair(for: AccountID(id))
                == fixturePair(id))
        }
    }

    @Test("A caller cannot expand the retained Flutter three-account contract")
    func sourceOwnedAccountLimit() async throws {
        let backing = MigrationKeychainBacking()
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([
                fixtureAccount("one"),
                fixtureAccount("two"),
                fixtureAccount("three"),
                fixtureAccount("four"),
            ])
        )
        let before = backing.snapshot()

        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await makeVault(backing)
                .migrateLegacyFlutterValuesIfNeeded(maxAccounts: 99)
        }

        #expect(backing.snapshot() == before)
    }

    @Test("Native and legacy accounts share stable addedAt and ID ordering")
    func nativeLegacyMergeOrder() async throws {
        let backing = MigrationKeychainBacking()
        let vault = makeVault(backing)
        let tiedDate = Date(timeIntervalSince1970: 1_767_225_600)
        let nativeTied = storedAccount("z-native", addedAt: tiedDate)
        let nativeLater = storedAccount(
            "native-later",
            addedAt: tiedDate.addingTimeInterval(3_600)
        )
        for account in [nativeLater, nativeTied] {
            try await vault.save(account)
            try await vault.save(
                fixturePair(account.accountID.rawValue),
                for: account.accountID
            )
        }
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("a-legacy")])
        )

        let report = try await vault.migrateLegacyFlutterValuesIfNeeded()

        #expect(report.migratedAccountCount == 1)
        #expect(try await vault.accounts().map(\.accountID) == [
            AccountID("a-legacy"),
            AccountID("z-native"),
            AccountID("native-later"),
        ])
        #expect(try await vault.tokenPair(for: nativeTied.accountID)
            == fixturePair("z-native"))
        #expect(try await vault.tokenPair(for: nativeLater.accountID)
            == fixturePair("native-later"))
    }

    @Test("Malformed legacy cannot mutate native A/B or its active owner")
    func malformedPayloadIsPreflighted() async throws {
        let backing = MigrationKeychainBacking()
        let vault = makeVault(backing)
        try await seedNativeAccounts(vault)
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: Data("not-json".utf8)
        )
        let before = backing.snapshot()

        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
        }

        #expect(backing.snapshot() == before)
        #expect(try await vault.activeAccountID() == AccountID("native-a"))
        #expect(try await vault.tokenPair(for: AccountID("native-a"))
            == fixturePair("native-a"))
        #expect(try await vault.tokenPair(for: AccountID("native-b"))
            == fixturePair("native-b"))
    }

    @Test("Every migration payload class has a pre-decode size ceiling")
    func oversizedPayloadsAreRejected() async throws {
        #expect(
            LegacyFlutterCredentialMigrationLimits.maximumIdentifierBytes
                == NexusAccountIdentifierPolicy.maximumUTF8Bytes
        )
        #expect(
            LegacyFlutterCredentialMigrationLimits.maximumIdentifierBytes
                == 160
        )
        let accountBacking = MigrationKeychainBacking()
        accountBacking.seedLegacy(
            key: MigrationKey.accounts,
            data: Data(
                repeating: 0x78,
                count: LegacyFlutterCredentialMigrationLimits
                    .maximumAccountsBytes + 1
            )
        )
        await expectUnchangedRejection(accountBacking)

        let tokenBacking = MigrationKeychainBacking()
        tokenBacking.seedLegacy(
            key: MigrationKey.access,
            data: Data(
                repeating: 0x78,
                count: LegacyFlutterCredentialMigrationLimits
                    .maximumTokenBytes + 1
            )
        )
        tokenBacking.seedLegacy(
            key: MigrationKey.refresh,
            data: Data("fixture-refresh".utf8)
        )
        await expectUnchangedRejection(tokenBacking)

        let pendingBacking = MigrationKeychainBacking()
        pendingBacking.seedLegacy(
            key: MigrationKey.pending,
            data: Data(
                repeating: 0x78,
                count: LegacyFlutterCredentialMigrationLimits
                    .maximumPendingAuthBytes + 1
            )
        )
        await expectUnchangedRejection(pendingBacking)

        let identifierBacking = MigrationKeychainBacking()
        identifierBacking.seedLegacy(
            key: MigrationKey.active,
            data: Data(
                repeating: 0x78,
                count: LegacyFlutterCredentialMigrationLimits
                    .maximumIdentifierBytes + 1
            )
        )
        await expectUnchangedRejection(identifierBacking)

        let accountIdentifierBacking = MigrationKeychainBacking()
        accountIdentifierBacking.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount(String(
                repeating: "u",
                count: LegacyFlutterCredentialMigrationLimits
                    .maximumIdentifierBytes + 1
            ))])
        )
        await expectUnchangedRejection(accountIdentifierBacking)

        let oversizedRow = try #require(
            accountIdentifierBacking.snapshot().legacy[MigrationKey.accounts]?
                .first
        )
        try accountIdentifierBacking.writeLegacyData(
            try encodeAccounts([fixtureAccount("retryable-owner")]),
            key: MigrationKey.accounts,
            row: oversizedRow
        )
        let retry = try await makeVault(accountIdentifierBacking)
            .migrateLegacyFlutterValuesIfNeeded()
        #expect(retry.migratedAccountCount == 1)
        #expect(accountIdentifierBacking.nativeString(MigrationKey.marker)
            == "complete")
    }

    @Test("Legacy account and active identifiers reject control characters")
    func controlCharacterIdentifiersAreRejected() async throws {
        let accountBacking = MigrationKeychainBacking()
        accountBacking.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("unsafe\u{0000}account")])
        )
        await expectUnchangedRejection(accountBacking)

        let activeBacking = MigrationKeychainBacking()
        activeBacking.seedLegacy(
            key: MigrationKey.active,
            data: Data("unsafe\nactive".utf8)
        )
        await expectUnchangedRejection(activeBacking)
    }

    @Test("Duplicate account IDs and conflicting duplicate rows are rejected")
    func ambiguousDuplicatesAreRejected() async throws {
        let duplicateIDs = MigrationKeychainBacking()
        duplicateIDs.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([
                fixtureAccount("same"), fixtureAccount("same"),
            ])
        )
        let duplicateBefore = duplicateIDs.snapshot()
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await makeVault(duplicateIDs)
                .migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(duplicateIDs.snapshot() == duplicateBefore)

        let conflictingRows = MigrationKeychainBacking()
        conflictingRows.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("first")]),
            service: "fixture.one"
        )
        conflictingRows.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("second")]),
            service: "fixture.two"
        )
        let rowsBefore = conflictingRows.snapshot()
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await makeVault(conflictingRows)
                .migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(conflictingRows.snapshot() == rowsBefore)
    }

    @Test("Expired legacy challenge cannot erase a newer native challenge")
    func staleChallengeIsIgnored() async throws {
        let backing = MigrationKeychainBacking()
        let vault = makeVault(backing)
        let native = PendingAuthChallenge(
            email: "native@example.test",
            mode: .registration,
            expiresAt: migrationDate.addingTimeInterval(3_600)
        )
        try await vault.savePendingChallenge(native)
        backing.seedLegacy(
            key: MigrationKey.pending,
            data: try JSONSerialization.data(withJSONObject: [
                "email": "stale@example.test",
                "isLogin": true,
                "expiresAt": "2020-01-01T00:00:00Z",
            ])
        )
        let legacyBefore = backing.snapshot().legacy

        let report = try await vault.migrateLegacyFlutterValuesIfNeeded()

        #expect(!report.migratedPendingChallenge)
        #expect(try await vault.pendingChallenge() == native)
        #expect(backing.snapshot().legacy == legacyBefore)
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
    }

    @Test("Stale active owner needs an exact standalone recovery witness")
    func staleActiveOwnerRecovery() async throws {
        let rejected = MigrationKeychainBacking()
        rejected.seedLegacy(
            key: MigrationKey.active,
            data: Data("missing-owner".utf8)
        )
        let rejectedBefore = rejected.snapshot()
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await makeVault(rejected)
                .migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(rejected.snapshot() == rejectedBefore)

        let recovered = MigrationKeychainBacking()
        let recoveredVault = makeVault(recovered)
        let owner = AccountID("recovered-owner")
        let pair = fixturePair(owner.rawValue)
        try await recoveredVault.save(pair, for: owner)
        recovered.seedLegacy(
            key: MigrationKey.active,
            data: Data(owner.rawValue.utf8)
        )
        recovered.seedLegacy(
            key: MigrationKey.access,
            data: Data(pair.accessToken.utf8)
        )
        recovered.seedLegacy(
            key: MigrationKey.refresh,
            data: Data(pair.refreshToken.utf8)
        )

        _ = try await recoveredVault.migrateLegacyFlutterValuesIfNeeded()

        #expect(try await recoveredVault.activeAccountID() == owner)
        #expect(try await recoveredVault.tokenPair(for: owner) == pair)
    }

    @Test("A native credential conflict never overwrites account A or B")
    func nativeConflictIsIsolated() async throws {
        let backing = MigrationKeychainBacking()
        let vault = makeVault(backing)
        try await seedNativeAccounts(vault)
        var conflicting = fixtureAccount("native-a")
        conflicting.accessToken = "different-fixture-access"
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([conflicting])
        )
        backing.seedLegacy(
            key: MigrationKey.active,
            data: Data("native-a".utf8)
        )
        let before = backing.snapshot()

        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
        }

        #expect(backing.snapshot() == before)
        #expect(try await vault.activeAccountID() == AccountID("native-a"))
    }

    @Test("Marker-last failure is retryable and success is idempotent")
    func markerRetryAndIdempotence() async throws {
        let backing = MigrationKeychainBacking()
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("retry")])
        )
        let legacyBefore = backing.snapshot().legacy
        backing.failNextNativeWrite(key: MigrationKey.marker)
        let vault = makeVault(backing)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-1)) {
            _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(backing.nativeString(MigrationKey.marker) == nil)
        #expect(backing.snapshot().legacy == legacyBefore)

        let retry = try await vault.migrateLegacyFlutterValuesIfNeeded()
        #expect(retry.foundLegacyCredentials)
        #expect(retry.migratedAccountCount == 0)
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
        let nativeAfterSuccess = backing.snapshot().native

        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: Data("now-malformed-but-marker-wins".utf8),
            service: "later.fixture"
        )
        let idempotent = try await vault.migrateLegacyFlutterValuesIfNeeded()
        #expect(idempotent == CredentialMigrationReport(
            migratedAccountCount: 0,
            migratedPendingChallenge: false,
            foundLegacyCredentials: false
        ))
        #expect(backing.snapshot().native == nativeAfterSuccess)
    }

    @Test("A token-half write fault rolls back before a clean retry")
    func tokenHalfWriteFaultIsRetryable() async throws {
        let backing = MigrationKeychainBacking()
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("token-retry")])
        )
        let before = backing.snapshot()
        backing.failNextNativeWrite(
            key: MigrationKey.nativeAccess("token-retry")
        )
        let vault = makeVault(backing)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-1)) {
            _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(backing.snapshot() == before)
        #expect(backing.nativeString(MigrationKey.marker) == nil)

        let retry = try await vault.migrateLegacyFlutterValuesIfNeeded()
        #expect(retry.migratedAccountCount == 1)
        #expect(try await vault.tokenPair(for: AccountID("token-retry"))
            == fixturePair("token-retry"))
        #expect(backing.snapshot().legacy == before.legacy)
    }

    @Test("An account-container write fault preserves copied tokens for retry")
    func accountContainerWriteFaultIsRetryable() async throws {
        let backing = MigrationKeychainBacking()
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("container-retry")])
        )
        let legacyBefore = backing.snapshot().legacy
        backing.failNextNativeWrite(key: MigrationKey.nativeAccounts)
        let vault = makeVault(backing)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-1)) {
            _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(backing.nativeString(MigrationKey.marker) == nil)
        #expect(try await vault.accounts().isEmpty)
        #expect(try await vault.tokenPair(for: AccountID("container-retry"))
            == fixturePair("container-retry"))
        #expect(backing.snapshot().legacy == legacyBefore)

        let retry = try await vault.migrateLegacyFlutterValuesIfNeeded()
        #expect(retry.foundLegacyCredentials)
        #expect(retry.migratedAccountCount == 0)
        #expect(try await vault.accounts().map(\.accountID)
            == [AccountID("container-retry")])
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
        #expect(backing.snapshot().legacy == legacyBefore)
    }

    @Test("A legacy read fault changes no state and retries from source")
    func readFaultIsRetryable() async throws {
        let backing = MigrationKeychainBacking()
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([fixtureAccount("read-retry")])
        )
        let before = backing.snapshot()
        backing.failNextLegacyRead(key: MigrationKey.accounts)
        let vault = makeVault(backing)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-2)) {
            _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(backing.snapshot() == before)
        #expect(backing.nativeString(MigrationKey.marker) == nil)

        let retry = try await vault.migrateLegacyFlutterValuesIfNeeded()
        #expect(retry.migratedAccountCount == 1)
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
        #expect(backing.snapshot().legacy == before.legacy)
    }

    @Test("Production Keychain row shape fails closed without dropping legacy")
    func productionLegacyRowShapeValidation() async throws {
        let nativeService = KeychainCredentialVault.nativeService
        let validData = Data("fixture-row".utf8)
        let validReference = Data("fixture-persistent-ref".utf8)
        #expect(try SecurityKeychainCredentialBacking.decodeNativeData(
            from: validData
        ) == validData)
        #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try SecurityKeychainCredentialBacking.decodeNativeData(
                from: [kSecValueData: validData] as [CFString: Any]
            )
        }
        #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try SecurityKeychainCredentialBacking.decodeNativeData(
                from: nil
            )
        }
        let decoded = try SecurityKeychainCredentialBacking.decodeLegacyRows(
            from: [
                [
                    kSecAttrService: nativeService,
                    // A native row is deliberately ignored before data shape.
                ] as [CFString: Any],
                [
                    kSecAttrService: "fixture.flutter",
                    kSecValueData: validData,
                    kSecValuePersistentRef: validReference,
                ] as [CFString: Any],
            ],
            nativeService: nativeService
        )
        #expect(decoded == [LegacyCredentialKeychainRow(
            service: "fixture.flutter",
            data: validData,
            persistentReference: validReference
        )])
        let exactQuery = try SecurityKeychainCredentialBacking
            .exactLegacyMutationQuery(for: decoded[0])
        #expect(exactQuery[kSecValuePersistentRef] as? Data == validReference)
        #expect(exactQuery[kSecAttrAccount] == nil)
        #expect(exactQuery[kSecAttrService] == nil)

        #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try SecurityKeychainCredentialBacking.decodeLegacyRows(
                from: validData,
                nativeService: nativeService
            )
        }
        #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try SecurityKeychainCredentialBacking.decodeLegacyRows(
                from: [[
                    kSecAttrService: "fixture.flutter",
                    kSecValuePersistentRef: validReference,
                ] as [CFString: Any]],
                nativeService: nativeService
            )
        }
        #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try SecurityKeychainCredentialBacking.decodeLegacyRows(
                from: [] as [[CFString: Any]],
                nativeService: nativeService
            )
        }
        #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try SecurityKeychainCredentialBacking.decodeLegacyRows(
                from: [[
                    kSecAttrService: 42,
                    kSecValueData: validData,
                    kSecValuePersistentRef: validReference,
                ] as [CFString: Any]],
                nativeService: nativeService
            )
        }
        #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try SecurityKeychainCredentialBacking.decodeLegacyRows(
                from: [[
                    kSecAttrService: "fixture.flutter",
                    kSecValueData: validData,
                ] as [CFString: Any]],
                nativeService: nativeService
            )
        }

        let backing = MigrationKeychainBacking()
        let removed = fixtureAccount("removed")
        let nilRemainder = fixtureAccount("nil-remainder")
        let otherRemainder = fixtureAccount("other-remainder")
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([removed, nilRemainder]),
            service: nil
        )
        let otherAccounts = try encodeAccounts([otherRemainder])
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: otherAccounts,
            service: "fixture.other"
        )
        backing.seedLegacy(
            key: MigrationKey.active,
            data: Data("removed".utf8),
            service: nil
        )
        let otherActive = Data("other-remainder".utf8)
        backing.seedLegacy(
            key: MigrationKey.active,
            data: otherActive,
            service: "fixture.other"
        )

        try await makeVault(backing)
            .purgeLegacyFlutterAccount(AccountID("removed"))

        let after = backing.snapshot().legacy
        let nilAccounts = after[MigrationKey.accounts]?.first {
            $0.service == nil
        }
        let preservedAccounts = after[MigrationKey.accounts]?.first {
            $0.service == "fixture.other"
        }
        let nilActive = after[MigrationKey.active]?.first {
            $0.service == nil
        }
        let preservedActive = after[MigrationKey.active]?.first {
            $0.service == "fixture.other"
        }
        let decodedNilAccounts = try nilAccounts.map {
            try JSONDecoder().decode([LegacyAccountFixture].self, from: $0.data)
        }
        #expect(decodedNilAccounts == [nilRemainder])
        #expect(preservedAccounts?.data == otherAccounts)
        #expect(nilActive?.data == Data("nil-remainder".utf8))
        #expect(preservedActive?.data == otherActive)

        let deleteBacking = MigrationKeychainBacking()
        deleteBacking.seedLegacy(
            key: MigrationKey.accounts,
            data: try encodeAccounts([removed]),
            service: nil
        )
        deleteBacking.seedLegacy(
            key: MigrationKey.accounts,
            data: otherAccounts,
            service: "fixture.other"
        )
        deleteBacking.seedLegacy(
            key: MigrationKey.active,
            data: Data("removed".utf8),
            service: nil
        )
        deleteBacking.seedLegacy(
            key: MigrationKey.active,
            data: otherActive,
            service: "fixture.other"
        )

        try await makeVault(deleteBacking)
            .purgeLegacyFlutterAccount(AccountID("removed"))

        let deleted = deleteBacking.snapshot().legacy
        #expect(deleted[MigrationKey.accounts]?.contains {
            $0.service == nil
        } == false)
        #expect(deleted[MigrationKey.accounts]?.first {
            $0.service == "fixture.other"
        }?.data == otherAccounts)
        #expect(deleted[MigrationKey.active]?.contains {
            $0.service == nil
        } == false)
        #expect(deleted[MigrationKey.active]?.first {
            $0.service == "fixture.other"
        }?.data == otherActive)
    }

    private func makeVault(
        _ backing: MigrationKeychainBacking
    ) -> KeychainCredentialVault {
        let date = migrationDate
        return KeychainCredentialVault(backing: backing, now: { date })
    }

    private func seedNativeAccounts(
        _ vault: KeychainCredentialVault
    ) async throws {
        for (offset, id) in ["native-a", "native-b"].enumerated() {
            let accountID = AccountID(id)
            try await vault.save(StoredAccount(
                accountID: accountID,
                userID: UserID(id),
                username: id,
                displayName: id,
                avatarURL: nil,
                email: "\(id)@example.test",
                addedAt: migrationDate.addingTimeInterval(Double(offset))
            ))
            try await vault.save(fixturePair(id), for: accountID)
        }
        try await vault.setActiveAccountID(AccountID("native-a"))
    }

    private func storedAccount(
        _ id: String,
        addedAt: Date
    ) -> StoredAccount {
        StoredAccount(
            accountID: AccountID(id),
            userID: UserID(id),
            username: id,
            displayName: id,
            avatarURL: nil,
            email: "\(id)@example.test",
            addedAt: addedAt
        )
    }

    private func expectUnchangedRejection(
        _ backing: MigrationKeychainBacking
    ) async {
        let before = backing.snapshot()
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await makeVault(backing)
                .migrateLegacyFlutterValuesIfNeeded()
        }
        #expect(backing.snapshot() == before)
    }

    private func fixturePair(_ id: String) -> TokenPair {
        TokenPair(
            accessToken: "fixture-access-\(id)",
            refreshToken: "fixture-refresh-\(id)"
        )
    }

    private func fixtureAccount(_ id: String) -> LegacyAccountFixture {
        LegacyAccountFixture(
            userId: id,
            accessToken: fixturePair(id).accessToken,
            refreshToken: fixturePair(id).refreshToken,
            username: "fixture_\(id)",
            displayName: "Fixture \(id)",
            avatarUrl: nil,
            email: "\(id)@example.test",
            bio: nil,
            status: nil,
            addedAt: "2026-01-01T00:00:00Z"
        )
    }

    private func encodeAccounts(
        _ accounts: [LegacyAccountFixture]
    ) throws -> Data {
        try JSONEncoder().encode(accounts)
    }
}

@Suite("Native Keychain account identifier admission")
struct NativeKeychainAccountIdentifierAdmissionTests {
    @Test("Invalid identifiers cannot create or activate native credentials")
    func invalidNativeWritesAreRejected() async throws {
        let backing = MigrationKeychainBacking()
        let vault = KeychainCredentialVault(backing: backing)
        let invalid = String(repeating: "x", count: 161)
        let invalidAccountID = AccountID(invalid)
        let pair = TokenPair(
            accessToken: "fixture-access",
            refreshToken: "fixture-refresh"
        )
        let before = backing.snapshot()

        await #expect(throws: KeychainVaultError.invalidPayload) {
            try await vault.setActiveAccountID(invalidAccountID)
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.tokenPair(for: invalidAccountID)
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            try await vault.save(pair, for: invalidAccountID)
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.replaceTokenPairIfActive(
                pair,
                accountID: invalidAccountID,
                expectedRefreshToken: pair.refreshToken
            )
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            try await vault.save(account(
                accountID: invalid,
                userID: "valid-user"
            ))
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            try await vault.save(account(
                accountID: "valid-account",
                userID: invalid
            ))
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            try await vault.savePendingProfileCredential(
                pendingProfile(userID: invalid)
            )
        }

        #expect(backing.snapshot() == before)
    }

    @Test("Decoded invalid native IDs fail closed but remain removable")
    func invalidDecodedStateRemainsCleanable() async throws {
        let backing = MigrationKeychainBacking()
        let vault = KeychainCredentialVault(backing: backing)
        let invalid = String(repeating: "z", count: 161)
        let invalidID = AccountID(invalid)
        let encoder = nativeEncoder()
        try backing.writeNativeData(
            try encoder.encode([account(accountID: invalid, userID: invalid)]),
            key: MigrationKey.nativeAccounts
        )
        try backing.writeNativeData(
            Data(invalid.utf8),
            key: MigrationKey.nativeActive
        )
        try backing.writeNativeData(
            Data("corrupt-owner-access".utf8),
            key: MigrationKey.nativeAccess(invalid)
        )
        try backing.writeNativeData(
            Data("corrupt-owner-refresh".utf8),
            key: MigrationKey.nativeRefresh(invalid)
        )
        try backing.writeNativeData(
            try encoder.encode(pendingProfile(userID: invalid)),
            key: MigrationKey.nativePendingProfile
        )
        try backing.writeNativeData(
            Data("not-json".utf8),
            key: MigrationKey.nativePendingChallenge
        )

        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.accounts()
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.activeAccountID()
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.tokenPair(for: invalidID)
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.pendingProfileCredential()
        }
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.pendingChallenge()
        }

        try await vault.removeAccount(invalidID)

        #expect(try await vault.accounts().isEmpty)
        #expect(try await vault.activeAccountID() == nil)
        let after = backing.snapshot().native
        #expect(after[MigrationKey.nativeAccess(invalid)] == nil)
        #expect(after[MigrationKey.nativeRefresh(invalid)] == nil)

        let validAccountWithInvalidUser = account(
            accountID: "cleanup-valid-account",
            userID: invalid
        )
        try backing.writeNativeData(
            try encoder.encode([validAccountWithInvalidUser]),
            key: MigrationKey.nativeAccounts
        )
        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await vault.accounts()
        }
        try await vault.removeAccount(validAccountWithInvalidUser.accountID)
        #expect(try await vault.accounts().isEmpty)
    }

    @Test("Repair isolates invalid B while preserving valid A and is idempotent")
    func repairPreservesValidAccountsAndTokens() async throws {
        let backing = MigrationKeychainBacking()
        let vault = KeychainCredentialVault(backing: backing)
        let encoder = nativeEncoder()
        let invalidUserID = String(repeating: "u", count: 161)
        let valid = account(accountID: "account-a", userID: "user-a")
        let invalid = account(
            accountID: "account-b",
            userID: invalidUserID
        )
        let validPair = TokenPair(
            accessToken: "valid-a-access",
            refreshToken: "valid-a-refresh"
        )
        try backing.writeNativeData(
            try encoder.encode([valid, invalid]),
            key: MigrationKey.nativeAccounts
        )
        try seedNativePair(validPair, id: "account-a", backing: backing)
        try seedNativePair(
            TokenPair(
                accessToken: "invalid-b-access",
                refreshToken: "invalid-b-refresh"
            ),
            id: "account-b",
            backing: backing
        )
        try backing.writeNativeData(
            Data("account-b".utf8),
            key: MigrationKey.nativeActive
        )

        let report = try await vault.repairInvalidNativeAccountState()

        #expect(report == NativeCredentialRepairReport(
            removedAccountCount: 1,
            removedTokenValueCount: 2,
            clearedActiveAccount: true
        ))
        #expect(report.didRepair)
        #expect(try await vault.accounts() == [valid])
        #expect(try await vault.activeAccountID() == nil)
        #expect(try await vault.tokenPair(for: valid.accountID) == validPair)
        let repaired = backing.snapshot()
        #expect(repaired.native[MigrationKey.nativeAccess("account-b")] == nil)
        #expect(repaired.native[MigrationKey.nativeRefresh("account-b")] == nil)

        // The public result contains counts only. Diagnostics and reflection
        // cannot disclose the account or user identifier that was repaired.
        let diagnostics = [
            String(describing: report),
            String(reflecting: report),
        ] + Mirror(reflecting: report).children.map {
            String(describing: $0.value)
        }
        #expect(!diagnostics.joined().contains("account-b"))
        #expect(!diagnostics.joined().contains(invalidUserID))

        let retry = try await vault.repairInvalidNativeAccountState()
        #expect(retry == NativeCredentialRepairReport(
            removedAccountCount: 0,
            removedTokenValueCount: 0,
            clearedActiveAccount: false
        ))
        #expect(!retry.didRepair)
        #expect(backing.snapshot() == repaired)
    }

    @Test("Malformed native JSON fails closed without clearing active secrets")
    func malformedRepairInputDoesNotMutate() async throws {
        let backing = MigrationKeychainBacking()
        let invalidID = String(repeating: "m", count: 161)
        try backing.writeNativeData(
            Data("not-json".utf8),
            key: MigrationKey.nativeAccounts
        )
        try backing.writeNativeData(
            Data(invalidID.utf8),
            key: MigrationKey.nativeActive
        )
        try seedNativePair(
            TokenPair(
                accessToken: "still-present-access",
                refreshToken: "still-present-refresh"
            ),
            id: invalidID,
            backing: backing
        )
        let before = backing.snapshot()

        await #expect(throws: KeychainVaultError.invalidPayload) {
            _ = try await KeychainCredentialVault(backing: backing)
                .repairInvalidNativeAccountState()
        }

        #expect(backing.snapshot() == before)
    }

    @Test("Repair retries exact deletes and a final account write after faults")
    func partialRepairFailuresRemainRetryable() async throws {
        let invalidID = String(repeating: "r", count: 161)
        let encoder = nativeEncoder()

        let deleteBacking = MigrationKeychainBacking()
        try seedInvalidNativeOwner(
            invalidID,
            encoder: encoder,
            backing: deleteBacking
        )
        deleteBacking.failNextNativeDelete(
            key: MigrationKey.nativeRefresh(invalidID)
        )
        let deleteVault = KeychainCredentialVault(backing: deleteBacking)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-3)) {
            _ = try await deleteVault.repairInvalidNativeAccountState()
        }
        let afterDeleteFault = deleteBacking.snapshot().native
        #expect(afterDeleteFault[MigrationKey.nativeAccess(invalidID)] == nil)
        #expect(afterDeleteFault[MigrationKey.nativeRefresh(invalidID)] != nil)
        #expect(afterDeleteFault[MigrationKey.nativeActive] != nil)
        #expect(afterDeleteFault[MigrationKey.nativeAccounts] != nil)

        let deleteRetry = try await deleteVault
            .repairInvalidNativeAccountState()
        #expect(deleteRetry.removedAccountCount == 1)
        #expect(deleteRetry.removedTokenValueCount == 1)
        #expect(deleteRetry.clearedActiveAccount)
        #expect(try await deleteVault.accounts().isEmpty)
        #expect(try await deleteVault.activeAccountID() == nil)

        let writeBacking = MigrationKeychainBacking()
        try seedInvalidNativeOwner(
            invalidID,
            encoder: encoder,
            backing: writeBacking
        )
        writeBacking.failNextNativeWrite(key: MigrationKey.nativeAccounts)
        let writeVault = KeychainCredentialVault(backing: writeBacking)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-1)) {
            _ = try await writeVault.repairInvalidNativeAccountState()
        }
        let afterWriteFault = writeBacking.snapshot().native
        #expect(afterWriteFault[MigrationKey.nativeAccess(invalidID)] == nil)
        #expect(afterWriteFault[MigrationKey.nativeRefresh(invalidID)] == nil)
        #expect(afterWriteFault[MigrationKey.nativeActive] == nil)
        #expect(afterWriteFault[MigrationKey.nativeAccounts] != nil)

        let writeRetry = try await writeVault
            .repairInvalidNativeAccountState()
        #expect(writeRetry.removedAccountCount == 1)
        #expect(writeRetry.removedTokenValueCount == 0)
        #expect(!writeRetry.clearedActiveAccount)
        #expect(try await writeVault.accounts().isEmpty)
    }

    @Test("Repair lets retained Flutter credentials migrate in the same launch")
    func repairBeforeLegacyMigrationAvoidsRestart() async throws {
        let backing = MigrationKeychainBacking()
        let invalidID = String(repeating: "n", count: 161)
        try seedInvalidNativeOwner(
            invalidID,
            encoder: nativeEncoder(),
            backing: backing
        )
        let pair = TokenPair(
            accessToken: "legacy-access",
            refreshToken: "legacy-refresh"
        )
        let legacy = LegacyAccountFixture(
            userId: "legacy-valid",
            accessToken: pair.accessToken,
            refreshToken: pair.refreshToken,
            username: "legacy_valid",
            displayName: "Legacy Valid",
            avatarUrl: nil,
            email: "legacy@example.test",
            bio: nil,
            status: nil,
            addedAt: "2026-01-01T00:00:00Z"
        )
        backing.seedLegacy(
            key: MigrationKey.accounts,
            data: try JSONEncoder().encode([legacy])
        )
        backing.seedLegacy(
            key: MigrationKey.active,
            data: Data("legacy-valid".utf8)
        )
        let vault = KeychainCredentialVault(backing: backing)

        _ = try await vault.repairInvalidNativeAccountState()
        let migration = try await vault.migrateLegacyFlutterValuesIfNeeded()

        #expect(migration.migratedAccountCount == 1)
        #expect(try await vault.activeAccountID() == AccountID("legacy-valid"))
        #expect(try await vault.tokenPair(for: AccountID("legacy-valid")) == pair)
        #expect(backing.nativeString(MigrationKey.marker) == "complete")
    }

    @Test("The shared 160-byte boundary remains fully usable")
    func maximumLengthIdentifierIsAccepted() async throws {
        let backing = MigrationKeychainBacking()
        let vault = KeychainCredentialVault(backing: backing)
        let value = String(repeating: "v", count: 160)
        let accountID = AccountID(value)
        let original = TokenPair(
            accessToken: "valid-access",
            refreshToken: "valid-refresh"
        )
        let rotated = TokenPair(
            accessToken: "rotated-access",
            refreshToken: "rotated-refresh"
        )

        try await vault.save(original, for: accountID)
        try await vault.save(account(accountID: value, userID: value))
        try await vault.setActiveAccountID(accountID)
        try await vault.savePendingProfileCredential(
            pendingProfile(userID: value)
        )
        let replaced = try await vault.replaceTokenPairIfActive(
            rotated,
            accountID: accountID,
            expectedRefreshToken: original.refreshToken
        )

        #expect(replaced)
        #expect(try await vault.activeAccountID() == accountID)
        #expect(try await vault.tokenPair(for: accountID) == rotated)
        #expect(try await vault.accounts().map(\.accountID) == [accountID])
        #expect(try await vault.pendingProfileCredential()?.userID
            == UserID(value))
    }

    @Test("Unchanged profile and active ID skip Keychain writes")
    func unchangedProfileAndActiveIDAreNoOps() async throws {
        let backing = MigrationKeychainBacking()
        let vault = KeychainCredentialVault(backing: backing)
        let stored = account(accountID: "same-user", userID: "same-user")

        try await vault.save(stored)
        try await vault.setActiveAccountID(stored.accountID)

        // Arm write faults after the initial commit. Identical persistence must
        // not consume either fault because it should perform no write at all.
        backing.failNextNativeWrite(key: MigrationKey.nativeAccounts)
        backing.failNextNativeWrite(key: MigrationKey.nativeActive)
        try await vault.save(stored)
        try await vault.setActiveAccountID(stored.accountID)

        let changed = StoredAccount(
            accountID: stored.accountID,
            userID: stored.userID,
            username: stored.username,
            displayName: "Changed Fixture",
            avatarURL: stored.avatarURL,
            email: stored.email,
            addedAt: stored.addedAt
        )
        await #expect(throws: KeychainVaultError.unexpectedStatus(-1)) {
            try await vault.save(changed)
        }
        await #expect(throws: KeychainVaultError.unexpectedStatus(-1)) {
            try await vault.setActiveAccountID(AccountID("other-user"))
        }

        #expect(try await vault.accounts() == [stored])
        #expect(try await vault.activeAccountID() == stored.accountID)
    }

    @Test("Keychain profile commit fails closed if the active switch fails")
    func profileCommitActiveSwitchFailureFailsClosed() async throws {
        let backing = MigrationKeychainBacking()
        let vault = KeychainCredentialVault(backing: backing)
        let provisionalID = AccountID("provisional-user")
        let stableID = AccountID("stable-user")
        let pair = TokenPair(
            accessToken: "current-access",
            refreshToken: "current-refresh"
        )
        let provisional = account(
            accountID: provisionalID.rawValue,
            userID: provisionalID.rawValue
        )
        let stable = account(
            accountID: stableID.rawValue,
            userID: stableID.rawValue
        )
        try await vault.save(provisional)
        try await vault.save(pair, for: provisionalID)
        try await vault.setActiveAccountID(provisionalID)
        backing.failNextNativeWrite(key: MigrationKey.nativeActive)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-1)) {
            _ = try await vault.commitProfileIfActive(
                stable,
                replacing: provisionalID,
                expectedRefreshToken: pair.refreshToken
            )
        }

        // The initial active-pointer quarantine succeeded, so a later commit
        // marker failure must leave all credential residue inactive.
        #expect(try await vault.activeAccountID() == nil)
        #expect(try await vault.activeCredential() == nil)
        #expect(try await vault.tokenPair(for: provisionalID) == nil)
        #expect(try await vault.tokenPair(for: stableID) == pair)
        #expect(try await vault.accounts() == [stable])
    }

    @Test("Keychain profile commit changes nothing if quarantine fails")
    func profileCommitQuarantineFailureChangesNothing() async throws {
        let backing = MigrationKeychainBacking()
        let vault = KeychainCredentialVault(backing: backing)
        let provisionalID = AccountID("provisional-user")
        let stableID = AccountID("stable-user")
        let pair = TokenPair(
            accessToken: "current-access",
            refreshToken: "current-refresh"
        )
        let provisional = account(
            accountID: provisionalID.rawValue,
            userID: provisionalID.rawValue
        )
        let stable = account(
            accountID: stableID.rawValue,
            userID: stableID.rawValue
        )
        try await vault.save(provisional)
        try await vault.save(pair, for: provisionalID)
        try await vault.setActiveAccountID(provisionalID)
        let before = backing.snapshot()
        backing.failNextNativeDelete(key: MigrationKey.nativeActive)

        await #expect(throws: KeychainVaultError.unexpectedStatus(-3)) {
            _ = try await vault.commitProfileIfActive(
                stable,
                replacing: provisionalID,
                expectedRefreshToken: pair.refreshToken
            )
        }

        #expect(backing.snapshot() == before)
        #expect(try await vault.activeCredential() == ActiveCredential(
            accountID: provisionalID,
            tokenPair: pair
        ))
    }

    private func account(accountID: String, userID: String) -> StoredAccount {
        StoredAccount(
            accountID: AccountID(accountID),
            userID: UserID(userID),
            username: "fixture",
            displayName: "Fixture",
            avatarURL: nil,
            email: "fixture@example.test",
            addedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func pendingProfile(userID: String) -> PendingProfileCredential {
        PendingProfileCredential(
            temporaryToken: "fixture-temporary-token",
            userID: UserID(userID),
            email: "fixture@example.test",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func nativeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func seedNativePair(
        _ pair: TokenPair,
        id: String,
        backing: MigrationKeychainBacking
    ) throws {
        try backing.writeNativeData(
            Data(pair.accessToken.utf8),
            key: MigrationKey.nativeAccess(id)
        )
        try backing.writeNativeData(
            Data(pair.refreshToken.utf8),
            key: MigrationKey.nativeRefresh(id)
        )
    }

    private func seedInvalidNativeOwner(
        _ id: String,
        encoder: JSONEncoder,
        backing: MigrationKeychainBacking
    ) throws {
        try backing.writeNativeData(
            try encoder.encode([account(accountID: id, userID: id)]),
            key: MigrationKey.nativeAccounts
        )
        try backing.writeNativeData(
            Data(id.utf8),
            key: MigrationKey.nativeActive
        )
        try seedNativePair(
            TokenPair(
                accessToken: "invalid-access",
                refreshToken: "invalid-refresh"
            ),
            id: id,
            backing: backing
        )
    }
}

private enum MigrationKey {
    static let accounts = "accounts_v1"
    static let active = "active_account_id_v1"
    static let access = "access_token"
    static let refresh = "refresh_token"
    static let pending = "pending_auth_challenge_v1"
    static let marker = "native.flutter_keychain_migration.v1"
    static let nativeAccounts = "native.accounts.v2"
    static let nativeActive = "native.active_account.v2"
    static let nativePendingChallenge = "native.pending_auth.v2"
    static let nativePendingProfile = "native.pending_profile.v1"

    static func nativeAccess(_ accountID: String) -> String {
        "native.token.\(accountID).access"
    }

    static func nativeRefresh(_ accountID: String) -> String {
        "native.token.\(accountID).refresh"
    }
}

private struct LegacyAccountFixture: Codable, Equatable {
    let userId: String
    var accessToken: String
    let refreshToken: String
    let username: String?
    let displayName: String?
    let avatarUrl: String?
    let email: String?
    let bio: String?
    let status: String?
    let addedAt: String?
}

private final class MigrationKeychainBacking:
    KeychainCredentialBacking,
    @unchecked Sendable
{
    struct Snapshot: Equatable {
        let native: [String: Data]
        let legacy: [String: [LegacyCredentialKeychainRow]]
    }

    private let lock = NSLock()
    private var native: [String: Data] = [:]
    private var legacy: [String: [LegacyCredentialKeychainRow]] = [:]
    private var failingNativeWrites: [String: Int] = [:]
    private var failingNativeDeletes: [String: Int] = [:]
    private var failingLegacyReads: [String: Int] = [:]
    private var nextPersistentReference = 0

    func readNativeData(key: String) throws -> Data? {
        withLock { native[key] }
    }

    func writeNativeData(_ data: Data, key: String) throws {
        try withLock {
            if let count = failingNativeWrites[key], count > 0 {
                failingNativeWrites[key] = count - 1
                throw KeychainVaultError.unexpectedStatus(-1)
            }
            native[key] = data
        }
    }

    func deleteNativeData(key: String) throws {
        try withLock {
            if let count = failingNativeDeletes[key], count > 0 {
                failingNativeDeletes[key] = count - 1
                throw KeychainVaultError.unexpectedStatus(-3)
            }
            native.removeValue(forKey: key)
        }
    }

    func deleteAllNativeData() throws {
        withLock { native.removeAll() }
    }

    func readLegacyRows(
        key: String
    ) throws -> [LegacyCredentialKeychainRow] {
        try withLock {
            if let count = failingLegacyReads[key], count > 0 {
                failingLegacyReads[key] = count - 1
                throw KeychainVaultError.unexpectedStatus(-2)
            }
            return legacy[key] ?? []
        }
    }

    func writeLegacyData(
        _ data: Data,
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws {
        try withLock {
            guard let index = legacy[key]?.firstIndex(where: {
                $0.persistentReference == row.persistentReference
            }) else { throw KeychainVaultError.unexpectedStatus(-1) }
            legacy[key]?[index] = LegacyCredentialKeychainRow(
                service: row.service,
                data: data,
                persistentReference: row.persistentReference
            )
        }
    }

    func deleteLegacyData(
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws {
        withLock {
            legacy[key]?.removeAll {
                $0.persistentReference == row.persistentReference
            }
        }
    }

    func seedLegacy(
        key: String,
        data: Data,
        service: String? = "fixture.flutter"
    ) {
        withLock {
            nextPersistentReference += 1
            legacy[key, default: []].append(.init(
                service: service,
                data: data,
                persistentReference: Data(
                    "fixture-ref-\(nextPersistentReference)".utf8
                )
            ))
        }
    }

    func failNextNativeWrite(key: String) {
        withLock { failingNativeWrites[key, default: 0] += 1 }
    }

    func failNextNativeDelete(key: String) {
        withLock { failingNativeDeletes[key, default: 0] += 1 }
    }

    func failNextLegacyRead(key: String) {
        withLock { failingLegacyReads[key, default: 0] += 1 }
    }

    func nativeString(_ key: String) -> String? {
        withLock {
            native[key].flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    func snapshot() -> Snapshot {
        withLock { Snapshot(native: native, legacy: legacy) }
    }

    private func withLock<T>(_ operation: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try operation()
    }
}
