import Foundation
import Testing
@testable import MoorCat

@Suite struct WidgetLinkTests {
    private static let ada = ContactID(rawValue: 42)

    @Test(arguments: [WidgetLink.reminders, .birthdays, .contact(ada), .contact(ContactID(rawValue: .max))])
    func theAppReadsWhatAWidgetWrites(_ link: WidgetLink) {
        #expect(WidgetLink(link.url) == link)
    }

    @Test(arguments: [
        "moorcat-widget://", "moorcat-widget://journal", "moorcat-widget:reminders", "moorcat-widget://reminders/",
        "moorcat-widget://reminders?x=1", "moorcat-widget://birthdays#top", "moorcat-widget://me@birthdays",
        "moorcat-widget://contact", "moorcat-widget://contact/", "moorcat-widget://contact/-1",
        "moorcat-widget://contact/+1", "moorcat-widget://contact/007", "moorcat-widget://contact/1/2",
        "moorcat-widget://contact/abc", "moorcat-widget://contact/18446744073709551616",
        "https://reminders", "https://contact/42", "file:///contact/42",
    ])
    func anythingElseIsRefused(_ raw: String) throws {
        #expect(WidgetLink(try #require(URL(string: raw))) == nil)
    }

    @Test func aLinkOpensItsTabAndAHiddenOneFallsBackToContacts() {
        #expect(WidgetLink.reminders.tab(among: [.contacts, .reminders, .birthdays]) == .reminders)
        #expect(WidgetLink.birthdays.tab(among: [.contacts, .reminders, .birthdays]) == .birthdays)
        #expect(WidgetLink.contact(Self.ada).tab(among: [.contacts, .reminders, .birthdays]) == .contacts)
        #expect(WidgetLink.reminders.tab(among: [.contacts, .birthdays]) == .contacts)
        #expect(WidgetLink.birthdays.tab(among: [.contacts]) == .contacts)
    }
}
