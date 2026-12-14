import SwiftUI

struct TandemCredentialForm: View {
  enum Screen { case account, manageConnection, syncRecovery }

  @Environment(AppServices.self) private var services
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dismiss) private var dismiss
  var screen: Screen = .account
  var setupProgress: SetupStepIndicator?
  /// Settings shares one draft between its stack and split view; elsewhere the form keeps its own.
  @Environment(\.tandemAccountDraft) private var sharedDraft
  @State private var ownDraft = TandemAccountDraft()
  @State private var disconnectRevision: Int?
  private var draft: TandemAccountDraft { sharedDraft ?? ownDraft }

  @AccessibilityFocusState private var errorFocused: Bool
  private var validation: CredentialValidationLifetime { draft.validation }
  private var isValidating: Bool { validation.isRunning }
  private var edit: TandemAccountDraft.Edit? {
    if screen == .syncRecovery, services.credentialStore.hasStoredCredentials { return .reconnect }
    return screen == .manageConnection || setupProgress != nil ? draft.edit : nil
  }
  private var isEditing: Bool { edit != nil }
  @FocusState private var focusedField: CredentialField?

  var body: some View {
    accountScreen
      .modifier(BackgroundPrivacyCover())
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
            .disabled(services.credentialStore.isUpdating)
          }
        }
      }
      .keepsNavigationActionsVisible(isEditing)
      // A shared draft outlives this view: Settings discards it when its page is left, so an edit survives the page
      // being rebuilt in the other container on resize.
      .task(id: profileRevision) {
        if services.credentialStore.readIssue != nil { draft.clear() }
        else { await draft.load(credentialStore: services.credentialStore, diagnostics: services.diagnosticsLogStore) }
      }
      .onDisappear { if sharedDraft == nil { draft.clear() } }
      .onChange(of: scenePhase) { _, newPhase in
        if newPhase != .active {
          draft.isShowingPassword = false
        }
        // Face ID for Password AutoFill temporarily makes the scene inactive.
        if newPhase == .background {
          draft.password = ""
          validation.cancel()
        }
      }
      .alert(
        draft.alert?.title ?? "",
        isPresented: Binding(
          get: { draft.alert != nil },
          set: { isPresented in
            if !isPresented {
              draft.alert = nil
            }
          }
        ),
        presenting: draft.alert
      ) { _ in
        Button("OK", role: .cancel) {}
      } message: { alert in
        Text(alert.message)
      }
  }

  // A successful validation changes the stored revision. Wait until its
  // draft updates have finished before refreshing the saved account page.
  private var profileRevision: Int? {
    if isValidating && services.credentialStore.readIssue == nil { return nil }
    return services.credentialStore.revision
  }

  private var showsSavedAccount: Bool { services.credentialStore.hasStoredCredentials && !isEditing }
  private var isSetupForm: Bool { setupProgress != nil && !showsSavedAccount }

  private var accountActionsDisabled: Bool {
    isValidating || services.credentialStore.isUpdating || services.syncCoordinator.hasActiveSyncExecution
  }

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
    if let issue = services.credentialStore.readIssue {
      TandemSignInUnavailableView(issue: issue)
    } else if services.credentialStore.hasStoredCredentials && draft.baselineUsername.isEmpty && !draft.hasChanges {
      ProgressView("Checking saved sign-in…")
    } else if let progress = setupProgress {
      SetupStepLayout {
        VStack(alignment: .leading, spacing: 20) {
          SetupStepIndicator(current: progress.current, available: progress.available) { step in
            progress.onSelect(step)
            dismiss()
          }
          SetupHeader(
            systemImage: "person",
            title: showsSavedAccount ? String(localized: "Tandem account") : String(localized: "Connect to Tandem"),
            subtitle: showsSavedAccount
              ? String(localized: "Check which account you want to sync.")
              : nil
          )
        }
      } content: {
        if showsSavedAccount {
          Section {
            connectionStatus
            accountDetails
          }
          Section {
            Button("Change sign-in") { beginEditing(.setup) }
              .disabled(accountActionsDisabled)
              .accessibilityIdentifier("EditSavedTandemAccount")
          }
        } else {
          if let setupError = draft.setupError {
            Section {
              SetupNotice(tone: .failure, title: setupError.title, message: setupError.message)
                .accessibilityFocused($errorFocused)
                .onAppear { errorFocused = true }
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

  private var connectionStatus: some View {
    TandemConnectionStatus(isConnected: services.credentialStore.hasValidatedCredentials)
  }

  private var accountDetails: some View {
    TandemAccountDetails(username: draft.baselineUsername, region: draft.baselineRegion)
  }

  private var savedAccountScreen: some View {
    Form {
      Section {
        connectionStatus
        NavigationLink(value: SettingsStackItem.route(.manageTandemConnection)) {
          Text("Manage connection")
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("ManageTandemConnection")
      } footer: {
        if !services.credentialStore.hasValidatedCredentials {
          Text("Syncing is paused.")
            .foregroundStyle(Color.secondaryText)
        }
      }
      Section { accountDetails }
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
          TandemAccountEmail(username: draft.baselineUsername, style: .heading)
        }
        Section {
          Button("Disconnect Tandem", role: .destructive) {
            disconnectRevision = services.credentialStore.revision
          }
            .foregroundStyle(Color.statusNegative)
            .disabled(accountActionsDisabled)
            .accessibilityIdentifier("DisconnectTandemAccount")
        }
      }
    }
    .alert("Disconnect Tandem?", isPresented: Binding(
      get: { disconnectRevision != nil },
      set: { if !$0 { disconnectRevision = nil } }
    ), presenting: disconnectRevision) { revision in
      Button("Cancel", role: .cancel) {}
      Button("Disconnect", role: .destructive) { Task { await disconnect(revision: revision) } }
    } message: { _ in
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
        Image(systemName: "chevron.forward")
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
    draft.username = edit == .switchAccount ? "" : draft.baselineUsername
  }

  private var credentialSection: some View {
    TandemCredentialFields(draft: draft, focusedField: $focusedField, isSetupForm: isSetupForm,
                           usesSavedEmail: edit?.usesSavedEmail == true)
  }

  private var connectButton: some View {
    SetupPrimaryButton(title: primaryActionTitle, isWorking: isValidating) {
      focusedField = nil
      draft.isShowingPassword = false
      let entered = currentCredentials
      let detectingRegion = edit?.usesSavedEmail != true
      let shouldDismiss = !services.credentialStore.hasStoredCredentials || screen == .syncRecovery
      let isSetup = isSetupForm
      validation.start {
        let saved = await draft.validateAndSave(entered, detectingRegion: detectingRegion, isSetupForm: isSetup,
                                                dataSource: services.dataSource, credentialStore: services.credentialStore,
                                                diagnostics: services.diagnosticsLogStore)
        if saved && shouldDismiss { dismiss() }
      }
    }
    .disabled(!canUsePrimaryAction)
    .accessibilityHint(primaryActionHint)
    .accessibilityIdentifier("ConnectTandemButton")
    // Keep the full editor above the scroll edge when iOS reveals the caret.
    .padding(.top, focusedField == nil ? 0 : 4)
  }

  private var currentCredentials: TandemCredentials {
    TandemCredentials(
      username: edit?.usesSavedEmail == true ? draft.baselineUsername : draft.username.trimmingCharacters(in: .whitespacesAndNewlines),
      password: draft.password,
      region: draft.baselineRegion.rawValue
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
    !accountActionsDisabled && Self.actionState(username: currentCredentials.username, password: draft.password) == .save
  }

  private var primaryActionTitle: String {
    if isValidating {
      return "Connecting"
    }

    switch edit {
    case .updatePassword, .setup: return String(localized: "Save")
    case .reconnect: return String(localized: "Sign in")
    case .switchAccount: return String(localized: "Switch account")
    case nil: return draft.setupError == nil ? String(localized: "Connect") : String(localized: "Try again")
    }
  }

  private var primaryActionHint: String {
    "Validates your current Tandem login, then saves it on this device"
  }

  private func discardDraft() {
    focusedField = nil
    draft.discard()
  }

  private func disconnect(revision: Int) async {
    guard !accountActionsDisabled else {
      draft.alert = CredentialAlert(title: String(localized: "Sync in progress"),
                              message: String(localized: "Disconnect Tandem after the current sync finishes."))
      return
    }
    do {
      try await services.credentialStore.delete(matching: revision)
      draft.clear()
      dismiss()
    } catch CredentialSaveError.changed {
      draft.alert = CredentialAlert(title: String(localized: "Tandem account changed"),
                                    message: String(localized: "Review the current account before disconnecting."))
    } catch {
      services.diagnosticsLogStore.record(error: error, source: .credential, title: "Credentials removal failed")
      draft.alert = CredentialAlert(
        title: String(localized: "Couldn’t disconnect Tandem"),
        message: String(localized: "The saved sign-in could not be removed. Try again.")
      )
    }
  }
}

private struct TandemConnectionStatus: View {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  let isConnected: Bool

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      if dynamicTypeSize < .accessibility3 {
        Image(systemName: isConnected ? "checkmark.circle.fill" : "exclamationmark.triangle")
          .foregroundStyle(isConnected ? Color.statusPositive : Color.statusWarning)
          .accessibilityHidden(true)
      }
      Text(isConnected ? "Connected to Tandem" : "Sign-in needed")
        .font(.body.weight(.semibold))
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("TandemConnectionStatus")
    }
  }
}

private struct TandemAccountDetails: View {
  let username: String
  let region: TandemRegion

  var body: some View {
    TandemAccountEmail(username: username)
    LabeledContent("Region") {
      Text(region.title)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct TandemAccountEmail: View {
  enum Style { case row, heading }

  @Environment(\.scenePhase) private var scenePhase
  let username: String
  var style: Style = .row

  var body: some View {
    let address = Text(username).fixedSize(horizontal: false, vertical: true)
    Group {
      switch style {
      case .row:
        LabeledContent("Email") { address.foregroundStyle(.primary) }
      case .heading:
        // Hiding a LabeledContent label in a section header still makes VoiceOver read it.
        address.textCase(nil).foregroundStyle(Color.secondaryText)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Tandem email")
    .accessibilityValue(username)
    .accessibilityIdentifier("SavedTandemEmail")
    .privacySensitive()
    .redacted(reason: scenePhase == .active ? [] : .privacy)
  }
}

#if DEBUG
#Preview("Saved Tandem account") {
  NavigationStack {
    Form {
      Section {
        TandemConnectionStatus(isConnected: true)
        NavigationLink("Manage connection", value: SettingsStackItem.route(.manageTandemConnection))
      }
      Section { TandemAccountDetails(username: "demo@example.com", region: .us) }
    }
    .navigationTitle("Tandem account")
  }
}
#endif
