import Foundation
import Testing
import UIKit
@testable import Purrtine

@Suite
@MainActor
struct CatFormDataTests {
    @Test(arguments: [
        (nil as Int?, nil as Int?),
        (0 as Int?, nil as Int?),
        (-4 as Int?, nil as Int?),
        (601 as Int?, nil as Int?),
        (24 as Int?, 24 as Int?)
    ])
    func validateAgeRejectsInvalidValues(input: Int?, expected: Int?) {
        #expect(AgeUtils.validateAge(input) == expected)
    }

    @Test(arguments: [
        (nil as Int?, AgeUnit.months, nil as Int?),
        (0 as Int?, AgeUnit.years, nil as Int?),
        (-1 as Int?, AgeUnit.months, nil as Int?),
        (8 as Int?, AgeUnit.months, 8 as Int?),
        (2 as Int?, AgeUnit.years, 24 as Int?)
    ])
    func monthsConversionHandlesUnknownAndYearBasedInput(
        input: Int?,
        unit: AgeUnit,
        expected: Int?
    ) {
        #expect(AgeUtils.months(from: input, unit: unit) == expected)
    }

    @Test(arguments: [
        (nil as Int?, AgeUnit.months, nil as Int?),
        (0 as Int?, AgeUnit.years, nil as Int?),
        (-1 as Int?, AgeUnit.months, nil as Int?),
        (1 as Int?, AgeUnit.months, 1 as Int?),
        (600 as Int?, AgeUnit.months, 600 as Int?),
        (601 as Int?, AgeUnit.months, nil as Int?),
        (1 as Int?, AgeUnit.years, 12 as Int?),
        (50 as Int?, AgeUnit.years, 600 as Int?),
        (51 as Int?, AgeUnit.years, nil as Int?),
        (Int.max as Int?, AgeUnit.years, nil as Int?)
    ])
    func validatedConversionEnforcesFiftyYearLimitWithoutOverflow(
        input: Int?,
        unit: AgeUnit,
        expected: Int?
    ) {
        #expect(AgeUtils.validateAndConvert(input, unit: unit) == expected)
    }

    @Test(arguments: [
        ("", false),
        (" \n ", false),
        (" Mochi ", true)
    ])
    func nameValidationTrimsWhitespace(name: String, expected: Bool) {
        var sut = CatFormData()
        sut.name = name

        #expect(sut.isNameValid == expected)
    }

    @Test(arguments: [
        ("", nil as Double?),
        ("invalid", nil as Double?),
        ("0", nil as Double?),
        ("-4.25", nil as Double?),
        ("nan", nil as Double?),
        ("inf", nil as Double?),
        ("4.25", 4.25 as Double?),
        ("4,25", 4.25 as Double?)
    ])
    func weightParsingAcceptsDotAndCommaDecimals(weight: String, expected: Double?) {
        var sut = CatFormData()
        sut.weight = weight

        #expect(sut.weightValue == expected)
    }

    @Test(arguments: ["0", "0,0", "-4", "4,,2", "4.2,5", ",", "abc", "nan", "inf"])
    func aWeightThatCannotBeSavedIsRejectedAndStaysInTheField(text: String) {
        let cat = Cat(name: "Mochi", weight: 4.2)
        var sut = CatFormData(from: cat)
        sut.weight = text

        #expect(sut.isWeightRejected)
        #expect(sut.detailsForNewCat == nil)
        #expect(sut.detailsForEditedCat == nil)
        #expect(sut.weight == text)
        #expect(sut.hasChanges(comparedTo: cat))
    }

    @Test(arguments: [("4,2", 4.2), ("4.2", 4.2), ("0,5", 0.5), ("4,", 4), (" 4 ", 4)])
    func anAcceptedWeightIsSavedAsShown(text: String, weight: Double) throws {
        var sut = CatFormData()
        sut.weight = text

        #expect(sut.isWeightRejected == false)
        #expect(try #require(sut.detailsForNewCat).weight == weight)
        #expect(try #require(sut.detailsForEditedCat).weight == weight)
    }

