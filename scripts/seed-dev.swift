import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Fills an empty Meerkat account with made-up test data (#33). Every name, number, address and
// note is invented. Email and web addresses use the reserved example.com/.net/.org domains, and
// phone numbers use the fictional 555-01xx range.
//
// Run it through scripts/seed-dev.sh. It reads MEERKAT_URL and MEERKAT_TOKEN from the environment
// and refuses an account that already holds contacts, notes or activities, so it cannot write
// into a real account. SEED_CONTACTS sets the size (default 1000).
//
// The data comes from a fixed seed: two runs make the same people, links and texts. Dates are
// relative to the day of the run, so overdue reminders and upcoming birthdays stay current. An
// anniversary is a contact field on Meerkat 1.8.0 and a life event on 2.0.
// Only 2.0 gets gifts. They come last, so they change nothing else that the seed gives.

@main
struct SeedDev {
    static func main() async {
        // Write each progress line at once, also when stdout is a file.
        setvbuf(stdout, nil, _IOLBF, 0)
        let env = ProcessInfo.processInfo.environment
        guard let rawURL = env["MEERKAT_URL"], let rawToken = env["MEERKAT_TOKEN"] else {
            fail("Set MEERKAT_URL and MEERKAT_TOKEN in the environment. The token is never taken as an argument.")
        }
        guard let base = serverURL(rawURL) else {
            fail("MEERKAT_URL must be an https:// address (http only for localhost).")
        }
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.hasPrefix("meerkat_") else { fail("MEERKAT_TOKEN must start with meerkat_.") }
        let size = Int(env["SEED_CONTACTS"] ?? "1000") ?? 0
        guard (20...5000).contains(size) else { fail("SEED_CONTACTS must be between 20 and 5000.") }

        let api = API(base: base, token: token)
        do {
            try await api.refuseNonEmptyAccount()
            var random = SplitMix64(seed: 0x4D6F_6F72_4361_74)
            let world = World(size: size, random: &random, today: Date())
            print("Seeding \(world.people.count) contacts into \(base.host() ?? "the server").")
            try await world.upload(to: api, random: &random)
            print("Done: \(api.requests) requests.")
        } catch {
            fail("\(error)")
        }
    }

    static func serverURL(_ raw: String) -> URL? {
        guard var parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased()
        else { return nil }
        let local = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        parts.path = ""
        parts.query = nil
        return parts.url
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("seed-dev: \(message)\n".utf8))
    exit(2)
}

// MARK: - HTTP

struct HTTPError: Error, CustomStringConvertible {
    let request: String
    let status: Int
    let body: String
    var description: String { "\(request) answered HTTP \(status): \(body)" }
}

final class API {
    let base: URL
    let token: String
    let session: URLSession
    private(set) var requests = 0
    private var waitedForRateLimit = false

    init(base: URL, token: String) {
        self.base = base
        self.token = token
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    /// Sends one request. Waits and retries on 429: Meerkat refills its bucket at one request per
    /// 600 ms and sends no Retry-After.
    @discardableResult
    func send(_ method: String, _ path: String, json: Any? = nil,
              multipart: (data: Data, boundary: String)? = nil) async throws -> [String: Any] {
        guard let url = URL(string: base.absoluteString.trimmingSuffix("/") + "/api/v1/" + path) else {
            throw HTTPError(request: "\(method) \(path)", status: 0, body: "bad path")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        } else if let multipart {
            request.setValue("multipart/form-data; boundary=\(multipart.boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = multipart.data
        }
        for attempt in 1...200 {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 429 {
                if !waitedForRateLimit {
                    print("Rate limit reached after \(requests) requests; pacing from here.")
                    waitedForRateLimit = true
                }
                try await Task.sleep(for: .milliseconds(min(650 * attempt, 5000)))
                continue
            }
            requests += 1
            if requests % 500 == 0 { print("  \(requests) requests") }
            guard (200..<300).contains(status) else {
                throw HTTPError(request: "\(method) \(path)", status: status,
                                body: String(decoding: data.prefix(400), as: UTF8.self))
            }
            if data.isEmpty { return [:] }
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        throw HTTPError(request: "\(method) \(path)", status: 429, body: "still rate limited after 200 tries")
    }

    func refuseNonEmptyAccount() async throws {
        let checks = [
            ("contacts", "contacts?limit=1&include_archived=true"),
            ("journal notes", "notes?limit=1"),
            ("activities", "activities?limit=1"),
        ]
        for (name, path) in checks {
            let total = (try await send("GET", path)["total"] as? Int) ?? -1
            guard total == 0 else {
                fail("The account already holds \(name) (total \(total)). The script only fills an empty account.")
            }
        }
    }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}

// MARK: - Random numbers

/// A small generator with a fixed algorithm, so a seed gives the same data on every machine.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
    mutating func chance(_ p: Double) -> Bool {
        Double(next() >> 11) / Double(1 << 53) < p
    }
    mutating func pick<T>(_ items: [T]) -> T { items[int(0...items.count - 1)] }
}

// MARK: - Made-up people

enum Gender: String { case male, female, other }

/// One contact to create. `index` is its place in `World.people`; `id` is Meerkat's after upload.
struct Person {
    let index: Int
    var first: String
    var last: String
    var gender: Gender
    var born: DateComponents
    var yearKnown = true
    var hasBirthday = true
    var nickname = ""
    var middle = ""
    var prefix = ""
    var suffix = ""
    var deceased: DateComponents?
    var archived = false
    var circles: [String] = []
    var anniversary: DateComponents?
    var id = 0
}

/// A relationship row owned by `owner`. `related` is a person index, or nil for an unlinked
/// relative who has no contact of their own.
struct Tie {
    let owner: Int
    let type: String
    let related: Int?
    var name = ""
    var gender: Gender = .other
    var born: DateComponents?
}

struct World {
    var people: [Person] = []
    var ties: [Tie] = []
    let today: Date
    let calendar: Calendar
    let thisYear: Int

    init(size: Int, random: inout SplitMix64, today: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        self.calendar = calendar
        self.today = today
        thisYear = calendar.component(.year, from: today)

        while people.count < size {
            if random.chance(0.72) {
                addFamily(&random)
            } else {
                addSingle(&random)
            }
        }
        addFriendships(&random)
        for i in people.indices where random.chance(0.45) {
            people[i].circles = Array(Set((0..<random.int(1...3)).map { _ in random.pick(Words.circles) })).sorted()
        }
        // Archive a few living singles and friends; archiving also deletes reminders, so they get none.
        for i in people.indices where people[i].deceased == nil && random.chance(0.03) {
            people[i].archived = true
        }
    }

    // A family: grandparents, their children with partners, and grandchildren. Some grandchildren
    // exist only as unlinked relationship rows on their parents.
    mutating func addFamily(_ random: inout SplitMix64) {
        let surname = random.pick(Words.surnames)
        let grandpa = addPerson(&random, last: surname, gender: .male, age: random.int(68...94))
        let grandma = addPerson(&random, last: surname, gender: .female, age: random.int(66...92))
        marry(grandpa, grandma, &random)
        for g in [grandpa, grandma] where random.chance(0.2) {
            // Meerkat refuses a deceased date in the future.
            let date = today.addingTimeInterval(-Double(random.int(1...4000)) * 86_400)
            people[g].deceased = calendar.dateComponents([.year, .month, .day], from: date)
        }
        for _ in 0..<random.int(1...4) {
            let gender: Gender = random.chance(0.5) ? .male : .female
            let child = addPerson(&random, last: surname, gender: gender, age: random.int(30...62))
            parent(grandpa, child, &random)
            parent(grandma, child, &random)
            guard random.chance(0.7) else { continue }
            let partner = addPerson(&random, last: random.pick(Words.surnames),
                                    gender: gender == .male ? .female : .male, age: random.int(28...64))
            marry(child, partner, &random)
            let kidSurname = random.chance(0.6) ? surname : people[partner].last
            var kids: [Int] = []
            for _ in 0..<random.int(0...3) {
                let kidGender: Gender = random.chance(0.5) ? .male : .female
                let age = random.int(0...29)
                if random.chance(0.3) {
                    // Unlinked: a name and birthday on each parent's row, no contact.
                    let name = random.pick(kidGender == .male ? Words.maleNames : Words.femaleNames) + " " + kidSurname
                    let born = birthday(age: age, &random)
                    for p in [child, partner] {
                        ties.append(Tie(owner: p, type: "Child", related: nil, name: name, gender: kidGender, born: born))
                    }
                } else {
                    let kid = addPerson(&random, last: kidSurname, gender: kidGender, age: age)
                    parent(child, kid, &random)
                    parent(partner, kid, &random)
                    kids.append(kid)
                }
            }
            for (a, b) in zip(kids, kids.dropFirst()) where random.chance(0.4) {
                ties.append(Tie(owner: a, type: random.pick(["Sibling", "Brother", "Sister"]), related: b))
            }
        }
    }

    mutating func addSingle(_ random: inout SplitMix64) {
        let gender: Gender = random.chance(0.06) ? .other : (random.chance(0.5) ? .male : .female)
        let i = addPerson(&random, last: random.chance(0.03) ? "" : random.pick(Words.surnames),
                          gender: gender, age: random.int(19...80))
        if random.chance(0.25), people.count > 1 {
            let other = random.int(0...people.count - 2)
            if people[other].born.year.map({ thisYear - $0 >= 18 }) == true {
                marry(i, other, &random)
            }
        }
    }

    mutating func addFriendships(_ random: inout SplitMix64) {
        let types = ["Friend", "Best Friend", "Colleague", "Manager", "Employee", "Neighbor", "Other"]
        for i in people.indices where random.chance(0.35) {
            for _ in 0..<random.int(1...3) {
                let other = random.int(0...people.count - 1)
                guard other != i else { continue }
                ties.append(Tie(owner: i, type: random.pick(types), related: other))
            }
        }
    }

    mutating func addPerson(_ random: inout SplitMix64, last: String, gender: Gender, age: Int) -> Int {
        let names = switch gender {
        case .male: Words.maleNames
        case .female: Words.femaleNames
        case .other: Words.maleNames + Words.femaleNames
        }
        var person = Person(index: people.count, first: random.pick(names), last: last, gender: gender,
                            born: birthday(age: age, &random))
        person.hasBirthday = random.chance(0.85)
        person.yearKnown = random.chance(0.85)
        if random.chance(0.1) { person.nickname = random.pick(Words.nicknames) }
        if random.chance(0.12) { person.middle = random.pick(names) }
        if random.chance(0.05) { person.prefix = random.pick(["Dr.", "Prof.", "Rev.", "Sr."]) }
        if random.chance(0.03) { person.suffix = random.pick(["Jr.", "III", "PhD"]) }
        people.append(person)
        return person.index
    }

    mutating func marry(_ a: Int, _ b: Int, _ random: inout SplitMix64) {
        let type = random.chance(0.8) ? "Spouse" : "Partner"
        ties.append(Tie(owner: a, type: type, related: b))
        // Half the couples carry a row on both sides; the app derives the other direction.
        if random.chance(0.5) { ties.append(Tie(owner: b, type: type, related: a)) }
        if type == "Spouse", random.chance(0.5), let year = people[a].born.year.map({ max($0, people[b].born.year ?? $0) + random.int(20...35) }), year <= thisYear {
            let date = DateComponents(year: year, month: random.int(1...12), day: random.int(1...28))
            people[a].anniversary = date
            people[b].anniversary = date
        }
    }

    mutating func parent(_ parent: Int, _ child: Int, _ random: inout SplitMix64) {
        if random.chance(0.7) { ties.append(Tie(owner: parent, type: "Child", related: child)) }
        if random.chance(0.5) {
            let type = random.chance(0.5) ? "Parent" : (people[parent].gender == .female ? "Mother" : "Father")
            ties.append(Tie(owner: child, type: type, related: parent))
        }
    }

    func birthday(age: Int, _ random: inout SplitMix64) -> DateComponents {
        let month = random.int(1...12)
        let day = random.int(1...(month == 2 ? 28 : 30))
        var born = DateComponents(year: thisYear - age, month: month, day: day)
        // A birthday later this year means the person has not turned `age` yet.
        if let date = calendar.date(from: born), date > today { born.year = thisYear - age - 1 }
        return born
    }
}

// MARK: - Upload

extension World {
    func upload(to api: API, random: inout SplitMix64) async throws {
        // Only Meerkat 2.0 sends this key (ADR-0023).
        let isMeerkat2 = try await api.send("GET", "users/me")["hidden_contact_tabs"] != nil
        try await api.send("PATCH", "users/custom-fields", json: ["names": Words.customFields])

        var people = self.people
        print("Contacts")
        for i in people.indices {
            let response = try await api.send("POST", "contacts", json: contactBody(people[i], anniversary: !isMeerkat2, &random))
            guard let contact = response["contact"] as? [String: Any], let id = contact["ID"] as? Int else {
                throw HTTPError(request: "POST contacts", status: 201, body: "no contact ID in the answer")
            }
            people[i].id = id
        }

        if isMeerkat2 {
            print("Life events")
            for person in people {
                guard let anniversary = person.anniversary else { continue }
                try await api.send("POST", "contacts/\(person.id)/life-events",
                                   json: ["type": "Anniversary", "date": format(anniversary)])
            }
        }

        print("Relationships")
        for tie in ties {
            var body: [String: Any] = ["type": tie.type]
            if let related = tie.related {
                let other = people[related]
                body["name"] = [other.first, other.last].filter { !$0.isEmpty }.joined(separator: " ")
                body["related_contact_id"] = other.id
                body["gender"] = other.gender.rawValue
            } else {
                body["name"] = tie.name
                body["gender"] = tie.gender.rawValue
                if let born = tie.born { body["birthday"] = format(born) }
            }
            try await api.send("POST", "contacts/\(people[tie.owner].id)/relationships", json: body)
        }

        print("Employment history")
        for person in people where adultAge(person).map({ $0 >= 22 }) == true && random.chance(0.35) {
            // Meerkat refuses an end date in the future or before the start.
            var start = min(thisYear, (person.born.year ?? thisYear - 40) + random.int(20...26))
            let jobs = random.int(1...3)
            for job in 0..<jobs {
                let end = job == jobs - 1 ? nil : min(thisYear, start + random.int(1...9))
                var body: [String: Any] = [
                    "organization": random.pick(Words.organizations),
                    "job_title": random.pick(Words.jobTitles),
                    "start_date": random.chance(0.5) ? "\(start)" : String(format: "%04d-%02d", start, random.int(1...12)),
                ]
                if random.chance(0.4) { body["department"] = random.pick(Words.departments) }
                if random.chance(0.2) { body["role"] = random.pick(Words.roles) }
                if random.chance(0.2) { body["notes"] = Text.sentences(1...2, &random) }
                if let end { body["end_date"] = "\(end)" }
                try await api.send("POST", "contacts/\(person.id)/employment-history", json: body)
                start = (end ?? thisYear) + random.int(0...1)
                if start > thisYear { break }
            }
        }

        print("Notes")
        for person in people where random.chance(0.4) {
            for _ in 0..<random.int(1...6) {
                try await api.send("POST", "contacts/\(person.id)/notes",
                                   json: ["content": Text.note(&random), "date": iso(daysAgo: random.int(0...1500))])
            }
        }
        print("Journal notes")
        for _ in 0..<max(10, people.count / 12) {
            try await api.send("POST", "notes", json: ["content": Text.note(&random), "date": iso(daysAgo: random.int(0...1500))])
        }

        print("Activities")
        let living = people.filter { $0.deceased == nil }
        for _ in 0..<max(5, people.count * 3 / 10) {
            var ids = Set<Int>()
            for _ in 0..<random.int(1...8) { ids.insert(random.pick(living).id) }
            var body: [String: Any] = [
                "title": random.pick(Words.activityTitles),
                "date": iso(daysAgo: random.chance(0.1) ? -random.int(1...60) : random.int(0...1100)),
                "contact_ids": ids.sorted(),
            ]
            if random.chance(0.6) { body["location"] = random.pick(Words.places) }
            if random.chance(0.5) { body["description"] = Text.sentences(1...4, &random) }
            try await api.send("POST", "activities", json: body)
        }

        print("Reminders")
        let recurrences = ["once", "weekly", "monthly", "quarterly", "six-months", "yearly"]
        let active = people.filter { !$0.archived && $0.deceased == nil }
        for n in 0..<max(6, people.count * 15 / 100) {
            let person = random.pick(active)
            let days = random.chance(0.2) ? random.int(1...60) : -random.int(1...400)
            try await api.send("POST", "contacts/\(person.id)/reminders", json: [
                "message": random.pick(Words.reminders) + " " + person.first,
                "remind_at": iso(daysAgo: days),
                "recurrence": recurrences[n % recurrences.count],
                "reoccur_from_completion": random.chance(0.5),
                "by_mail": false,
                "contact_id": person.id,
            ] as [String: Any])
        }

        print("Profile pictures")
        for person in people where random.chance(0.3) {
            let png = Picture.png(&random)
            let boundary = "seed-\(random.next())"
            var data = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"photo.png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
            data.append(png)
            data.append(Data("\r\n--\(boundary)--\r\n".utf8))
            try await api.send("POST", "contacts/\(person.id)/profile_picture", multipart: (data, boundary))
        }

        print("Archived contacts")
        for person in people where person.archived {
            try await api.send("POST", "contacts/\(person.id)/archive")
        }

        guard isMeerkat2 else { return }
        print("Gifts")
        let statuses = ["idea", "given", "received"]
        for n in 0..<max(6, people.count / 5) {
            let status = statuses[n % statuses.count]
            let day = iso(daysAgo: status == "idea" ? -random.int(1...300) : random.int(1...1100))
            var ids = Set<Int>()
            for _ in 0..<(random.chance(0.3) ? random.int(2...3) : 1) { ids.insert(random.pick(active).id) }
            var body: [String: Any] = [
                "title": random.pick(Words.gifts), "status": status, "contact_ids": ids.sorted(),
                "date": String(day.prefix(random.pick([0, 4, 7, 10]))),
            ]
            if random.chance(0.5) { body["description"] = Text.sentences(1...2, &random) }
            if random.chance(0.4) { body["url"] = "https://shop.example.com/item/\(random.int(100...999))" }
            try await api.send("POST", "gifts", json: body)
        }
    }

    func adultAge(_ person: Person) -> Int? { person.born.year.map { thisYear - $0 } }

    func contactBody(_ p: Person, anniversary: Bool, _ random: inout SplitMix64) -> [String: Any] {
        var body: [String: Any] = ["firstname": p.first, "lastname": p.last, "gender": p.gender.rawValue]
        if p.hasBirthday {
            body["birthday"] = p.yearKnown ? format(p.born) : String(format: "--%02d-%02d", p.born.month ?? 1, p.born.day ?? 1)
        }
        for (key, value) in [("nickname", p.nickname), ("middle_name", p.middle), ("prefix", p.prefix), ("suffix", p.suffix)]
            where !value.isEmpty { body[key] = value }
        if anniversary, let date = p.anniversary { body["anniversary"] = format(date) }
        if let deceased = p.deceased {
            body["is_deceased"] = true
            if random.chance(0.8) { body["deceased_date"] = format(deceased) }
        }
        if !p.circles.isEmpty { body["circles"] = p.circles }

        let handle = Text.ascii(p.first) + "." + (p.last.isEmpty ? "\(p.index)" : Text.ascii(p.last)) + "\(p.index % 97)"
        let age = adultAge(p) ?? 40
        if age >= 12 {
            let domains = ["example.com", "example.net", "example.org"]
            body["emails"] = (0..<random.int(age >= 16 ? 1...3 : 0...1)).map { n in
                ["type": n == 0 ? "home" : random.pick(["work", "other"]), "value": "\(handle)\(n == 0 ? "" : "\(n)")@\(domains[n % 3])"]
            }
            body["phones"] = (0..<random.int(0...3)).map { n in
                ["type": ["cell", "home", "work"][n], "value": String(format: "+1 %@ 555-01%02d", random.pick(Words.areaCodes), random.int(0...99))]
            }
        }
        if age >= 18, random.chance(0.6) {
            body["addresses"] = (0..<random.int(1...2)).map { n in
                let place = random.pick(Words.cities)
                return ["type": n == 0 ? "home" : "work", "street": "\(random.int(1...9800)) \(random.pick(Words.streets))",
                        "city": place.city, "region": place.region, "postal": place.postal, "country": place.country]
            }
        }
        if random.chance(0.15) { body["urls"] = [["type": "home", "value": "https://example.org/~\(handle)"]] }
        if random.chance(0.1) {
            body["impps"] = [["type": random.pick(["signal", "telegram", "matrix"]), "value": "@\(handle)"]]
        }
        if age >= 22, random.chance(0.3) {
            body["organization"] = random.pick(Words.organizations)
            body["job_title"] = random.pick(Words.jobTitles)
            if random.chance(0.4) { body["department"] = random.pick(Words.departments) }
            if random.chance(0.2) { body["role"] = random.pick(Words.roles) }
            if random.chance(0.2) { body["work_information"] = Text.sentences(1...2, &random) }
        }
        if random.chance(0.2) { body["how_we_met"] = Text.sentences(1...2, &random) }
        if random.chance(0.15) { body["food_preference"] = random.pick(Words.food) }
        if random.chance(0.1) { body["contact_information"] = Text.sentences(1...1, &random) }
        if random.chance(0.25) {
            var fields: [String: String] = [:]
            for name in Words.customFields where random.chance(0.5) { fields[name] = random.pick(Words.customValues[name] ?? ["Yes"]) }
            if !fields.isEmpty { body["custom_fields"] = fields }
        }
        return body
    }

    func format(_ date: DateComponents) -> String {
        String(format: "%04d-%02d-%02d", date.year ?? 2000, date.month ?? 1, date.day ?? 1)
    }

    /// A UTC timestamp `days` days before today (after, when negative), at a time of day that
    /// follows from the day count.
    func iso(daysAgo days: Int) -> String {
        let start = calendar.startOfDay(for: today)
        let date = start.addingTimeInterval(TimeInterval(-days * 86_400 + (9 + abs(days) % 10) * 3600))
        return date.formatted(.iso8601)
    }
}

// MARK: - Text

enum Text {
    static func sentences(_ count: ClosedRange<Int>, _ random: inout SplitMix64) -> String {
        (0..<random.int(count)).map { _ in random.pick(Words.sentences) }.joined(separator: " ")
    }

    /// Mostly short notes, some paragraphs, and a few close to Meerkat's 5,000-character limit.
    static func note(_ random: inout SplitMix64) -> String {
        let roll = random.int(0...99)
        if roll < 70 { return sentences(1...3, &random) }
        if roll < 95 { return (0..<random.int(2...4)).map { _ in sentences(3...6, &random) }.joined(separator: "\n\n") }
        var text = ""
        while true {
            let paragraph = sentences(4...7, &random)
            if text.count + paragraph.count + 2 > 4_950 { break }
            text += (text.isEmpty ? "" : "\n\n") + paragraph
        }
        return text
    }

    /// Lowercase ASCII for email and web handles: "Zoë Nguyễn" becomes "zoe" and "nguyen".
    static func ascii(_ s: String) -> String {
        let latin = s.applyingTransform(.toLatin, reverse: false) ?? s
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        let letters = plain.lowercased().unicodeScalars.filter { ("a"..."z").contains($0) }
        return letters.isEmpty ? "x" : String(String.UnicodeScalarView(letters))
    }
}

// MARK: - Pictures

enum Picture {
    /// A 400×400 abstract image: a coloured background with a few circles. No faces.
    static func png(_ random: inout SplitMix64) -> Data {
        let size = 400
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { fail("Cannot create a drawing context.") }
        func colour(_ random: inout SplitMix64) -> CGColor {
            CGColor(red: CGFloat(random.int(40...230)) / 255, green: CGFloat(random.int(40...230)) / 255,
                    blue: CGFloat(random.int(40...230)) / 255, alpha: 1)
        }
        context.setFillColor(colour(&random))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        for _ in 0..<random.int(2...5) {
            context.setFillColor(colour(&random))
            let r = CGFloat(random.int(40...160))
            context.fillEllipse(in: CGRect(x: CGFloat(random.int(0...size)) - r, y: CGFloat(random.int(0...size)) - r,
                                           width: 2 * r, height: 2 * r))
        }
        guard let image = context.makeImage() else { fail("Cannot draw a picture.") }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { fail("Cannot encode a picture.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { fail("Cannot encode a picture.") }
        return data as Data
    }
}

// MARK: - Word lists (invented or generic)

enum Words {
    static let maleNames = [
        "James", "Liam", "Noah", "Oliver", "Elijah", "Lucas", "Mateo", "Ethan", "Henry", "Owen", "Samuel",
        "Daniel", "Leo", "Julian", "Hiroshi", "Kenji", "Wei", "Jun", "Rahul", "Arjun", "Omar", "Yusuf",
        "José", "Andrés", "Sébastien", "Jürgen", "Søren", "Bjørn", "Łukasz", "Mikołaj", "Đức", "Kwame",
        "Tariq", "Ivan", "Dmitri", "Niall", "Seán", "Matthias", "Anders", "Paulo", "Thabo", "Raphaël",
    ]
    static let femaleNames = [
        "Olivia", "Emma", "Charlotte", "Amelia", "Sophia", "Mia", "Isabella", "Ava", "Evelyn", "Harper",
        "Nora", "Hazel", "Aiko", "Yuki", "Mei", "Lan", "Priya", "Ananya", "Fatima", "Layla", "María",
        "Lucía", "Zoë", "Chloé", "Renée", "Jördis", "Ingrid", "Åsa", "Małgorzata", "Zofia", "Ngọc",
        "Ama", "Amara", "Olga", "Siobhán", "Aoife", "Brigitte", "Freya", "Leilani", "Inés", "Thandiwe",
    ]
    static let surnames = [
        "Smith", "Johnson", "Williams", "Brown", "Jones", "Miller", "Davis", "García", "Rodríguez", "Martínez",
        "Hernández", "López", "Wilson", "Anderson", "Taylor", "Thomas", "Moore", "Jackson", "Martin", "Lee",
        "Thompson", "White", "Harris", "Clark", "Lewis", "Walker", "Young", "Allen", "King", "Wright", "Scott",
        "Nguyễn", "Trần", "Kim", "Park", "Chen", "Wang", "Tanaka", "Suzuki", "Patel", "Singh", "Khan",
        "Müller", "Schröder", "Weiß", "Søndergaard", "Kowalski", "Wiśniewski", "O'Brien", "Ó Súilleabháin",
        "Dubois", "Lefèvre", "Rossi", "Ferrari", "Novák", "Dvořák", "Mensah", "Okafor", "Ivanova", "Lindqvist",
        "de la Cruz", "van der Berg", "MacLeod", "Fitzgerald",
    ]
    static let nicknames = ["Bud", "Sunny", "Ace", "Bea", "Kiki", "Dex", "Lulu", "Max", "Pip", "Jojo", "Teddy", "Nina"]
    static let circles = [
        "Family", "Friends", "Work", "Book Club", "Climbing", "Neighbors", "School Parents", "Choir",
        "Alumni", "Soccer", "Board Games", "Volunteers",
    ]
    static let customFields = ["Shirt size", "Allergies", "Favorite drink", "Kids' school"]
    static let customValues = [
        "Shirt size": ["S", "M", "L", "XL"],
        "Allergies": ["Peanuts", "Shellfish", "Cats", "None"],
        "Favorite drink": ["Espresso", "Green tea", "Lemonade", "Ginger ale"],
        "Kids' school": ["Maple Street Elementary", "Riverside Middle", "Hillcrest High"],
    ]
    static let areaCodes = ["202", "206", "312", "415", "512", "617", "303", "404", "612", "919"]
    static let streets = [
        "Maple St", "Oak Ave", "Cedar Ln", "Elm St", "Pine Rd", "Birch Way", "Willow Ct", "Lakeview Dr",
        "Hillside Ave", "Meadow Ln", "Rue des Lilas", "Lindenstraße 4a", "Calle del Sol",
    ]
    static let cities: [(city: String, region: String, postal: String, country: String)] = [
        ("Springfield", "IL", "62701", "USA"), ("Portland", "OR", "97201", "USA"), ("Austin", "TX", "73301", "USA"),
        ("Asheville", "NC", "28801", "USA"), ("Madison", "WI", "53703", "USA"), ("Burlington", "VT", "05401", "USA"),
        ("Toronto", "ON", "M5H 2N2", "Canada"), ("Lyon", "", "69001", "France"), ("München", "BY", "80331", "Germany"),
        ("Kraków", "", "30-001", "Poland"), ("Osaka", "", "530-0001", "Japan"), ("Dublin", "", "D02 X285", "Ireland"),
    ]
    static let organizations = [
        "Northwind Traders", "Contoso Health", "Fabrikam Labs", "Blue Yonder Airlines", "Lakeside Library",
        "Riverbend School District", "Summit Engineering", "Green Valley Co-op", "Harbor Freight Lines", "Acme Bakery",
    ]
    static let jobTitles = [
        "Teacher", "Nurse", "Software Engineer", "Accountant", "Electrician", "Chef", "Product Manager",
        "Librarian", "Pharmacist", "Architect", "Graphic Designer", "Paramedic", "Data Analyst",
    ]
    static let departments = ["Finance", "Engineering", "Operations", "Marketing", "Research", "Facilities"]
    static let roles = ["Team lead", "Mentor", "Union rep", "On-call", "Founder"]
    static let food = ["Vegetarian", "Vegan", "No pork", "Gluten-free", "Loves spicy food", "Lactose intolerant"]
    static let places = [
        "Their place", "Our place", "Riverside Park", "The Corner Café", "Main Street Diner", "Community Center",
        "Lake Cabin", "Trailhead parking lot", "City Library", "Airport",
    ]
    static let gifts = [
        "Wool scarf", "Cookbook", "Tea sampler", "Board game", "Concert tickets", "Fountain pen", "House plant",
        "Picnic blanket", "Jigsaw puzzle", "Coffee beans", "Bird feeder", "Travel mug", "Photo album", "Garden gloves",
    ]
    static let activityTitles = [
        "Dinner", "Coffee", "Hike", "Birthday party", "Game night", "Wedding", "Graduation", "Phone call",
        "Brunch", "Camping trip", "Concert", "Moving day", "Book club", "Soccer match", "Holiday visit",
    ]
    static let reminders = ["Call", "Send a card to", "Check in with", "Return the book to", "Plan a visit with", "Ask about the trip with"]
    static let sentences = [
        "We talked about the garden and the new tomatoes.", "They are thinking about moving closer to the lake.",
        "Asked me to bring the photos from last summer.", "Starting a new job in the spring.",
        "The kids are doing well in school this year.", "Recommended a mystery novel I should read.",
        "Has been training for a half marathon.", "Is learning to play the cello.", "Their dog had puppies.",
        "Wants to plan a trip to the mountains in the fall.", "Recovering well after the knee surgery.",
        "Is volunteering at the food bank on Saturdays.", "Mentioned a great taco place downtown.",
        "We should meet for coffee next month.", "Building a canoe in the garage.",
        "Just got back from visiting family overseas.", "Remember to ask about the new house.",
        "Loves old movies, especially musicals.", "Is allergic to cats, so meet somewhere else.",
        "Offered to help with the move.", "Sends greetings to everyone.", "Started a small pottery studio.",
        "Will host the next game night.", "Their daughter is starting university.", "Planted twelve apple trees.",
    ]
}
