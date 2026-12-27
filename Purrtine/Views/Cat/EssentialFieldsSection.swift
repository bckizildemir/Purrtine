import SwiftUI

/// Essential fields section component for cat forms.
/// Contains name, age, and gender fields.
struct EssentialFieldsSection: View {
    @Binding var formData: CatFormData
    var focusedField: FocusState<CatFormData.Field?>.Binding
    var showsAgeAndGender: Bool = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            nameRow
            if showsAgeAndGender {
                Divider().padding(.leading, 16)
                ageRow
                Divider().padding(.leading, 16)
                genderRow
            }
        }
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.05), radius: 2, x: 0, y: 2)
    }

    // MARK: - Name Row
    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

    private var rowLayout: AnyLayout {
        isStacked ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
    }

    @ViewBuilder
    private var nameRow: some View {
        rowLayout {
            Text(.catAddNameLabel)
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField(String(localized: .catAddNamePlaceholder), text: $formData.name)
                .multilineTextAlignment(isStacked ? .leading : .trailing)
                .foregroundColor(.secondary)
                .frame(width: isStacked ? nil : 140)
                .focused(focusedField, equals: .name)
                .accessibilityIdentifier("catForm.nameField")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Age Row
    @ViewBuilder
    private var ageRow: some View {
        rowLayout {
            Text(.catAddAgeLabel)
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ageInputField
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var ageInputField: some View {
        rowLayout {
            TextField(formData.agePlaceholder, text: $formData.ageText)
                .multilineTextAlignment(isStacked ? .leading : .trailing)
                .keyboardType(.numberPad)
                .foregroundColor(.secondary)
                .frame(width: isStacked ? nil : 76)
                .focused(focusedField, equals: .age)
                .accessibilityLabel(String(localized: .catAddAgeLabel))
                .accessibilityHint(String(localized: .catAddAgeHint))
                .onChange(of: formData.ageText) { _, newValue in
                    updateAge(from: newValue)
                }
                .onSubmit {
                    updateAge(from: formData.ageText)
                }

            ageUnitPicker
        }
    }

    @ViewBuilder
    private var ageUnitPicker: some View {
        let picker = Picker("", selection: $formData.ageUnit) {
            ForEach(AgeUnit.allCases, id: \.self) { unit in
                Text(unit.displayName).tag(unit)
            }
        }

        if isStacked {
            LargeTextMenu(
                title: String(localized: .catAddAgeUnitLabel),
                value: formData.ageUnit.displayName
            ) { picker }
                .accessibilityIdentifier("catForm.ageUnitMenu")
        } else {
            picker
                .pickerStyle(.segmented)
                .frame(width: 150)
                .accessibilityLabel(String(localized: .catAddAgeUnitLabel))
        }
    }

    // MARK: - Gender Row
    @ViewBuilder
    private var genderRow: some View {
        rowLayout {
            Text(.catAddGenderLabel)
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            genderPicker
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var genderPicker: some View {
        let picker = Picker("", selection: $formData.gender) {
            ForEach(Gender.allCases, id: \.self) { gender in
                Text(gender.displayName).tag(gender)
            }
        }

        if isStacked {
            LargeTextMenu(
                title: String(localized: .catAddGenderLabel),
                value: formData.gender.displayName
            ) { picker }
                .accessibilityIdentifier("catForm.genderMenu")
        } else {
            picker
                .pickerStyle(.menu)
                .tint(.secondary)
        }
    }

    // MARK: - Age Handling
    private func updateAge(from text: String) {
        guard !text.isEmpty else {
            formData.ageValue = nil
            return
        }

        guard let parsed = Int(text) else {
            formData.ageValue = nil
            formData.ageText = ""
            return
        }

        let validated = AgeUtils.validateAge(parsed)
        formData.ageValue = validated

        if let validated {
            if formData.ageText != String(validated) {
                formData.ageText = String(validated)
            }
        } else {
            formData.ageText = ""
        }
    }
}

/// A picker for the largest text sizes. There the text of a segmented control stays small, and the
/// system's menu picker breaks a long word and cuts it off.
private struct LargeTextMenu<Options: View>: View {
    let title: String
    let value: String
    @ViewBuilder let options: Options

    var body: some View {
        Menu {
            options.pickerStyle(.inline)
        } label: {
            HStack {
                Text(value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .foregroundStyle(Color.secondary)
            .contentShape(.rect)
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