    @Test
    func aBlankWeightFieldIsAnEmptyOne() throws {
        var sut = CatFormData()
        sut.weight = " "

        #expect(sut.isWeightRejected == false)
        #expect(try #require(sut.detailsForNewCat).weight == nil)
    }

    @Test
    func anEmptiedWeightFieldSavesNoWeight() throws {
        let cat = Cat(name: "Mochi", weight: 4.2)
        var sut = CatFormData(from: cat)
        sut.weight = ""

        #expect(sut.isWeightRejected == false)
        #expect(try #require(sut.detailsForEditedCat).weight == nil)
        #expect(sut.hasChanges(comparedTo: cat))
    }

    @Test
    func formReportsAChangedField() {
        let cat = Cat(name: "Mochi", weight: 4.2)
        var sut = CatFormData(from: cat)
        sut.weight = "4,3"

        #expect(sut.hasChanges(comparedTo: cat))
    }

    @Test
    func formInitializedFromExistingCatDoesNotReportFalseChanges() {
        let cat = Cat(
            name: "Mochi",
            age: 24,
            gender: .female,
            breed: "British Shorthair",
            weight: 4.2,
            medicalNotes: "Annual checkup done",
            medicalConditions: ["Sensitive stomach", "Seasonal allergies"]
        )

        let formData = CatFormData(from: cat)

        #expect(formData.ageValue == 2)
        #expect(formData.ageUnit == .years)
        #expect(formData.hasChanges(comparedTo: cat) == false)
    }

    @Test
    func corruptOversizedAgeDoesNotOverflowOrCreateAFalseChange() {
        let cat = Cat(name: "Mochi", age: nil)
        var sut = CatFormData(from: cat)
        sut.ageValue = .max
        sut.ageUnit = .years

        #expect(sut.hasChanges(comparedTo: cat) == false)
    }

    @Test(arguments: [
        ("61", AgeUnit.years), ("51", .years), ("601", .months), ("0", .months), ("0", .years),
        ("-3", .months), ("2,5", .years), ("99999999999999999999", .months)
    ])
    func anAgeThatCannotBeSavedIsRejectedAndStaysInTheField(text: String, unit: AgeUnit) {
        let cat = Cat(name: "Mochi", age: 61)
        var sut = CatFormData(from: cat)
        sut.ageText = text
        sut.ageUnit = unit

        #expect(sut.isAgeRejected)
        #expect(sut.detailsForNewCat == nil)
        #expect(sut.detailsForEditedCat == nil)
        #expect(sut.ageText == text)
        #expect(sut.hasChanges(comparedTo: cat))
    }

    @Test
    func switchingTheUnitNeverDeletesTheAge() throws {
        var sut = CatFormData(from: Cat(name: "Mochi", age: 61))
        #expect(try #require(sut.detailsForEditedCat).age == 61)

        sut.ageUnit = .years
        #expect(sut.isAgeRejected)

        sut.ageUnit = .months
        #expect(sut.isAgeRejected == false)
        #expect(try #require(sut.detailsForEditedCat).age == 61)
    }

    @Test(arguments: [
        ("1", AgeUnit.months, 1), ("600", .months, 600), ("1", .years, 12), ("50", .years, 600), (" 7 ", .months, 7)
    ])
    func anAcceptedAgeIsSavedAsShown(text: String, unit: AgeUnit, months: Int) throws {
        var sut = CatFormData()
        sut.ageText = text
        sut.ageUnit = unit

        #expect(sut.isAgeRejected == false)
        #expect(try #require(sut.detailsForNewCat).age == months)
        #expect(try #require(sut.detailsForEditedCat).age == months)
    }

    @Test
    func anEmptiedAgeFieldSavesNoAge() throws {
        let cat = Cat(name: "Mochi", age: 61)
        var sut = CatFormData(from: cat)
        sut.ageText = ""

        #expect(sut.isAgeRejected == false)
        #expect(try #require(sut.detailsForEditedCat).age == nil)
        #expect(sut.hasChanges(comparedTo: cat))
    }

