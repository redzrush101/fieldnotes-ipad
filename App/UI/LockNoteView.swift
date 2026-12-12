import LocalAuthentication
import SwiftUI

// MARK: - Biometrics

/// Thin wrapper around LocalAuthentication so the view only deals with a
/// name, a symbol, and an async yes/no answer.
enum NoteBiometricAuthenticator {
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static func biometryName() -> String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID:
            return "Face ID"
        case .touchID:
            return "Touch ID"
        default:
            return "Biometrics"
        }
    }

    static func biometrySymbol() -> String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        default:
            return "lock.shield"
        }
    }

    /// Returns true only after the system confirms the person's identity.
    /// The note passcode field remains the fallback when biometrics are
    /// unavailable or fail.
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            error: &error
        ) else {
            return false
        }

        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            ) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

// MARK: - Lock sheet

/// Sets, changes, or removes a note's passcode, and unlocks a locked note with
/// biometrics or the note passcode.
struct LockNoteView: View {
    enum Mode: Equatable {
        case unlock
        case setPasscode
        case changePasscode
        case removePasscode

        var title: String {
            switch self {
            case .unlock: return "Unlock Note"
            case .setPasscode: return "Lock Note"
            case .changePasscode: return "Change Passcode"
            case .removePasscode: return "Remove Lock"
            }
        }

        var actionTitle: String {
            switch self {
            case .unlock: return "Unlock"
            case .setPasscode: return "Lock Note"
            case .changePasscode: return "Change Passcode"
            case .removePasscode: return "Remove Lock"
            }
        }

        var needsNewPasscode: Bool {
            self == .setPasscode || self == .changePasscode
        }

        var needsCurrentPasscode: Bool {
            self == .changePasscode || self == .removePasscode
        }
    }

    let noteID: UUID
    let mode: Mode
    let controller: NoteLockController
    let registry: LockedNoteRegistry

    @Environment(\.dismiss) private var dismiss
    @State private var passcode = ""
    @State private var confirmation = ""
    @State private var currentPasscode = ""
    @State private var message: String?
    @State private var isAuthenticating = false
    @State private var isAuthorized = false
    @State private var didAttemptBiometrics = false

    private var biometryName: String { NoteBiometricAuthenticator.biometryName() }
    private var canUseBiometrics: Bool { NoteBiometricAuthenticator.isAvailable }

    var body: some View {
        NavigationStack {
            Form {
                currentIdentitySection
                unlockSection
                newPasscodeSection
                if let message {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button(role: mode == .removePasscode ? .destructive : nil, action: submit) {
                        Text(mode.actionTitle)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!canSubmit)
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await attemptInitialBiometrics() }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var currentIdentitySection: some View {
        if mode.needsCurrentPasscode {
            Section {
                SecureField("Current passcode", text: $currentPasscode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if isAuthorized {
                    Label("Identity confirmed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if canUseBiometrics {
                    Button {
                        Task { await authorizeWithBiometrics() }
                    } label: {
                        Label(
                            "Authenticate with \(biometryName)",
                            systemImage: NoteBiometricAuthenticator.biometrySymbol()
                        )
                    }
                    .disabled(isAuthenticating)
                }
            } header: {
                Text("Current passcode")
            } footer: {
                Text("Enter the passcode already set for this note, or confirm with \(biometryName).")
            }
        }
    }

    @ViewBuilder
    private var unlockSection: some View {
        if mode == .unlock {
            Section {
                SecureField("Note passcode", text: $passcode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(submit)

                Button("Unlock", action: submit)
                    .disabled(passcode.isEmpty)

                if canUseBiometrics {
                    Button {
                        Task { await unlockWithBiometrics() }
                    } label: {
                        Label(
                            "Unlock with \(biometryName)",
                            systemImage: NoteBiometricAuthenticator.biometrySymbol()
                        )
                    }
                    .disabled(isAuthenticating)
                }
            } header: {
                Text("Passcode")
            } footer: {
                Text("Enter this note's passcode, or unlock with \(biometryName).")
            }
        }
    }

    @ViewBuilder
    private var newPasscodeSection: some View {
        if mode.needsNewPasscode {
            Section {
                SecureField(mode == .setPasscode ? "Passcode" : "New passcode", text: $passcode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Confirm passcode", text: $confirmation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("New passcode")
            } footer: {
                Text("Use at least 4 characters. Only a salted hash is stored, never the passcode itself.")
            }
        }
    }

    // MARK: Actions

    private var canSubmit: Bool {
        switch mode {
        case .unlock:
            return !passcode.isEmpty
        case .setPasscode:
            return passcode.count >= 4 && passcode == confirmation
        case .changePasscode:
            return (isAuthorized || !currentPasscode.isEmpty)
                && passcode.count >= 4
                && passcode == confirmation
        case .removePasscode:
            return isAuthorized || !currentPasscode.isEmpty
        }
    }

    private func submit() {
        message = nil
        switch mode {
        case .unlock:
            unlock()
        case .setPasscode:
            setPasscode()
        case .changePasscode:
            changePasscode()
        case .removePasscode:
            removePasscode()
        }
    }

    private func unlock() {
        if controller.unlock(noteID, passcode: passcode) {
            registry.markUnlocked(noteID)
            dismiss()
        } else {
            message = "That passcode is not correct."
            passcode = ""
        }
    }

    private func setPasscode() {
        guard validateNewPasscode() else { return }
        if controller.lock(noteID, passcode: passcode) {
            registry.markLocked(noteID)
            dismiss()
        } else {
            message = "The lock could not be saved."
        }
    }

    private func changePasscode() {
        guard isAuthorized || controller.unlock(noteID, passcode: currentPasscode) else {
            message = "The current passcode is not correct."
            return
        }
        guard validateNewPasscode() else { return }
        if controller.lock(noteID, passcode: passcode) {
            registry.markUnlocked(noteID)
            dismiss()
        } else {
            message = "The passcode could not be changed."
        }
    }

    private func removePasscode() {
        guard isAuthorized || controller.unlock(noteID, passcode: currentPasscode) else {
            message = "The current passcode is not correct."
            return
        }
        controller.removeLock(noteID)
        registry.removeLock(noteID)
        dismiss()
    }

    private func validateNewPasscode() -> Bool {
        guard passcode.count >= 4 else {
            message = "Use at least 4 characters."
            return false
        }
        guard passcode == confirmation else {
            message = "The passcodes do not match."
            return false
        }
        return true
    }

    // MARK: Biometrics

    @MainActor
    private func attemptInitialBiometrics() async {
        guard mode == .unlock, !didAttemptBiometrics, canUseBiometrics else { return }
        didAttemptBiometrics = true
        await unlockWithBiometrics()
    }

    @MainActor
    private func unlockWithBiometrics() async {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        if await NoteBiometricAuthenticator.authenticate(reason: "Unlock this note") {
            registry.markUnlocked(noteID)
            dismiss()
        }
    }

    @MainActor
    private func authorizeWithBiometrics() async {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        if await NoteBiometricAuthenticator.authenticate(
            reason: "Confirm your identity to change this note's lock"
        ) {
            isAuthorized = true
        }
    }
}
