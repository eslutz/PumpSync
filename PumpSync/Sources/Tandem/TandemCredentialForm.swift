import SwiftUI

struct TandemCredentialForm: View {
  enum Screen { case account, manageConnection, syncRecovery }

  @Environment(AppServices.self) private var services
  @Environment(\.editingScreenDepartureID) private var editingScreenDepartureID
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dismiss) private var dismiss
  @Environment(\.settingsPageRoutes) private var settingsPageRoutes
  var screen: Screen = .account
  var setupProgress: SetupStepIndicator?
  /// Settings shares one draft between its stack and split view; elsewhere the form keeps its own.
  @Environment(\.tandemAccountDraft) private var sharedDraft
  @State private var ownDraft = TandemAccountDraft()
  @State private var isConfirmingDisconnect = false
  @ScaledMetric(relativeTo: .body) private var manageLabelPointSize: CGFloat = 17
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
  private var edit: TandemAccountDraft.Edit? {
    if screen == .syncRecovery, services.credentialStore.hasStoredCredentials { return .reconnect }
    return screen == .manageConnection || setupProgress != nil ? draft.edit : nil
  }
  private var isEditing: Bool { edit != nil }
  @FocusState private var focusedField: CredentialField?

  private enum CredentialField { case username, password }

  var body: some View {
    accountScreen
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(navigationTitle)
    .navigationBarTitleDisplayMode(.inline)
    // While a saved sign-in is edited, Cancel is the only way out; Back would duplicate it.
    .navigationBarBackButtonHidden(isEditing)
    .toolbar {
      if isEditing {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            discardDraft()
            if screen == .syncRecovery { dismiss() }
          }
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
      if newPhase != .active {
        isShowingPassword = false
      }
      // Face ID for Password AutoFill temporarily makes the scene inactive.
      if newPhase == .background {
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
  private var isSetupForm: Bool { setupProgress != nil && !showsSavedAccount }
  private var fieldCaptionColor: Color { setupError == nil ? .secondaryText : .statusNegative }

  private var accountActionsDisabled: Bool { isValidating || services.syncCoordinator.hasActiveSyncExecution }

  private var navigationTitle: LocalizedStringKey {
    if setupProgress != nil { return "" }
    switch edit {
    case .updatePassword: return "Update saved password"
    case .reconnect: return "Sign in again"
    case .switchAccount: return "Switch Tandem account"
    case .setup, nil: return screen == .manageConnection ? "Manage connection" : "Tandem account"
    }
  }

  @ViewBuilder
  private var accountScreen: some View {
    if let progress = setupProgress {
      SetupStepLayout(headerTopPadding: 0) {
        VStack(alignment: .leading, spacing: 24) {
          SetupStepIndicator(current: progress.current, available: progress.available) { step in
            progress.onSelect(step)
            dismiss()
          }
          SetupHeader(systemImage: "person", title: String(localized: "Connect your Tandem account"),
                      subtitle: String(localized: "Sign in with the account you use for Tandem Source."))
        }
      } content: {
        if showsSavedAccount {
          Section { savedAccountSummary }
          Section {
            Button("Change sign-in") { beginEditing(.setup) }
              .disabled(accountActionsDisabled)
              .accessibilityIdentifier("EditSavedTandemAccount")
          }
        } else {
          if let setupError {
            Section {
              SetupNotice(tone: .failure, title: setupError.title, message: setupError.message)
            }
          }
          credentialSection
        }
      } actions: {
        if showsSavedAccount {
          SetupPrimaryButton(title: String(localized: "Continue")) {
            progress.onSelect(.health)
            dismiss()
          }
          .disabled(!services.credentialStore.hasValidatedCredentials)
          .accessibilityIdentifier("ContinueFromTandemButton")
        } else {
          connectButton
        }
      }
    } else if screen == .manageConnection && !isEditing {
      managementScreen
    } else if showsSavedAccount {
      savedAccountScreen
    } else {
      Form { credentialSection }
        .setupActions { connectButton }
    }
  }

  private var savedAccountSummary: some View {
    SavedTandemAccountSummary(username: baselineUsername, region: baselineRegion,
                              isConnected: services.credentialStore.hasValidatedCredentials)
  }

  private var savedAccountScreen: some View {
    Form {
      Section {
        savedAccountSummary
        Button {
          settingsPageRoutes.wrappedValue.append(.manageTandemConnection)
        } label: {
          HStack {
            Text("Manage connection")
              .font(.system(size: manageLabelPointSize))
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.tertiary)
              .accessibilityHidden(true)
          }
          .foregroundStyle(.primary)
          .contentShape(Rectangle())
        }
        .accessibilityIdentifier("ManageTandemConnection")
      } footer: {
        if !services.credentialStore.hasValidatedCredentials {
          Text("Syncing is paused.")
            .foregroundStyle(Color.secondaryText)
        }
      }
    }
  }

  private var managementScreen: some View {
    let connected = services.credentialStore.hasValidatedCredentials
    return Form {
      if services.credentialStore.hasStoredCredentials {
        Section {
          managementLink(connected ? "Update saved password" : "Sign in again",
                         detail: connected ? "Replace the password PumpSync uses." : "Use your current Tandem password.",
                         edit: connected ? .updatePassword : .reconnect)
            .accessibilityIdentifier("EditSavedTandemAccount")
          managementLink("Switch Tandem account", detail: "Sign in with a different email.", edit: .switchAccount)
            .accessibilityIdentifier("SwitchTandemAccount")
        } header: {
          Text(baselineUsername)
            .textCase(nil)
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .privacySensitive()
            .redacted(reason: scenePhase == .active ? [] : .privacy)
        }
        Section {
          Button("Disconnect Tandem", role: .destructive) { isConfirmingDisconnect = true }
            .foregroundStyle(Color.statusNegative)
            .disabled(accountActionsDisabled)
            .accessibilityIdentifier("DisconnectTandemAccount")
        }
      }
    }
    .alert("Disconnect Tandem?", isPresented: $isConfirmingDisconnect) {
      Button("Cancel", role: .cancel) {}
      Button("Disconnect", role: .destructive, action: disconnect)
    } message: {
      Text("PumpSync will remove the saved Tandem sign-in from this device and stop syncing. Records already in Apple Health will stay there.")
    }
  }

  private func managementLink(_ title: LocalizedStringKey, detail: LocalizedStringKey,
                              edit: TandemAccountDraft.Edit) -> some View {
    Button { beginEditing(edit) } label: {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).foregroundStyle(.primary)
          Text(detail).font(.subheadline).foregroundStyle(Color.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .contentShape(Rectangle())
    }
    .accessibilityLabel(Text(title))
    .accessibilityHint(Text(detail))
    .disabled(accountActionsDisabled)
  }

  private func beginEditing(_ edit: TandemAccountDraft.Edit) {
    draft.edit = edit
    username = edit == .switchAccount ? "" : baselineUsername
  }

  private var credentialSection: some View {
    Section {
      if edit?.usesSavedEmail == true {
        TandemAccountEmail(username: baselineUsername)
      } else {
        usernameField
      }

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
          .privacySensitive()
          .redacted(reason: scenePhase == .active ? [] : .privacy)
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
        } else if edit?.usesSavedEmail == true {
          Text("PumpSync checks this sign-in with Tandem and saves it in Keychain on this device.")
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

  private var usernameField: some View {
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
        .privacySensitive()
        .redacted(reason: scenePhase == .active ? [] : .privacy)
        .focused($focusedField, equals: .username)
        .submitLabel(.next)
        .onSubmit { focusedField = .password }
    }
    .padding(.vertical, 2)
  }

  private var connectButton: some View {
    SetupPrimaryButton(title: primaryActionTitle, isWorking: isValidating) {
      focusedField = nil
      let entered = currentCredentials
      let detectingRegion = edit?.usesSavedEmail != true
      validation.start { await validateAndSave(entered, detectingRegion: detectingRegion) }
    }
    .disabled(!canUsePrimaryAction)
    .accessibilityHint(primaryActionHint)
    .accessibilityIdentifier("ConnectTandemButton")
  }

  private var currentCredentials: TandemCredentials {
    TandemCredentials(
      username: edit?.usesSavedEmail == true ? baselineUsername : username.trimmingCharacters(in: .whitespacesAndNewlines),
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
    Self.actionState(username: currentCredentials.username, password: password) == .save
      && !isValidating
      && !services.syncCoordinator.hasActiveSyncExecution
  }

  private var primaryActionTitle: String {
    if isValidating {
      return "Connecting"
    }

    switch edit {
    case .updatePassword, .setup: return String(localized: "Save changes")
    case .reconnect: return String(localized: "Sign in again")
    case .switchAccount: return String(localized: "Switch account")
    case nil: return setupError == nil ? String(localized: "Connect") : String(localized: "Try again")
    }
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

  private func validateAndSave(_ entered: TandemCredentials, detectingRegion: Bool) async {
    guard !Task.isCancelled else { return }
    let revision = services.credentialStore.revision
    let isFirstConnection = !services.credentialStore.hasStoredCredentials
    do {
      // New accounts find their region. Reconnecting and updating the saved password validate the existing account.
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
      draft.edit = nil
      username = credentials.username
      baselineUsername = credentials.username
      baselineRegion = TandemRegion(rawValue: credentials.region) ?? .us
      password = ""
      isShowingPassword = false
      alert = nil
      setupError = nil
      services.diagnosticsLogStore.record(source: .credential, title: "Tandem account validated")
      if isFirstConnection || screen == .syncRecovery { dismiss() }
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

  private func disconnect() {
    guard !accountActionsDisabled else {
      alert = CredentialAlert(title: String(localized: "Sync in progress"),
                              message: String(localized: "Disconnect Tandem after the current sync finishes."))
      return
    }
    do {
      try services.credentialStore.delete()
      discardDraft()
      dismiss()
    } catch {
      services.diagnosticsLogStore.record(error: error, source: .credential, title: "Credentials removal failed")
      alert = CredentialAlert(
        title: String(localized: "Couldn’t disconnect Tandem"),
        message: String(localized: "The saved sign-in could not be removed. Try again.")
      )
    }
  }
}

private struct SavedTandemAccountSummary: View {
  let username: String
  let region: TandemRegion
  var isConnected = true

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Image(systemName: isConnected ? "checkmark.circle.fill" : "exclamationmark.triangle")
        .foregroundStyle(isConnected ? Color.statusPositive : Color.statusWarning)
        .accessibilityHidden(true)
      Text(isConnected ? "Connected to Tandem" : "Sign-in needed")
        .font(.body.weight(.semibold))
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("TandemConnectionStatus")
    }
    TandemAccountEmail(username: username)
    LabeledContent("Region") {
      Text(region.title)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct TandemAccountEmail: View {
  @Environment(\.scenePhase) private var scenePhase
  let username: String

  var body: some View {
    LabeledContent("Email") {
      Text(username)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Tandem email")
    .accessibilityValue(username)
    .accessibilityIdentifier("SavedTandemEmail")
    .privacySensitive()
    .redacted(reason: scenePhase == .active ? [] : .privacy)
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
      Section { SavedTandemAccountSummary(username: "demo@example.com", region: .us) }
    }
    .navigationTitle("Tandem account")
  }
}
#endif
