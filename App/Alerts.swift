import UserNotifications
import LedgerCore

/// A local notification (no server) when a bank SMS lands in Needs input. Tapping it opens that entry;
/// long-pressing it gives your top categories, Not an expense, and a reply box ("groceries", "lent to Rahul")
/// that fill the entry in without opening the app. A refund gets its own buttons: Apply to the suggested purchase,
/// or a box for the shop's name.
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()
    static let category = "needs-input", refundCategory = "refund", reply = "reply", notExpense = "not-expense",
               pick = "category:", apply = "apply-refund"

    /// At launch, so a tap or reply that cold-starts the app still reaches us.
    static func listen() {
        UNUserNotificationCenter.current().delegate = shared
        setButtons(["Food Delivery", "Groceries"])
    }

    /// Notification buttons are registered ahead of time, so they're refreshed with your current top categories.
    /// Replying and deleting need the phone unlocked: someone holding a locked phone can't change your ledger.
    static func setButtons(_ categories: [String]) {
        let text = UNTextInputNotificationAction(identifier: reply, title: "Tell More", options: [.authenticationRequired],
                                                 textInputButtonTitle: "Save", textInputPlaceholder: "e.g. groceries, or lent to Rahul")
        let picks = categories.map { UNNotificationAction(identifier: pick + $0, title: $0, options: [.authenticationRequired]) }
        let drop = UNNotificationAction(identifier: notExpense, title: "Not an expense", options: [.authenticationRequired])
        let applyIt = UNNotificationAction(identifier: apply, title: "Apply to that purchase", options: [.authenticationRequired])
        let shop = UNTextInputNotificationAction(identifier: reply, title: "Type the Shop", options: [.authenticationRequired],
                                                 textInputButtonTitle: "Match", textInputPlaceholder: "The shop, e.g. Amazon")
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: picks + [text, drop], intentIdentifiers: []),
            UNNotificationCategory(identifier: refundCategory, actions: [applyIt, shop], intentIdentifiers: []),
        ])
    }

    /// Asks once; iOS remembers the answer, and Settings → Notifications turns it off.
    static func ask() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-no-alerts") { return } // CI screenshots: no system prompt on top
        #endif
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    @MainActor static func needsInput(_ entry: Entry, buttons: [String]) {
        setButtons(buttons)
        let content = UNMutableNotificationContent()
        content.title = "\(entry.amount.map { money($0, code: entry.currency) } ?? "SMS") needs input"
        content.body = entry.question
        if entry.question == Refund.question {
            content.categoryIdentifier = refundCategory
            if let p = Store.shared.suggestedPurchase(for: entry) {
                content.body = "Refund · take it off \(p.amount.map { money($0, code: p.currency) } ?? "") \(Shop.payee(p.raw) ?? p.category), "
                    + p.date.formatted(.dateTime.day().month(.abbreviated)) + "?"
            }
        } else {
            content.categoryIdentifier = category
        }
        content.sound = .default
        content.userInfo = ["id": entry.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: entry.id.uuidString, content: content, trigger: nil))
    }

    /// An entry answered, edited or deleted in the app: its alert goes, so an old button can't change it later.
    static func clear(_ ids: [UUID]) {
        let names = ids.map(\.uuidString)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: names)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: names)
    }

    // On the main actor: iOS's completion handler touches UIKit and aborts if called from a background thread.
    @MainActor func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = (response.notification.request.content.userInfo["id"] as? String).flatMap(UUID.init) else { return }
        let store = Store.shared
        let action = response.actionIdentifier
        if action == UNNotificationDefaultActionIdentifier || action == UNNotificationDismissActionIdentifier {
            if action == UNNotificationDefaultActionIdentifier { store.openEntry = id }
            return
        }
        // An entry fixed in the app since: the old notification's buttons do nothing.
        guard let entry = store.entries.first(where: { $0.id == id }), entry.needsInput else { return }
        if let text = (response as? UNTextInputNotificationResponse)?.userText {
            await store.answer(id, with: text)
        } else if action == Alerts.apply, let p = store.suggestedPurchase(for: entry) {
            store.applyRefund(entry, to: p)
        } else if action.hasPrefix(Alerts.pick) {
            store.setCategory(id, to: String(action.dropFirst(Alerts.pick.count)))
        } else if action == Alerts.notExpense {
            store.flagNotExpense(id)
        }
        await store.finishBackup()
    }
}
