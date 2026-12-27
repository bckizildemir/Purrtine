import Foundation
import UserNotifications
@testable import Purrtine

@MainActor
final class FakeUserNotificationCenterClient: UserNotificationCenterClient {
    var delegate: UNUserNotificationCenterDelegate?
    var authorizationStatusValue: UNAuthorizationStatus = .authorized
    var deliveredSnapshots: [DeliveredNotificationSnapshot] = []
    var pendingRequests: [UNNotificationRequest] = []
    var addedRequests: [UNNotificationRequest] = []
    var removedDeliveredIdentifiers: [[String]] = []
    var removedPendingIdentifiers: [[String]] = []
    var badgeCounts: [Int] = []
    var categories: [Set<UNNotificationCategory>] = []
    var requestAuthorizationResult = true
    var addError: (any Error)?
    /// Fails only the adds it returns `true` for.
    var refusesAdd: ((UNNotificationRequest) -> Bool)?
    /// Runs before each `add`, so a test can hold a schedule pass open.
    var addHandler: (@MainActor () async -> Void)?
    var requestAuthorizationError: Error?
    var lastRequestedAuthorizationOptions: UNAuthorizationOptions?
    var deliveredNotificationSnapshotsHandler: (@MainActor () async -> [DeliveredNotificationSnapshot])?

    func add(_ request: UNNotificationRequest) async throws {
        await addHandler?()
        if let addError {
            throw addError
        }
        if refusesAdd?(request) == true {
            throw CocoaError(.featureUnsupported)
        }
        addedRequests.append(request)
        // As the system does: an add with a pending identifier replaces that request.
        pendingRequests.removeAll { $0.identifier == request.identifier }
        pendingRequests.append(request)
    }

    /// Runs before each permission read, so a test can hold the read open and let other work run.
    var authorizationStatusHandler: (@MainActor () async -> Void)?

    func authorizationStatus() async -> UNAuthorizationStatus {
        await authorizationStatusHandler?()
        return authorizationStatusValue
    }

    func deliveredNotificationSnapshots() async -> [DeliveredNotificationSnapshot] {
        if let deliveredNotificationSnapshotsHandler {
            return await deliveredNotificationSnapshotsHandler()
        }
        return deliveredSnapshots
    }

    /// Runs before each pending read, so a test can hold a snooze add between its checks and its add.
    var pendingRequestsHandler: (@MainActor () async -> Void)?

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        await pendingRequestsHandler?()
        return pendingRequests
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        removedDeliveredIdentifiers.append(identifiers)
        deliveredSnapshots.removeAll { identifiers.contains($0.identifier) }
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        removedPendingIdentifiers.append(identifiers)
        pendingRequests.removeAll { identifiers.contains($0.identifier) }
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        lastRequestedAuthorizationOptions = options
        if let requestAuthorizationError {
            throw requestAuthorizationError
        }
        return requestAuthorizationResult
    }

    func setBadgeCount(_ badgeCount: Int) {
        badgeCounts.append(badgeCount)
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        self.categories.append(categories)
    }
}
