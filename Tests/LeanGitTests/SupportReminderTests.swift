import Foundation
import Testing
@testable import LeanGit

@MainActor
private func withReminder(_ test:(SupportReminder,UserDefaults) -> Void) {
    let suite = "LeanGitSupportTests-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    test(SupportReminder(defaults:defaults),defaults)
}

private let calendar = Calendar(identifier:.gregorian)
private func day(_ offset:Int) -> Date {
    calendar.date(byAdding:.day,value:offset,to:Date(timeIntervalSince1970:1_800_000_000))!
}

@MainActor @Test func remindersCountDaysAndDeferDuringWork() {
    withReminder { reminder,defaults in
        for offset in [0,0,0,0,1,1,4,10] {
            reminder.check(at:day(offset),canAsk:true)
            #expect(!reminder.showing)
        }
        let relaunched = SupportReminder(defaults:defaults)
        relaunched.check(at:day(11),canAsk:false)
        #expect(!relaunched.showing)
        relaunched.check(at:day(11),canAsk:true)
        #expect(relaunched.showing)
        relaunched.dismiss()
        relaunched.check(at:day(41).addingTimeInterval(-1),canAsk:true)
        #expect(!relaunched.showing)
        relaunched.check(at:day(41),canAsk:true)
        #expect(relaunched.showing)
    }
}

@MainActor @Test func donationNeedsExplicitConfirmationAndSurvivesRelaunch() {
    withReminder { reminder,defaults in
        reminder.present(at:day(0))
        reminder.donate { url in
            #expect(url.absoluteString == "https://buymeacoffee.com/mattivilola")
            return false
        }
        #expect(reminder.openFailed && !reminder.returning)
        reminder.donate { _ in true }
        #expect(reminder.showing && reminder.returning && !reminder.stopped && !reminder.openFailed)
        let resumed = SupportReminder(defaults:defaults)
        resumed.check(at:day(0),canAsk:true)
        #expect(resumed.showing && resumed.returning)
        resumed.dismiss(stop:true)
        let later = SupportReminder(defaults:defaults)
        later.check(at:day(500),canAsk:true)
        #expect(later.stopped && !later.showing && !later.returning)
        later.present()
        #expect(later.showing && later.stopped)
    }
}

@MainActor @Test func visitingWithoutDonatingOnlySnoozes() {
    withReminder { reminder,defaults in
        for i in 0...4 { reminder.check(at:day(i),canAsk:true) }
        reminder.donate { _ in true }
        reminder.dismiss()
        let next = SupportReminder(defaults:defaults)
        next.check(at:day(5),canAsk:true)
        #expect(!next.returning && !next.showing && !next.stopped)
        next.check(at:day(34),canAsk:true)
        #expect(next.showing && !next.returning)
        next.dismiss(stop:true)
        #expect(SupportReminder(defaults:defaults).stopped)
    }
}
