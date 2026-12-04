import SwiftUI

struct TandemCredentialForm: View {
  @Environment(AppServices.self) private var services
  @Environment(\.editingScreenDepartureID) private var editingScreenDepartureID
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dismiss) private var dismiss
  @State private var validation = CredentialValidationLifetime()
  /// Opened from setup: the first connection shows the setup steps and explains a rejected sign-in in place.
  var isSetup = false
  @State private var setupError: SetupError?

  @State private var username = ""
  @State private var password = ""
  @State private var alert: CredentialAlert?
  @State private var isShowingPassword = false
  private var isValidating: Bool { validation.isRunning }
  @State private var baselineUsername = ""
  @State private var baselineRegion = TandemRegion.us
  @State private var isConfirmingRemoval = false
  @State private var isEditing = false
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
    .onAppear(perform: load)
    .onDisappear(perform: discardDraft)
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
    .confirmationDialog("Remove your Tandem account?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
      Button("Remove account", role: .destructive, action: delete)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("PumpSync stops syncing and deletes the saved sign-in from this iPhone. Records already in Apple Health stay there.")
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
            Text("Use the sign-in saved on this iPhone to connect directly to Tandem.")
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
        }
        Section {
          // A plain row styled like a footer: a native section footer here did not grow with Dynamic Type.
          Text("Removes the sign-in from this iPhone and stops syncing. Records already in Apple Health stay there.")
            .font(.footnote)
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        }
        .listSectionSpacing(.compact)
      }
    } else {
      Form {
        if isSetupForm {
          Section {
            VStack(alignment: .leading, spacing: 24) {
              SetupStepIndicator(current: 1)
              SetupHeader(systemImage: "person", title: String(localized: "Connect your Tandem account"),
                          subtitle: String(localized: "Sign in with the account you use for Tandem Source."))
            }
            .setupBareRow()
          }
          if let setupError {
            Section {
              SetupNotice(tone: .failure, title: setupError.title, message: setupError.message)
            }
          }
        }
        Section {
          VStack(alignment: .leading, spacing: 2) {
            Text(isSetupForm ? "Tandem Source email" : "Username")
              .font(.footnote)
              .foregroundStyle(fieldCaptionColor)
              .accessibilityHidden(true)
            TextField("Username", text: $username, prompt: Text("Tandem Source username"))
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
                  TextField("Password", text: $password, prompt: Text("Required"))
                } else {
                  SecureField("Password", text: $password, prompt: Text("Required"))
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
              Text("PumpSync checks this sign-in with Tandem, finds your region, then saves it in this iPhone’s Keychain. It is never sent anywhere else.")
                .foregroundStyle(Color.secondaryText)
            } else {
              Text("PumpSync checks this sign-in with Tandem, finds your Tandem Source region, then saves the sign-in in this iPhone’s Keychain. It is never sent anywhere else.")
                .foregroundStyle(Color.secondaryText)
            }
          }
          .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(isValidating)
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        Button {
          focusedField = nil
          validation.start { await validateAndSave(currentCredentials, detectingRegion: true) }
        } label: {
          HStack(spacing: 8) {
            if isValidating { ProgressView().tint(.white) }
            Text(primaryActionTitle)
              .fontWeight(.semibold)
              .multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)
          }
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .tint(Color("ProminentActionColor"))
        .controlSize(.large)
        .frame(minHeight: 44)
        .disabled(!canUsePrimaryAction)
        .accessibilityHint(primaryActionHint)
        .accessibilityIdentifier("ConnectTandemButton")
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
      }
    }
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
    validation.cancel()
    focusedField = nil
    password = ""
    isShowingPassword = false
    load()
    isEditing = false
    alert = nil
    isConfirmingRemoval = false
    setupError = nil
  }

  private func load() {
    username = ""
    baselineUsername = ""
    baselineRegion = .us
    do {
      guard let credentials = try services.credentialStore.load() else {
        return
      }

      // The password is intentionally not loaded into view state: doing so
      // put the plaintext password one tap ("Show password") away from
      // anyone with momentary access to an unlocked device. The entered
      // password validates the current Tandem login, not the saved password.
      username = credentials.username
      baselineUsername = credentials.username
      baselineRegion = TandemRegion(rawValue: credentials.region) ?? .us
    } catch {
      services.diagnosticsLogStore.record(source: .credential, severity: .error, title: "Credentials unavailable", message: error.localizedDescription)
    }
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

private struct SetupError: Equatable {
  let title: String
  let message: String
}

private struct CredentialAlert: Identifiable {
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