    @Test
    func aBlankAgeFieldIsAnEmptyOne() throws {
        var sut = CatFormData()
        sut.ageText = "  "

        #expect(sut.isAgeRejected == false)
        #expect(try #require(sut.detailsForNewCat).age == nil)
    }

    @Test
    func aStoredAgeAboveTheLimitIsNotDeletedByAnotherEdit() {
        var sut = CatFormData(from: Cat(name: "Mochi", age: 720))
        sut.name = "Miso"

        #expect(sut.isAgeRejected)
    }

    @Test(arguments: [0, -1, 601, Int.max])
    func corruptPersistedAgeDisplaysAsUnknown(age: Int) {
        let cat = Cat(name: "Mochi", age: age)

        #expect(cat.ageDisplayText == String(localized: .catAgeUnknown))
    }

    @Test(arguments: [0, -1, Double.nan, Double.infinity])
    func corruptPersistedWeightDisplaysAsUnknown(weight: Double) {
        let cat = Cat(name: "Mochi", weight: weight)

        #expect(cat.weightDisplayText == String(localized: .catWeightUnknown))
    }

    @Test
    func corruptPersistedPhotoPathDoesNotResolveToThePhotoDirectory() {
        let cat = Cat(name: "Mochi", photoURLs: ["../outside.jpg"])

        #expect(cat.firstPhotoPath == nil)
        #expect(cat.firstPhotoURL == nil)
    }

    @Test
    func formInitializedFromOnboardingDataPreservesValidatedAgeAndUnit() {
        let onboardingData = TempCatData(
            name: "Luna",
            age: 2,
            ageUnit: .years,
            gender: .female,
            breed: "",
            photo: nil,
            notes: ""
        )

        let formData = CatFormData(from: onboardingData)

        #expect(formData.name == "Luna")
        #expect(formData.ageValue == 2)
        #expect(formData.ageUnit == .years)
        #expect(formData.gender == .female)
    }

    /// Going back in onboarding shows the photo again, and keeps what kind of photo it is: a
    /// picked photo stays prepared, and a camera photo stays an image that is encoded only on save.
    @Test
    func formInitializedFromOnboardingDataKeepsAPreparedPhotoPrepared() {
        var onboardingData = TempCatData()
        onboardingData.photo = .prepared(Data("picked".utf8))

        let formData = CatFormData(from: onboardingData)

        #expect(formData.pendingPhoto == .prepared(Data("picked".utf8)))
    }

    @Test
    func formInitializedFromOnboardingDataKeepsACameraPhotoAnImage() {
        let capture = UIImage()
        var onboardingData = TempCatData()
        onboardingData.photo = .image(capture)

        let formData = CatFormData(from: onboardingData)

        #expect(formData.pendingPhoto == .image(capture))
    }

    // MARK: - Edit Cat photo change

    @Test
    func anUntouchedPhotoIsKept() {
        let formData = CatFormData()

        #expect(formData.editPhotoChange(hasChangedPhoto: false, includingPhoto: true) == .keep)
    }

    @Test
    func aNewPickReplacesThePhoto() {
        var formData = CatFormData()
        formData.preparedPhotoData = Data("new".utf8)

        #expect(
            formData.editPhotoChange(hasChangedPhoto: true, includingPhoto: true)
                == .replace(.prepared(Data("new".utf8)))
        )
    }

    /// "Save without photo" in Edit Cat keeps the cat's current photo; it does not remove it.
    @Test
    func savingWithoutTheNewPhotoKeepsTheCurrentOne() {
        var formData = CatFormData()
        formData.preparedPhotoData = Data("new".utf8)

        #expect(formData.editPhotoChange(hasChangedPhoto: true, includingPhoto: false) == .keep)
    }

    @Test
    func aRemovedPhotoIsRemoved() {
        let formData = CatFormData()

        #expect(formData.editPhotoChange(hasChangedPhoto: true, includingPhoto: true) == .remove)
    }
}
