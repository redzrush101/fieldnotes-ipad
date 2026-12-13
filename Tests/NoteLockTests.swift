import XCTest
@testable import Fieldnotes

/// Exercises the lock logic with an in-memory storage so no Keychain or
/// device passcode is needed.
final class NoteLockTests: XCTestCase {
    private let noteID = UUID()
    private var storage: InMemoryLockStorage!
    private var controller: NoteLockController!

    override func setUp() {
        super.setUp()
        storage = InMemoryLockStorage()
        controller = NoteLockController(storage: storage)
    }

    override func tearDown() {
        controller = nil
        storage = nil
        super.tearDown()
    }

    func testLockAndUnlockWithCorrectPasscode() {
        XCTAssertFalse(controller.isLocked(noteID))

        XCTAssertTrue(controller.lock(noteID, passcode: "field-1234"))
        XCTAssertTrue(controller.isLocked(noteID))
        XCTAssertTrue(controller.unlock(noteID, passcode: "field-1234"))
    }

    func testWrongPasscodeDoesNotUnlock() {
        XCTAssertTrue(controller.lock(noteID, passcode: "field-1234"))

        XCTAssertFalse(controller.unlock(noteID, passcode: "field-1235"))
        XCTAssertFalse(controller.unlock(noteID, passcode: ""))
        XCTAssertFalse(controller.unlock(noteID, passcode: "FIELD-1234"))
        XCTAssertTrue(controller.isLocked(noteID))
    }

    func testUnlockingAnUnlockedNoteFails() {
        XCTAssertFalse(controller.unlock(noteID, passcode: "anything"))
    }

    func testEmptyPasscodeIsRejected() {
        XCTAssertFalse(controller.lock(noteID, passcode: ""))
        XCTAssertFalse(controller.isLocked(noteID))
    }

    func testLockStateTracksEachNoteIndependently() {
        let otherNoteID = UUID()
        XCTAssertTrue(controller.lock(noteID, passcode: "first"))
        XCTAssertTrue(controller.lock(otherNoteID, passcode: "second"))

        XCTAssertTrue(controller.isLocked(noteID))
        XCTAssertTrue(controller.isLocked(otherNoteID))

        controller.removeLock(noteID)
        XCTAssertFalse(controller.isLocked(noteID))
        XCTAssertTrue(controller.isLocked(otherNoteID))
        XCTAssertTrue(controller.unlock(otherNoteID, passcode: "second"))
    }

    func testRemovingLockClearsAccess() {
        XCTAssertTrue(controller.lock(noteID, passcode: "field-1234"))
        controller.removeLock(noteID)

        XCTAssertFalse(controller.isLocked(noteID))
        XCTAssertFalse(controller.unlock(noteID, passcode: "field-1234"))
        XCTAssertNil(controller.record(for: noteID))
    }

    func testLockPersistsAcrossControllerInstances() {
        XCTAssertTrue(controller.lock(noteID, passcode: "field-1234"))

        let reloaded = NoteLockController(storage: storage)
        XCTAssertTrue(reloaded.isLocked(noteID))
        XCTAssertTrue(reloaded.unlock(noteID, passcode: "field-1234"))
        XCTAssertFalse(reloaded.unlock(noteID, passcode: "wrong"))
    }

    func testRelockingUsesAFreshSaltAndNeverStoresThePasscode() throws {
        XCTAssertTrue(controller.lock(noteID, passcode: "field-1234"))
        let firstData = try XCTUnwrap(storage.data(forKey: NoteLockController.storageKey(for: noteID)))
        let firstRecord = try JSONDecoder().decode(NoteLockRecord.self, from: firstData)

        XCTAssertTrue(controller.lock(noteID, passcode: "field-1234"))
        let secondData = try XCTUnwrap(storage.data(forKey: NoteLockController.storageKey(for: noteID)))
        let secondRecord = try JSONDecoder().decode(NoteLockRecord.self, from: secondData)

        XCTAssertEqual(firstRecord.salt.count, NoteLockHasher.saltByteCount)
        XCTAssertEqual(firstRecord.hash.count, 32)
        XCTAssertNotEqual(firstRecord.salt, secondRecord.salt)
        XCTAssertNotEqual(firstRecord.hash, secondRecord.hash)
        XCTAssertFalse(String(decoding: secondData, as: UTF8.self).contains("field-1234"))
    }

    func testHashIsDeterministicForASaltAndChangesWithIt() {
        let salt = Data([1, 2, 3, 4])
        let otherSalt = Data([4, 3, 2, 1])

        XCTAssertEqual(
            NoteLockHasher.hash(passcode: "same", salt: salt),
            NoteLockHasher.hash(passcode: "same", salt: salt)
        )
        XCTAssertNotEqual(
            NoteLockHasher.hash(passcode: "same", salt: salt),
            NoteLockHasher.hash(passcode: "same", salt: otherSalt)
        )
        XCTAssertNotEqual(
            NoteLockHasher.hash(passcode: "same", salt: salt),
            NoteLockHasher.hash(passcode: "different", salt: salt)
        )

        let record = NoteLockRecord(
            salt: salt,
            hash: NoteLockHasher.hash(passcode: "same", salt: salt)
        )
        XCTAssertTrue(NoteLockHasher.matches(passcode: "same", record: record))
        XCTAssertFalse(NoteLockHasher.matches(passcode: "other", record: record))
    }

    func testConstantTimeComparison() {
        XCTAssertTrue(NoteLockHasher.constantTimeEquals(Data([9, 8, 7]), Data([9, 8, 7])))
        XCTAssertFalse(NoteLockHasher.constantTimeEquals(Data([9, 8, 7]), Data([9, 8, 6])))
        XCTAssertFalse(NoteLockHasher.constantTimeEquals(Data([9, 8]), Data([9, 8, 7])))
        XCTAssertTrue(NoteLockHasher.constantTimeEquals(Data(), Data()))
    }

    func testLockedNoteRegistryTracksSessionState() {
        let registry = LockedNoteRegistry()

        registry.refresh(noteID, isLocked: true)
        XCTAssertTrue(registry.isLocked(noteID))
        XCTAssertFalse(registry.isUnlocked(noteID))
        XCTAssertFalse(registry.canShowContent(noteID))

        registry.markUnlocked(noteID)
        XCTAssertTrue(registry.isUnlocked(noteID))
        XCTAssertTrue(registry.canShowContent(noteID))

        registry.lockNow(noteID)
        XCTAssertFalse(registry.canShowContent(noteID))

        registry.markUnlocked(noteID)
        registry.removeLock(noteID)
        XCTAssertFalse(registry.isLocked(noteID))
        XCTAssertTrue(registry.canShowContent(noteID))

        registry.markLocked(noteID)
        registry.reset()
        XCTAssertFalse(registry.isLocked(noteID))
        XCTAssertFalse(registry.isUnlocked(noteID))
        XCTAssertFalse(registry.hasState(noteID))
    }

    func testRegistryResolutionSurvivesRefreshAfterLockRemoval() {
        let registry = LockedNoteRegistry()
        registry.refresh(noteID, isLocked: true)
        XCTAssertTrue(registry.hasState(noteID))
        XCTAssertFalse(registry.canShowContent(noteID))

        registry.removeLock(noteID)
        // A later refresh confirms there is no lock; content stays visible.
        registry.refresh(noteID, isLocked: false)
        XCTAssertTrue(registry.hasState(noteID))
        XCTAssertFalse(registry.isLocked(noteID))
        XCTAssertTrue(registry.canShowContent(noteID))
    }
}
