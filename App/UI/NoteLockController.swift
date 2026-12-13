import Foundation
import Observation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Security)
import Security
#endif

// MARK: - Stored lock record

/// The persisted form of a note lock: the random salt and the SHA-256 digest
/// of salt + passcode. Neither the passcode nor anything derived from it
/// without the salt is ever stored.
struct NoteLockRecord: Codable, Equatable {
    let salt: Data
    let hash: Data
}

// MARK: - Storage abstraction

/// The small slice of key/value persistence the lock controller needs. The app
/// uses the Keychain; tests and previews can use `InMemoryLockStorage`.
protocol LockStorage: AnyObject {
    func data(forKey key: String) -> Data?
    func setData(_ data: Data?, forKey key: String)
}

/// A process-local `LockStorage` used by tests, previews, and platforms where
/// the Keychain is unavailable. It is deliberately simple: values live only as
/// long as the instance.
final class InMemoryLockStorage: LockStorage {
    private var values: [String: Data]

    init(values: [String: Data] = [:]) {
        self.values = values
    }

    func data(forKey key: String) -> Data? {
        values[key]
    }

    func setData(_ data: Data?, forKey key: String) {
        if let data {
            values[key] = data
        } else {
            values.removeValue(forKey: key)
        }
    }
}

/// Stores lock records as generic-password items in the Keychain. Each note has
/// its own account entry; the record itself is opaque JSON.
#if canImport(Security)
final class KeychainLockStorage: LockStorage {
    static let defaultService = "com.redzrush101.fieldnotes.note-locks"

    private let service: String

    init(service: String = KeychainLockStorage.defaultService) {
        self.service = service
    }

    func data(forKey key: String) -> Data? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    func setData(_ data: Data?, forKey key: String) {
        let query = baseQuery(for: key)
        guard let data else {
            SecItemDelete(query as CFDictionary)
            return
        }

        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        guard updateStatus == errSecItemNotFound else { return }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        // Lock records must never travel to another device through a backup.
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }
}
#endif

// MARK: - Hashing

/// Salted passcode hashing. The salt is generated with the system random
/// number generator and stored next to the digest, so two notes (or the same
/// passcode re-used twice) never share a digest.
enum NoteLockHasher {
    static let saltByteCount = 16

    static func makeSalt() -> Data {
        Data((0..<saltByteCount).map { _ in UInt8.random(in: UInt8.min...UInt8.max) })
    }

    static func hash(passcode: String, salt: Data) -> Data {
        let message = salt + Data(passcode.utf8)
        #if canImport(CryptoKit)
        return Data(SHA256.hash(data: message))
        #else
        return Data(PortableSHA256.hash(message))
        #endif
    }

    static func matches(passcode: String, record: NoteLockRecord) -> Bool {
        constantTimeEquals(hash(passcode: passcode, salt: record.salt), record.hash)
    }

    /// Compares digests without exiting early, so a wrong passcode cannot be
    /// narrowed down by timing.
    static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(lhs, rhs) {
            difference |= left ^ right
        }
        return difference == 0
    }
}

#if !canImport(CryptoKit)
/// SHA-256 for platforms without CryptoKit, such as the Linux test harness.
/// The app itself always uses CryptoKit; this keeps the salted-hash logic
/// verifiable off-device.
private enum PortableSHA256 {
    private static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    static func hash(_ input: Data) -> [UInt8] {
        var message = [UInt8](input)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 {
            message.append(0)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }

        var state: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        ]
        var schedule = [UInt32](repeating: 0, count: 64)

        for chunk in stride(from: 0, to: message.count, by: 64) {
            for index in 0..<16 {
                let offset = chunk + index * 4
                schedule[index] = UInt32(message[offset]) << 24
                    | UInt32(message[offset + 1]) << 16
                    | UInt32(message[offset + 2]) << 8
                    | UInt32(message[offset + 3])
            }
            for index in 16..<64 {
                let previous15 = schedule[index - 15]
                let previous2 = schedule[index - 2]
                let sigma0 = rotr(previous15, by: 7) ^ rotr(previous15, by: 18) ^ (previous15 >> 3)
                let sigma1 = rotr(previous2, by: 17) ^ rotr(previous2, by: 19) ^ (previous2 >> 10)
                schedule[index] = schedule[index - 16] &+ sigma0 &+ schedule[index - 7] &+ sigma1
            }

            var a = state[0]
            var b = state[1]
            var c = state[2]
            var d = state[3]
            var e = state[4]
            var f = state[5]
            var g = state[6]
            var h = state[7]

            for index in 0..<64 {
                let sigma1 = rotr(e, by: 6) ^ rotr(e, by: 11) ^ rotr(e, by: 25)
                let choice = (e & f) ^ (~e & g)
                let temp1 = h &+ sigma1 &+ choice &+ roundConstants[index] &+ schedule[index]
                let sigma0 = rotr(a, by: 2) ^ rotr(a, by: 13) ^ rotr(a, by: 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = sigma0 &+ majority

                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            state[0] &+= a
            state[1] &+= b
            state[2] &+= c
            state[3] &+= d
            state[4] &+= e
            state[5] &+= f
            state[6] &+= g
            state[7] &+= h
        }

        var digest: [UInt8] = []
        digest.reserveCapacity(32)
        for word in state {
            digest.append(UInt8(truncatingIfNeeded: word >> 24))
            digest.append(UInt8(truncatingIfNeeded: word >> 16))
            digest.append(UInt8(truncatingIfNeeded: word >> 8))
            digest.append(UInt8(truncatingIfNeeded: word))
        }
        return digest
    }

    private static func rotr(_ value: UInt32, by amount: UInt32) -> UInt32 {
        (value >> amount) | (value << (32 - amount))
    }
}
#endif

// MARK: - Controller

/// Owns note-lock records without touching the `Note` model: locks live in
/// `LockStorage`, keyed by note identifier.
final class NoteLockController {
    private let storage: LockStorage

