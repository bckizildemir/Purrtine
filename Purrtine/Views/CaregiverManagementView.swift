import SwiftUI
import SwiftData

struct CaregiverManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var caregivers: [Caregiver]
    
    @State private var showingAddCaregiver = false
    /// Set by the Add Caregiver sheet while it closes; shown from `onDismiss`, once it has left.
    @State private var hasPendingAvatarNotSavedNote = false
    @State private var showingAvatarNotSavedNote = false
    @State private var showingLastCaregiverRefusal = false
    @State private var showingDeleteFailure = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            
            VStack {
                if caregivers.isEmpty {
                    emptyStateView
                } else {
                    caregiverList
                }
            }
        }
        .navigationTitle(String(localized: .caregiverListTitle))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddCaregiver = true
                } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(.blue)
                }
                .accessibilityLabel(String(localized: .caregiverAddNew))
                .accessibilityIdentifier("caregiverList.addButton")
            }
        }
        .sheet(isPresented: $showingAddCaregiver, onDismiss: showPendingAvatarNotSavedNote) {
            AddCaregiverView {
                hasPendingAvatarNotSavedNote = true
            }
        }
        .alert(String(localized: .caregiverAddPhotoNotSaved), isPresented: $showingAvatarNotSavedNote) {
            Button(String(localized: .actionOk)) { }
        }
        .alert(String(localized: .caregiverDeleteLastTitle), isPresented: $showingLastCaregiverRefusal) {
            Button(String(localized: .actionOk)) { }
        } message: {
            Text(.caregiverDeleteLastMessage)
        }
        .alert(String(localized: .errorDataSave), isPresented: $showingDeleteFailure) {
            Button(String(localized: .actionOk)) { }
        } message: {
            Text(.errorDataSaveMessage)
        }
    }

    private func showPendingAvatarNotSavedNote() {
        guard hasPendingAvatarNotSavedNote else { return }
        hasPendingAvatarNotSavedNote = false
        showingAvatarNotSavedNote = true
    }
    
    private var emptyStateView: some View {
        ContentUnavailableView {
            Label {
                Text(.caregiverListEmptyTitle)
            } icon: {
                Image(systemName: "person.2.circle")
            }
        } description: {
            Text(.caregiverListEmptyDescription)
        } actions: {
            Button {
                showingAddCaregiver = true
            } label: {
                Label {
                    Text(.caregiverListAddFirst)
                } icon: {
                    Image(systemName: "plus.circle.fill")
                }
                .font(.headline)
            }
            .buttonStyle(.borderedProminent)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("caregivers.emptyState")
    }
    
    @ViewBuilder
    private var caregiverList: some View {
        List {
            ForEach(caregivers) { caregiver in
                CaregiverRowView(caregiver: caregiver)
            }
            .onDelete(perform: deleteCaregivers)
            .listRowBackground(Color.gray.opacity(0.1))
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
    
    private func deleteCaregivers(offsets: IndexSet) {
        withAnimation {
            do {
                try CaregiverDeletionService().delete(offsets.map { caregivers[$0] }, from: modelContext)
            } catch CaregiverDeletionError.lastCaregiver {
                showingLastCaregiverRefusal = true
            } catch {
                showingDeleteFailure = true
            }
        }
    }
}

// MARK: - Caregiver Row View
struct CaregiverRowView: View {
    let caregiver: Caregiver
    
    var body: some View {
        HStack(spacing: 12) {
            // Avatar
            if let urlString = caregiver.avatarURL, 
               !urlString.isEmpty {
                DownsampledImage(url: getAvatarURL(from: urlString), targetPointSize: 50) {
                    Circle().fill(Color.gray.opacity(0.3))
                }
                .frame(width: 50, height: 50)
                .clipShape(Circle())
            } else {
                Circle()
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: 50, height: 50)
                    .overlay(
                        Image(systemName: "person.fill")
                            .foregroundColor(.gray)
                            .font(.title2)
                    )
            }
            
            // Info
            VStack(alignment: .leading, spacing: 4) {
                Text(caregiver.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)

                Text(String(localized: .caregiverRowAddedOn(caregiver.createdAt.formatted(date: .abbreviated, time: .omitted))))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                if !caregiver.completions.isEmpty {
                    Text(String(localized: .caregiverRowCompletedCount(Int32(caregiver.completions.count))))
                        .font(.caption)
                        .foregroundColor(.blue)
                }
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .foregroundStyle(.secondary)
                .font(.caption)
        }
        .padding(.vertical, 4)
    }
    
    private func getAvatarURL(from fileName: String) -> URL? {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let avatarsDirectory = documentsPath.appendingPathComponent("CaregiverAvatars")
        return avatarsDirectory.appendingPathComponent(fileName)
    }
}

// MARK: - Preview
#if DEBUG
#Preview {
    PreviewHost(scenario: .standard) {
        NavigationStack {
            CaregiverManagementView()
        }
    }
} 
#endif
