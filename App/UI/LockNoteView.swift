import LocalAuthentication
import SwiftUI
import UIKit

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
            ScrollView {
                VStack(spacing: 26) {
                    header
                    fields
                    if let message {
                        messageView(message)
                    }
                    biometricAction
                    primaryButton
                }
                .frame(maxWidth: 360)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 36)
                .padding(.bottom, 40)
            }
            .background(Color(uiColor: .systemBackground))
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

    // MARK: Presentation

    private var header: some View {
        Image(systemName: lockSymbol)
            .font(.system(size: 34, weight: .regular))
            .foregroundStyle(Color(uiColor: .systemYellow))
            .frame(width: 72, height: 72)
            .background(
                Color(uiColor: .systemYellow).opacity(0.12),
                in: Circle()
            )
            .accessibilityHidden(true)
    }

    private var lockSymbol: String {
        mode == .removePasscode ? "lock.slash" : "lock.fill"
    }

    @ViewBuilder
    private var fields: some View {
        VStack(spacing: 14) {
            if mode.needsCurrentPasscode {
                passcodeField("Current passcode", text: $currentPasscode)

                if isAuthorized {
                    Label("Identity confirmed", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.green)
                } else {
                    Text("Enter the passcode already set for this note, or confirm with \(biometryName).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }

            if mode == .unlock {
                passcodeField("Note passcode", text: $passcode)
                    .submitLabel(.go)
                    .onSubmit(submit)
                Text("Enter this note's passcode, or use \(biometryName).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if mode.needsNewPasscode {
                passcodeField(mode == .setPasscode ? "Passcode" : "New passcode", text: $passcode)
                passcodeField("Confirm passcode", text: $confirmation)
                Text("Use at least 4 characters. Only a salted hash is stored, never the passcode itself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func passcodeField(_ placeholder: String, text: Binding<String>) -> some View {
        SecureField(placeholder, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .multilineTextAlignment(.center)
            .font(.body)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(
                Color(uiColor: .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .accessibilityLabel(placeholder)
    }

    @ViewBuilder
    private var biometricAction: some View {
        if mode == .unlock, canUseBiometrics {
            Button {
                Task { await unlockWithBiometrics() }
            } label: {
                Label(
                    "Use \(biometryName)",
                    systemImage: NoteBiometricAuthenticator.biometrySymbol()
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(uiColor: .systemYellow))
            }
            .buttonStyle(.plain)
            .disabled(isAuthenticating)
            .opacity(isAuthenticating ? 0.5 : 1)
        } else if mode.needsCurrentPasscode, canUseBiometrics, !isAuthorized {
            Button {
                Task { await authorizeWithBiometrics() }
            } label: {
                Label(
                    "Use \(biometryName)",
                    systemImage: NoteBiometricAuthenticator.biometrySymbol()
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(uiColor: .systemYellow))
            }
            .buttonStyle(.plain)
            .disabled(isAuthenticating)
            .opacity(isAuthenticating ? 0.5 : 1)
        }
    }

    private var primaryButton: some View {
        let isDestructive = mode == .removePasscode
        return Button(role: isDestructive ? .destructive : nil, action: submit) {
            Text(mode.actionTitle)
                .font(.headline)
                .foregroundStyle(isDestructive ? Color.white : Color.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    isDestructive ? Color.red : Color(uiColor: .systemYellow),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
        .opacity(canSubmit ? 1 : 0.4)
    }

    private func messageView(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.red)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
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
