import SwiftUI
import SwiftData
import PhotosUI
import os

/// Unified form view for creating and editing cats.
/// Supports onboarding, add, and edit modes with adaptive UI.
struct CatFormView: View {
    let mode: CatFormMode
    let onDelete: (() -> Void)?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.haptics) private var haptics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.careTaskWriter) private var careTaskWriter
    @Environment(\.reportCatDeletionFailure) private var reportCatDeletionFailure

    // MARK: - Form State
    @State private var formData: CatFormData
    @State private var hasChangedPhoto = false
    @State private var showingDeleteConfirmation = false
    @State private var deletionFailureHandoff = CatDeletionFailureHandoff()

    // MARK: - Focus State
    @FocusState private var focusedField: CatFormData.Field?

    private static let logger = Logger(subsystem: "com.berkecankizildemir.CatCareCalendar", category: "CatForm")

    // MARK: - Initialization
    init(mode: CatFormMode, onDelete: (() -> Void)? = nil) {
        self.mode = mode
        self.onDelete = onDelete

        // Initialize form data based on mode
        switch mode {
        case .onboarding:
            _formData = State(initialValue: CatFormData(from: OnboardingManager.shared.tempCatData))
        case .add:
            _formData = State(initialValue: CatFormData())
        case .edit(let cat):
            _formData = State(initialValue: CatFormData(from: cat))
        }
    }

    // MARK: - Computed Properties
    private var navigationTitle: String {
        switch mode {
        case .onboarding:
            return "" // No title for onboarding
        case .add:
            return String(localized: .catAddTitle)
        case .edit:
            return String(localized: .catEditTitle)
        }
    }

    private var existingCat: Cat? {
        switch mode {
        case .onboarding, .add:
            return nil
        case .edit(let cat):
            return cat
        }
    }

    private var isSaveEnabled: Bool {
        switch mode {
        case .onboarding:
            return formData.isNameValid && !formData.isLoadingPhoto
        case .add:
            return formData.isNameValid && formData.rejectedField == nil
                && !formData.isLoading && !formData.isLoadingPhoto
        case .edit(let cat):
            return formData.isNameValid && formData.rejectedField == nil
                && !formData.isLoading && !formData.isLoadingPhoto
                && (formData.hasChanges(comparedTo: cat) || hasChangedPhoto)
        }
    }

    private var hasUnsavedChanges: Bool {
        switch mode {
        case .onboarding:
            return false
        case .add:
            return !formData.name.isEmpty
                || formData.gender != .unknown
                || !formData.ageText.isEmpty
                || !formData.breed.isEmpty
                || !formData.weight.isEmpty
                || !formData.medicalNotes.isEmpty
                || !formData.medicalConditions.isEmpty
                || formData.hasPhoto
        case .edit(let cat):
            return formData.hasChanges(comparedTo: cat) || hasChangedPhoto
        }
    }

    // MARK: - Body
    var body: some View {
        VStack(spacing: 0) {
            // Main content in NavigationStack (only for add/edit modes)
            if case .onboarding = mode {
                mainContent
            } else {
                NavigationStack {
                    mainContent
                        // What changes during a save would be lost when the form closes.
                        .disabled(formData.isLoading)
                        .navigationTitle(navigationTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                SheetDismissButton(hasUnsavedChanges: hasUnsavedChanges, onDismiss: dismiss.callAsFunction)
                                .disabled(formData.isLoading)
                                .accessibilityIdentifier("catForm.cancelButton")
                            }

                            ToolbarItem(placement: .confirmationAction) {
                                if formData.isLoading {
                                    SheetSavingIndicator()
                                } else {
                                    SheetConfirmButton {
                                        focusedField = nil // Commit any active text field edits
                                        saveCat()
                                    }
                                    .disabled(!isSaveEnabled)
                                    .accessibilityIdentifier("catForm.saveButton")
                                }
                            }
                        }
                }
            }

            // Onboarding bottom buttons
            if case .onboarding(_, let onSkip) = mode {
                OnboardingActionFooter {
                    Button(action: {
                        focusedField = nil // Commit any active text field edits
                        saveCat()
                    }) {
                        Text(.onboardingFirstCatContinue)
                            .font(.headline)
                            .foregroundStyle(isSaveEnabled ? .white : .gray)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .frame(minHeight: 50)
                            .background(
                                RoundedRectangle(cornerRadius: 25)
                                    .fill(isSaveEnabled ? Color.blue : Color.gray.opacity(0.3))
                            )
                    }
                    .accessibilityIdentifier("onboarding.firstCat.continueButton")
                    .disabled(!isSaveEnabled)
                } secondaryAction: {
                    OnboardingSkipButton(title: .onboardingFirstCatSkip, action: onSkip)
                    .accessibilityIdentifier("onboarding.firstCat.skipButton")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .interactiveDismissDisabled(hasUnsavedChanges || formData.isLoading)
        .photosPicker(isPresented: $formData.isShowingPhotoLibrary, selection: $formData.selectedPhoto, matching: .images)
        .alert(String(localized: .catEditDeleteConfirmationTitle), isPresented: $showingDeleteConfirmation) {
            Button(String(localized: .actionCancel), role: .cancel) { }
            Button(String(localized: .actionDelete), role: .destructive) {
                deleteCat()
            }
        } message: {
            // Guarded on `modelContext`: SwiftUI can re-evaluate this closure during a body pass
            // after `deleteCat()` has removed `cat` from the store, and reading a property on an
            // invalidated `@Model` traps.
            if case .edit(let cat) = mode, cat.modelContext != nil {
                Text(.catEditDeleteConfirmationMessage(cat.name))
            }
        }
        .fullScreenCover(isPresented: $formData.showingCamera) {
            CameraCaptureFlowView(image: $formData.capturedImage, isPresented: $formData.showingCamera)
        }
        .alert(String(localized: .catAddCameraPermissionTitle), isPresented: $formData.showingCameraPermissionAlert) {
            Button(String(localized: .catAddSettings)) {
                openURL.openAppSettings()
            }
            Button(String(localized: .actionCancel), role: .cancel) { }
        } message: {
            Text(.catAddCameraPermissionMessage)
        }
        .alert(String(localized: .catPhotoNotSavedTitle), isPresented: $formData.showingPhotoNotSavedAlert) {
            Button(String(localized: .catPhotoTryAgain)) {
                saveCat()
            }
            .keyboardShortcut(.defaultAction)
            Button(String(localized: .catPhotoSaveWithout)) {
                saveCat(includingPhoto: false)
            }
            Button(String(localized: .actionCancel), role: .cancel) { }
        } message: {
            Text(.catPhotoNotSavedMessage)
        }
        .onAppear {
            deletionFailureHandoff.screenDidAppear()
        }
        .onDisappear {
            deletionFailureHandoff.screenDidLeave()
        }
        .onChange(of: formData.selectedPhoto) { _, newValue in
            loadSelectedPhoto(newValue)
        }
        .onChange(of: formData.capturedImage) { _, newValue in
            if newValue != nil {
                formData.preparedPhotoData = nil // Clear the picked photo when camera image is captured
                discardPhotoPick()
                hasChangedPhoto = true
            }
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        ScrollViewReader { scrollView in
            ScrollView {
                VStack(spacing: 24) {
                    // Header (only for onboarding)
                    if case .onboarding = mode {
                        onboardingHeader
                    }

                    // Photo Section
                    PhotoPickerSection(
                        formData: $formData,
                        hasChangedPhoto: $hasChangedPhoto,
                        existingCat: existingCat,
                        onRetryPhotoLoad: retryPhotoLoad,
                        onChooseFromLibrary: openPhotoLibrary,
                        onTakePhoto: openCamera,
                        onRemovePhoto: removePhoto
                    )

                    // Essential Fields
                    if case .onboarding = mode {
                        EssentialFieldsSection(formData: $formData, focusedField: $focusedField, showsAgeAndGender: false)
                    } else {
                        EssentialFieldsSection(formData: $formData, focusedField: $focusedField)
                    }

                    // Advanced Section (not shown in onboarding)
                    if case .onboarding = mode {
                        // Skip advanced section for onboarding
                    } else {
                        AdvancedFieldsSection(formData: $formData, focusedField: $focusedField)
                    }

                    // Delete Section (only for edit mode)
                    if case .edit = mode {
                        deleteSection
                    }

                    // Bottom spacing for onboarding buttons
                    if case .onboarding = mode {
                        Spacer().frame(height: 120)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .onChange(of: formData.rejectedField) { _, field in
                // The reason comes in under its field, where the keyboard would hide it.
                guard let field else { return }
                withAnimation(reduceMotion ? nil : Motion.standard) {
                    scrollView.scrollTo(field)
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .dismissKeyboardOnTap()
    }

    // MARK: - Background View
    @ViewBuilder
    private var backgroundView: some View {
        switch mode {
        case .onboarding:
            Theme.background
        case .add, .edit:
            Color(.systemGroupedBackground)
        }
    }

    // MARK: - Onboarding Header
    @ViewBuilder
    private var onboardingHeader: some View {
        VStack(spacing: 16) {
            Text(.onboardingFirstCatTitle)
                .font(.system(.title, design: .rounded, weight: .semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text(.onboardingFirstCatSubtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 24)
    }

    // MARK: - Delete Section
    @ViewBuilder
    private var deleteSection: some View {
        Button(String(localized: .catEditDeleteCat)) {
            showingDeleteConfirmation = true
        }
        .font(.headline)
        .foregroundStyle(.red)
        .accessibilityIdentifier("catForm.deleteButton")
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .buttonStyle(.plain)
        .tintedActionChip(tint: .red)
        .padding(.top, 20)
    }

    // MARK: - Actions
    private func removePhoto() {
        formData.preparedPhotoData = nil
        formData.capturedImage = nil
        discardPhotoPick()
        hasChangedPhoto = true
    }

    /// Forgets the photo-library pick, so a load still running for it is dropped when it ends
    /// instead of overwriting the photo the caregiver chose since.
    private func discardPhotoPick() {
        formData.selectedPhoto = nil
        formData.isLoadingPhoto = false
        formData.photoProblem = nil
    }

    /// Loads and downsamples a photo-library pick. Save and Continue stay disabled until it ends.
    /// A failed pick keeps the photo the form already had and shows why under the photo circle.
    private func loadSelectedPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        startPhotoLoad(for: item) {
            try await item.loadTransferable(type: Data.self)
        }
    }

    /// Retry after a failed load: loads the same library pick again. An injected photo has no pick,
    /// so under `-inject-test-photo` (Debug) Retry runs the injected load again (#52).
    private func retryPhotoLoad() {
        #if DEBUG
        if formData.selectedPhoto == nil, AppLaunchConfiguration.current.injectedTestPhoto != nil {
            openPhotoLibrary()
            return
        }
        #endif
        loadSelectedPhoto(formData.selectedPhoto)
    }

    /// Opens the system photo library. Under `-inject-test-photo` (Debug) it loads the generated
    /// photo instead, because the system picker cannot be driven from a test (#52).
    private func openPhotoLibrary() {
        #if DEBUG
        if let injectedPhoto = AppLaunchConfiguration.current.injectedTestPhoto {
            formData.selectedPhoto = nil
            startPhotoLoad(for: nil) { await injectedPhoto.load() }
            return
        }
        #endif
        formData.isShowingPhotoLibrary = true
    }

    /// `item` is the pick the load belongs to; `nil` for an injected photo, which has none.
    private func startPhotoLoad(for item: PhotosPickerItem?, loadData: @escaping @MainActor () async throws -> Data?) {
        formData.isLoadingPhoto = true
        formData.photoProblem = nil

        Task {
            let outcome = await CatPhotoIntake.prepare {
                try await loadData()
            }
            // A newer pick replaced this one while it loaded; that load reports instead.
            // An injected load (`item == nil`) is current only while no library pick exists.
            let isCurrent = item.map { formData.selectedPhoto == $0 } ?? (formData.selectedPhoto == nil)
            guard isCurrent else { return }
            formData.isLoadingPhoto = false

            switch outcome {
            case .ready(let data):
                formData.preparedPhotoData = data
                formData.capturedImage = nil // Clear captured image when gallery photo is selected
                hasChangedPhoto = true
            case .loadFailed:
                formData.photoProblem = .loadFailed
            case .unusable:
                formData.photoProblem = .unusable
            }
        }
    }

    private func openCamera() {
        Task {
            let granted = await CameraPermissionHelper.checkCameraPermission()
            if granted {
                formData.showingCamera = true
            } else {
                formData.showingCameraPermissionAlert = true
            }
        }
    }

    /// `includingPhoto: false` is the "Save without photo" choice: Add Cat saves no photo, and Edit
    /// Cat saves the other edits and keeps the cat's current photo.
    private func saveCat(includingPhoto: Bool = true) {
        switch mode {
        case .onboarding(let onContinue, _):
            // Save to onboarding manager
            OnboardingManager.shared.tempCatData.name = formData.name.trimmingCharacters(in: .whitespacesAndNewlines)
            // Kept as it is: a camera photo is encoded once, off the main actor, when onboarding saves.
            OnboardingManager.shared.tempCatData.photo = formData.pendingPhoto
            onContinue()

        case .add:
            startSaving { await saveNewCat(includingPhoto: includingPhoto) }

        case .edit(let cat):
            startSaving { await saveExistingCat(cat, includingPhoto: includingPhoto) }
        }
    }

    /// One save at a time: a second tap on Save must not add the cat twice.
    private func startSaving(_ save: @escaping () async -> Void) {
        guard formData.isLoading == false else { return }
        formData.isLoading = true
        Task { await save() }
    }

    private func saveNewCat(includingPhoto: Bool) async {
        guard let details = formData.detailsForNewCat else {
            formData.isLoading = false
            return
        }

        do {
            _ = try await CatFormSaver().add(
                details,
                photo: includingPhoto ? formData.pendingPhoto : nil,
                in: modelContext
            )
            haptics.impact(.medium)
            dismiss()
        } catch {
            handleSaveFailure(error)
        }
    }

    private func saveExistingCat(_ cat: Cat, includingPhoto: Bool) async {
        guard let details = formData.detailsForEditedCat else {
            formData.isLoading = false
            return
        }
        let photoChange = formData.editPhotoChange(hasChangedPhoto: hasChangedPhoto, includingPhoto: includingPhoto)

        do {
            try await CatFormSaver().update(
                cat,
                with: details,
                photo: photoChange,
                in: modelContext
            )
            // Pending reminders carry the cat names they were scheduled with, so the rename only
            // reaches them through a reschedule. Refreshed unconditionally rather than gated on a
            // name comparison: this wiring is the one part of the fix a unit test cannot reach, and
            // re-handing a saved cat's tasks to the scheduler is cheap and idempotent.
            await CatReminderRefreshService(taskWriter: careTaskWriter)
                .refreshReminders(forTasksOf: cat, in: modelContext)
            formData.isLoading = false
            dismiss()
        } catch {
            handleSaveFailure(error)
        }
    }

    /// The form stays open with everything entered. A photo that could not be written asks the
    /// caregiver what to do; a failed commit was already taken back out of the context.
    private func handleSaveFailure(_ error: any Error) {
        formData.isLoading = false
        if error is PhotoSaveError {
            formData.showingPhotoNotSavedAlert = true
        } else {
            Self.logger.error("Cat not saved: \(String(describing: error), privacy: .public)")
        }
    }

    /// A failed delete still closes the form: the cat is gone either way (#19). The failure goes
    /// to `CatsTabView`, which outlives this sheet and shows the note, once this sheet has left:
    /// UIKit refuses to present the alert while the sheet is still on screen. Opened from a cat card,
    /// the sheet can leave before the delete finishes, because the card leaves with the cat (#31).
    private func deleteCat() {
        guard case .edit(let cat) = mode else { return }
        let catName = cat.name
        let deletionFailureHandoff = deletionFailureHandoff
        let reportCatDeletionFailure = reportCatDeletionFailure
        Task {
            let failure = await deletionFailureHandoff.runDelete(
                ofCatNamed: catName,
                reporting: reportCatDeletionFailure
            ) {
                try await CatDeletionService(taskWriter: careTaskWriter).delete(cat, from: modelContext)
            }
            if failure != nil {
                haptics.notify(.error)
            }
            onDelete?()
            dismiss()
        }
    }
}

private extension View {
    @ViewBuilder
    func tintedActionChip(tint: Color) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular.tint(tint.opacity(0.22)).interactive(), in: .rect(cornerRadius: 22))
        } else {
            self.background(.regularMaterial, in: .rect(cornerRadius: 22))
                .overlay {
                    RoundedRectangle(cornerRadius: 22)
                        .strokeBorder(tint.opacity(0.25))
                }
        }
    }
}

// MARK: - Preview
#if DEBUG
#Preview("Cat Form") {
    PreviewHost(scenario: .standard) {
        if let cat = PreviewData.firstCat() {
            CatFormView(mode: .edit(cat: cat))
        }
    }
}
#endif
