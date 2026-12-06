import SwiftUI

struct TandemCredentialForm: View {
  @Environment(AppServices.self) private var services
  @Environment(\.editingScreenDepartureID) private var editingScreenDepartureID
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dismiss) private var dismiss
  /// Opened from setup: the first connection shows the setup steps and explains a rejected sign-in in place.
  var isSetup = false
  /// Settings shares one draft between its stack and split view; elsewhere the form keeps its own.
  @Environment(\.tandemAccountDraft) private var sharedDraft
  @State private var ownDraft = TandemAccountDraft()
  private var draft: TandemAccountDraft { sharedDraft ?? ownDraft }

  private var validation: CredentialValidationLifetime { draft.validation }
  private var isValidating: Bool { validation.isRunning }
  private var setupError: SetupError? {
    get { draft.setupError } nonmutating set { draft.setupError = newValue }
  }
  private var username: String {
    get { draft.username } nonmutating set { draft.username = newValue }
  }
  private var password: String {
    get { draft.password } nonmutating set { draft.password = newValue }
  }
  private var alert: CredentialAlert? {
    get { draft.alert } nonmutating set { draft.alert = newValue }
  }
  private var isShowingPassword: Bool {
    get { draft.isShowingPassword } nonmutating set { draft.isShowingPassword = newValue }
  }
  private var baselineUsername: String {
    get { draft.baselineUsername } nonmutating set { draft.baselineUsername = newValue }
  }
  private var baselineRegion: TandemRegion {
    get { draft.baselineRegion } nonmutating set { draft.baselineRegion = newValue }
  }
  private var isConfirmingRemoval: Bool {
    get { draft.isConfirmingRemoval } nonmutating set { draft.isConfirmingRemoval = newValue }
  }
  private var isEditing: Bool {
    get { draft.isEditing } nonmutating set { draft.isEditing = newValue }
  }
  @FocusState private var focusedField: CredentialField?

  private enum CredentialField { case username, password }

  var body: some View {
    accountScreen
    .scrollDismissesKeyboard(.interactively)
    .privacySensitive()
    .redacted(reason: scenePhase == .active ? [] : .privacy)
    .navigationTitle(isSetupForm ? "" : String(localized: "Tandem account"))
    .navigationBarTitleDisplayMode(.inline)
    // While a saved sign-in is edited, Cancel is the only way out; Back would duplicate it.
    .navigationBarBackButtonHidden(isEditing)
    .toolbar {
      if isEditing {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { discardDraft() }
            .disabled(isValidating)
        }
      }
    }
    // A shared draft outlives this view: Settings discards it when its page is left, so an edit survives the page
    // being rebuilt in the other container on resize.
    .onAppear { if sharedDraft == nil || !draft.hasChanges { load() } }
    .onDisappear { if sharedDraft == nil { discardDraft() } }
    .onChange(of: editingScreenDepartureID) { _, _ in discardDraft() }
    .onChange(of: scenePhase) { _, newPhase in
      // A revealed password must not survive backgrounding: the plain
      // TextField (unlike SecureField) would otherwise be captured in the
      // app-switcher snapshot and remain visible on return.
      if newPhase != .active {
        isShowingPassword = false
        password = ""
        validation.cancel()
      }
    }
    .alert(
      alert?.title ?? "",
      isPresented: Binding(
        get: { alert != nil },
        set: { isPresented in
          if !isPresented {
            alert = nil
          }
        }
      ),
      presenting: alert
    ) { _ in
      Button("OK", role: .cancel) {}
    } message: { alert in
      Text(alert.message)
    }
  }

  private var showsSavedAccount: Bool { services.credentialStore.hasStoredCredentials && !isEditing }
  private var isSetupForm: Bool { isSetup && !services.credentialStore.hasStoredCredentials }
  private var fieldCaptionColor: Color { setupError == nil ? .secondaryText : .statusNegative }

  private var accountActionsDisabled: Bool { isValidating || services.syncCoordinator.hasActiveSyncExecution }

  @ViewBuilder
  private var accountScreen: some View {
    if showsSavedAccount {
      Form {
        if services.credentialStore.needsDirectReconnect {
          Section {
            Button {
              validation.start { await reconnectSavedAccount() }
            } label: {
              if isValidating { ProgressView("Connecting to Tandem…") }
              else { Text("Reconnect to Tandem") }
            }
            .disabled(accountActionsDisabled)
          } footer: {
            Text(DeviceCopy.reconnectSavedSignIn(DeviceCopy.current))
              .foregroundStyle(Color.secondaryText)
          }
        }
        SavedTandemAccountSummary(
          username: baselineUsername, region: baselineRegion,
          isConnected: services.credentialStore.hasValidatedCredentials,
          checkedAt: services.credentialStore.validatedAt)
        Section {
          Button("Change sign-in") { isEditing = true }
            .disabled(accountActionsDisabled)
            .accessibilityIdentifier("EditSavedTandemAccount")
        }
        Section {
          Button("Remove account", role: .destructive) { isConfirmingRemoval = true }
            .foregroundStyle(Color.statusNegative)
            .disabled(accountActionsDisabled)
            .accessibilityIdentifier("RemoveTandemAccount")
            // Anchored to the button: an action sheet in compact width, a popover pointing here in regular width.
            .confirmationDialog("Remove your Tandem account?", isPresented: Bindable(draft).isConfirmingRemoval,
                                titleVisibility: .visible) {
              Button("Remove account", role: .destructive, action: delete)
              Button("Cancel", role: .cancel) {}
            } message: {
              Text(DeviceCopy.removalConfirmation(DeviceCopy.current))
            }
        }
        Section {
          // A plain row styled like a footer: a native section footer here did not grow with Dynamic Type.
          Text(DeviceCopy.removalExplanation(DeviceCopy.current))
            .font(.footnote)
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        }
        .listSectionSpacing(.compact)
      }
    } else if isSetupForm {
      SetupStepLayout(headerTopPadding: 0) {
        VStack(alignment: .leading, spacing: 24) {
          SetupStepIndicator(current: 1)
          SetupHeader(systemImage: "person", title: String(localized: "Connect your Tandem account"),
                      subtitle: String(localized: "Sign in with the account you use for Tandem Source."))
        }
      } content: {
        if let setupError {
          Section {
            SetupNotice(tone: .failure, title: setupError.title, message: setupError.message)
          }
        }
        credentialSection
      } actions: {
        connectButton
      }
    } else {
      Form { credentialSection }
        .setupActions { connectButton }
    }
  }

  private var credentialSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 2) {
        Text(isSetupForm ? "Tandem Source email" : "Username")
          .font(.footnote)
          .foregroundStyle(fieldCaptionColor)
          .accessibilityHidden(true)
        TextField("Username", text: Bindable(draft).username, prompt: Text("Tandem Source username"))
          .textContentType(.username)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityLabel("Tandem username")
          .accessibilityHint("Enter the username for your pump account")
          .focused($focusedField, equals: .username)
          .submitLabel(.next)
          .onSubmit { focusedField = .password }
      }
      .padding(.vertical, 2)

      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("Password")
            .font(.footnote)
            .foregroundStyle(fieldCaptionColor)
            .accessibilityHidden(true)
          Group {
            if isShowingPassword {
              TextField("Password", text: Bindable(draft).password, prompt: Text("Required"))
            } else {
              SecureField("Password", text: Bindable(draft).password, prompt: Text("Required"))
            }
          }
          .textContentType(.password)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityLabel("Tandem password")
          .accessibilityHint("Enter the password for your pump account")
          .focused($focusedField, equals: .password)
          .submitLabel(.done)
          .onSubmit { focusedField = nil }
        }
        .padding(.vertical, 2)

        Button(isShowingPassword ? "Hide password" : "Show password",
          systemImage: isShowingPassword ? "eye.slash" : "eye") {
          isShowingPassword.toggle()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .frame(minWidth: 44, minHeight: 44)
        .disabled(password.isEmpty)
      }
    } header: {
      if !isSetupForm {
        Text("Tandem Source")
          .foregroundStyle(Color.secondaryText)
      }
    } footer: {
      Group {
        if isSetupForm, setupError != nil {
          Text("\(Text("Forgot your password?").foregroundStyle(Color.secondaryText)) \(Text(resetPasswordLink))")
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        } else if isSetupForm {
          Text(DeviceCopy.setupKeychainNote(DeviceCopy.current))
            .foregroundStyle(Color.secondaryText)
        } else {
          Text(DeviceCopy.accountKeychainNote(DeviceCopy.current))
            .foregroundStyle(Color.secondaryText)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .disabled(isValidating)
  }

  private var connectButton: some View {
    SetupPrimaryButton(title: primaryActionTitle, isWorking: isValidating) {
      focusedField = nil
      validation.start { await validateAndSave(currentCredentials, detectingRegion: true) }
    }
    .disabled(!canUsePrimaryAction)
    .accessibilityHint(primaryActionHint)
    .accessibilityIdentifier("ConnectTandemButton")
  }

  private var currentCredentials: TandemCredentials {
    TandemCredentials(
      username: username.trimmingCharacters(in: .whitespacesAndNewlines),
      password: password,
      region: baselineRegion.rawValue
    )
  }

  enum ActionState: Equatable {
    case save
    case saveDisabled
  }

  static func actionState(username: String, password: String) -> ActionState {
    username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty ? .saveDisabled : .save
  }

  private var canUsePrimaryAction: Bool {
    Self.actionState(username: username, password: password) == .save
      && !isValidating
      && !services.syncCoordinator.hasActiveSyncExecution
  }

  private var primaryActionTitle: String {
    if isValidating {
      return "Connecting"
    }

    if isEditing { return "Save changes" }
    return setupError == nil ? "Connect" : "Try again"
  }

  /// Tandem Source in the person's likely region, before sign-in finds the real one.
  private var resetPasswordLink: AttributedString {
    var link = AttributedString(localized: "Reset it in Tandem Source")
    link.link = (TandemRegion.detectionOrder(deviceRegion: Locale.current.region?.identifier).first ?? .us).sourceURL
    link.underlineStyle = .single
    return link
  }

  private var primaryActionHint: String {
    "Validates your current Tandem login, then saves it on this device"
  }

  private func discardDraft() {
    focusedField = nil
    draft.discard(credentialStore: services.credentialStore, diagnostics: services.diagnosticsLogStore)
  }

  private func load() {
    draft.load(credentialStore: services.credentialStore, diagnostics: services.diagnosticsLogStore)
  }

  private func reconnectSavedAccount() async {
    do {
      guard services.credentialStore.needsDirectReconnect,
            let credentials = try services.credentialStore.load() else { return }
      await validateAndSave(credentials)
    } catch {
      alert = CredentialAlert(title: "Account unavailable", message: "Unlock your device and try again.")
    }
  }

  private func validateAndSave(_ entered: TandemCredentials, detectingRegion: Bool = false) async {
    guard !Task.isCancelled else { return }
    let revision = services.credentialStore.revision
    let isFirstConnection = !services.credentialStore.hasStoredCredentials
    do {
      // New or edited sign-ins find their region; a saved account reconnects
      // to the region it was found in until it is removed.
      let credentials: TandemCredentials
      if detectingRegion {
        credentials = try await services.dataSource.connect(
          entered, regions: TandemRegion.detectionOrder(deviceRegion: Locale.current.region?.identifier), timeZone: .current)
      } else {
        try await services.dataSource.validate(entered, timeZone: .current)
        credentials = entered
      }
      try Task.checkCancellation()
      guard revision == services.credentialStore.revision else { return }
      try services.credentialStore.saveValidated(credentials)
      isEditing = false
      baselineUsername = credentials.username
      baselineRegion = TandemRegion(rawValue: credentials.region) ?? .us
      password = ""
      isShowingPassword = false
      alert = nil
      setupError = nil
      services.diagnosticsLogStore.record(source: .credential, title: "Tandem account validated")
      // Setup continues on the screen that opened this one.
      if isFirstConnection { dismiss() }
    } catch {
      guard !Task.isCancelled, revision == services.credentialStore.revision else { return }
      let message = (error as? DirectTandemError)?.localizedDescription ?? "The sign-in could not be saved on this device. Try again."
      services.diagnosticsLogStore.record(source: .credential, severity: .warning, title: "Tandem account setup failed")
      if isSetupForm {
        setupError = error as? DirectTandemError == .credentialsRejected
          ? SetupError(title: String(localized: "Tandem didn’t accept this sign-in"),
                       message: String(localized: "Check the email and password you use for Tandem Source."))
          : SetupError(title: String(localized: "Couldn’t connect to Tandem"), message: message)
      } else {
        alert = CredentialAlert(title: "Account setup failed", message: message)
      }
    }
  }

  private func delete() {
    do {
      try services.credentialStore.delete()
      username = ""
      password = ""
      baselineUsername = ""
      baselineRegion = .us
      alert = nil
    } catch {
      services.diagnosticsLogStore.record(error: error, source: .credential, title: "Credentials removal failed")
      alert = CredentialAlert(
        title: "Remove failed",
        message: "Credentials could not be removed. Please try again."
      )
    }
  }
}

private struct SavedTandemAccountSummary: View {
  let username: String
  let region: TandemRegion
  var isConnected = true
  var checkedAt: Date?

  var body: some View {
    Section {
      LabeledContent("Username") {
        Text(username)
          .foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel("Tandem username")
      .accessibilityValue(username)
      LabeledContent("Region") {
        Text(region.title)
          .foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
      }
      LabeledContent {
        Text(isConnected ? "Connected" : "Needs reconnecting")
          .foregroundStyle(Color.secondaryText)
      } label: {
        Text("Status")
        if let checkedAt {
          Text("Checked \(SyncHomeStatus.relativeDateTime(checkedAt))")
            .foregroundStyle(Color.secondaryText)
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("TandemConnectionStatus")
    }
  }
}

struct SetupError: Equatable {
  let title: String
  let message: String
}

struct CredentialAlert: Identifiable {
  let id = UUID()
  let title: String
  let message: String
}

#if DEBUG
#Preview("Saved Tandem account") {
  NavigationStack {
    Form {
      SavedTandemAccountSummary(username: "demo@example.com", region: .us, checkedAt: .now)
    }
    .navigationTitle("Tandem account")
  }
}
#endif