    init(storage: LockStorage = NoteLockController.makeDefaultStorage()) {
        self.storage = storage
    }

    /// The Keychain-backed store in the app; the in-memory store on platforms
    /// without a Keychain (for example the Linux test harness).
    static func makeDefaultStorage() -> LockStorage {
        #if canImport(Security)
        return KeychainLockStorage()
        #else
        return InMemoryLockStorage()
        #endif
    }

    static func storageKey(for noteID: UUID) -> String {
        "note-lock-\(noteID.uuidString)"
    }

    func record(for noteID: UUID) -> NoteLockRecord? {
        guard let data = storage.data(forKey: Self.storageKey(for: noteID)) else { return nil }
        return try? JSONDecoder().decode(NoteLockRecord.self, from: data)
    }

    /// A note counts as locked whenever a record exists, even if that record
    /// cannot be decoded. Failing closed is safer than exposing the content.
    func isLocked(_ noteID: UUID) -> Bool {
        storage.data(forKey: Self.storageKey(for: noteID)) != nil
    }

    /// Creates or replaces the lock for a note.
    @discardableResult
    func lock(_ noteID: UUID, passcode: String) -> Bool {
        guard !passcode.isEmpty else { return false }
        let salt = NoteLockHasher.makeSalt()
        let record = NoteLockRecord(
            salt: salt,
            hash: NoteLockHasher.hash(passcode: passcode, salt: salt)
        )
        guard let data = try? JSONEncoder().encode(record) else { return false }
        storage.setData(data, forKey: Self.storageKey(for: noteID))
        return true
    }

    func unlock(_ noteID: UUID, passcode: String) -> Bool {
        guard let record = record(for: noteID) else { return false }
        return NoteLockHasher.matches(passcode: passcode, record: record)
    }

    func removeLock(_ noteID: UUID) {
        storage.setData(nil, forKey: Self.storageKey(for: noteID))
    }
}

// MARK: - View registry

/// Observable session state for views: which notes have a lock and which have
/// been unlocked during this session. It never stores passcodes.
@Observable
final class LockedNoteRegistry {
    private(set) var lockedNoteIDs: Set<UUID> = []
    private(set) var unlockedNoteIDs: Set<UUID> = []
    /// Notes whose lock state has been read from persisted storage at least
    /// once. Until a note is in this set, its lock state is unknown.
    private(set) var refreshedNoteIDs: Set<UUID> = []

    func isLocked(_ noteID: UUID) -> Bool {
        lockedNoteIDs.contains(noteID)
    }

    func isUnlocked(_ noteID: UUID) -> Bool {
        unlockedNoteIDs.contains(noteID)
    }

    func hasState(_ noteID: UUID) -> Bool {
        refreshedNoteIDs.contains(noteID)
    }

    /// Content is visible when the note has no lock or was unlocked in this
    /// session.
    func canShowContent(_ noteID: UUID) -> Bool {
        !isLocked(noteID) || isUnlocked(noteID)
    }

    /// Reconciles the registry with persisted state, typically on appear.
    func refresh(_ noteID: UUID, isLocked: Bool) {
        refreshedNoteIDs.insert(noteID)
        if isLocked {
            lockedNoteIDs.insert(noteID)
        } else {
            lockedNoteIDs.remove(noteID)
            unlockedNoteIDs.remove(noteID)
        }
    }

    func markLocked(_ noteID: UUID) {
        lockedNoteIDs.insert(noteID)
        unlockedNoteIDs.remove(noteID)
    }

    func markUnlocked(_ noteID: UUID) {
        unlockedNoteIDs.insert(noteID)
    }

    /// Re-locks a note that is currently unlocked without discarding its
    /// passcode.
    func lockNow(_ noteID: UUID) {
        unlockedNoteIDs.remove(noteID)
    }

    func removeLock(_ noteID: UUID) {
        lockedNoteIDs.remove(noteID)
        // No lock means the content is visible; marking it unlocked keeps an
        // editor that opened while the note was locked from flipping back to
        // the placeholder.
        unlockedNoteIDs.insert(noteID)
    }

    func reset() {
        lockedNoteIDs.removeAll()
        unlockedNoteIDs.removeAll()
        refreshedNoteIDs.removeAll()
    }
}
