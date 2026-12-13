import SwiftUI

enum CredentialField { case username, password }

struct TandemCredentialFields: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var draft: TandemAccountDraft
    let focusedField: FocusState<CredentialField?>.Binding
    let isSetupForm: Bool
    let usesSavedEmail: Bool
    private var offersReset: Bool { isSetupForm && draft.setupError?.suggestsPasswordReset == true }
    private var fieldCaptionColor: Color { offersReset ? .statusNegative : .secondaryText }

    var body: some View {
        Section {
            if !usesSavedEmail {
                emailField
            }

            passwordRow
            if offersReset {
                Link(destination: resetPasswordURL) {
                    Text("Reset password in Tandem Source")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("ResetTandemPassword")
            }
        } header: {
            if usesSavedEmail {
                TandemAccountEmail(username: draft.baselineUsername, style: .heading)
            }
        } footer: {
            Group {
                if usesSavedEmail {
                    Text("PumpSync checks this sign-in with Tandem and saves it in Keychain on this device.")
                } else if !offersReset {
                    Text(DeviceCopy.accountKeychainNote(DeviceCopy.current))
                        .accessibilityIdentifier("TandemRegionDisclosure")
                }
            }
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(draft.validation.isRunning)
    }

    // Keep the same secure editor and AutoFill session. Replacing it with
    // a plain editor can drop focus or erase the draft on the next key.
    private var passwordRow: some View {
        HStack(alignment: .bottom) {
            passwordField
            Button {
                draft.isShowingPassword.toggle()
            } label: {
                Image(systemName: draft.isShowingPassword ? "eye.slash" : "eye")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(draft.isShowingPassword ? "Hide password" : "Show password")
            .accessibilitySortPriority(1)
            .buttonStyle(.borderless)
            .disabled(draft.password.isEmpty)
        }
        .accessibilityElement(children: .contain)
        .onChange(of: draft.password.isEmpty) { _, empty in
            if empty { draft.isShowingPassword = false }
        }
    }

    // Reserve the label's space while the keyboard is open. Inserting a
    // second line here would push the field and eye behind the pinned action.
    private var passwordCaption: some View {
        let showing = draft.isShowingPassword && !draft.password.isEmpty && scenePhase == .active
        return ZStack(alignment: .bottomLeading) {
            Text("Password")
                .font(.footnote)
                .foregroundStyle(fieldCaptionColor)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(showing ? 0 : 1)
                .accessibilityHidden(true)
            if showing {
                ScrollView(.horizontal) {
                    Text(verbatim: draft.password)
                        .font(.footnote.monospaced())
                        .fixedSize()
                        .textSelection(.disabled)
                        .privacySensitive()
                        .accessibilityLabel("Entered password")
                        .accessibilityValue(Text(verbatim: draft.password).speechSpellsOutCharacters())
                        .accessibilityIdentifier("TandemPasswordPreview")
                }
                .defaultScrollAnchor(.trailing)
                .defaultScrollAnchor(.leading, for: .alignment)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var passwordField: some View {
        VStack(alignment: .leading, spacing: 2) {
            passwordCaption
            SecureField("Password", text: $draft.password, prompt: Text("Required"))
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("Tandem password")
                // A wrapped caption can position the eye above the secure field.
                .accessibilitySortPriority(2)
                .accessibilityHint("Enter the password for your pump account")
                .privacySensitive()
                .redacted(reason: scenePhase == .active ? [] : .privacy)
                .focused(focusedField, equals: .password)
                .submitLabel(.done)
                .onSubmit { focusedField.wrappedValue = nil }
        }
        .padding(.vertical, 2)
    }

    private var emailField: some View {
        let label = Text("Tandem Source email")
        return VStack(alignment: .leading, spacing: 2) {
            label
                .font(.footnote)
                .foregroundStyle(fieldCaptionColor)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            TextField(text: $draft.username, prompt: Text("Required")) { label }
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(label)
                .accessibilityIdentifier("TandemSourceEmailField")
                .privacySensitive()
                .redacted(reason: scenePhase == .active ? [] : .privacy)
                .focused(focusedField, equals: .username)
                .submitLabel(.next)
                .onSubmit { focusedField.wrappedValue = .password }
        }
        .padding(.vertical, 2)
    }

    /// Tandem Source in the person's likely region, before sign-in finds the real one.
    private var resetPasswordURL: URL {
        (TandemRegion.detectionOrder(deviceRegion: Locale.current.region?.identifier).first ?? .us).sourceURL
    }
}
