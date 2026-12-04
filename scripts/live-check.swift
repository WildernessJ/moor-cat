import Foundation

@main
struct LiveCheck {
    /// Meerkat refills its per-IP bucket at one request per 600 ms; staying slower never
    /// drains the bucket other clients share.
    static let pause = Duration.milliseconds(650)

    static func main() async {
        let env = ProcessInfo.processInfo.environment
        guard let rawToken = env["MEERKAT_TOKEN"], let rawURL = env["MEERKAT_URL"] else {
            exit("Set MEERKAT_URL and MEERKAT_TOKEN in the environment. The token is never taken as an argument.", 2)
        }
        guard let server = ServerURL(userInput: rawURL) else { exit("MEERKAT_URL must be an https:// address.", 2) }
        guard let token = APIToken(userInput: rawToken) else { exit("MEERKAT_TOKEN must start with meerkat_.", 2) }
        let secret = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)

        let directory: Directory
        do {
            directory = try await MeerkatClient(credentials: Credentials(server: server, token: token)).directory()
        } catch {
            exit("Directory fetch failed: \(error)", 2)
        }

        let session = URLSession(configuration: MeerkatClient.sessionConfiguration())
        func fetch<T: Decodable>(_ path: String, as _: T.Type) async -> T {
            try? await Task.sleep(for: pause)
            var request = URLRequest(url: server.url.appending(path: "api/v1/\(path)"))
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else { exit("GET \(path) answered HTTP \(status).", 2) }
                return try JSONDecoder().decode(T.self, from: data)
            } catch {
                exit("GET \(path) failed: \(error)", 2)
            }
        }

        let ids = directory.contactIDs
        print("contacts in snapshot: \(ids.count); checking 3 endpoints each, about \(ids.count * 2) s")
        var outgoingRows = 0, incomingRows = 0, collapsedRows = 0, jobs = 0, mismatches = 0

        for (index, id) in ids.enumerated() {
            let page = directory.page(for: id)!
            let outgoing = await fetch("contacts/\(id.rawValue)/relationships", as: OutgoingReply.self)
                .relationships ?? []
            let incoming = await fetch("contacts/\(id.rawValue)/incoming-relationships", as: IncomingReply.self)
                .incoming_relationships ?? []
            let endpointJobs = await fetch("contacts/\(id.rawValue)/employment-history", as: EmploymentReply.self)
                .employment_history?.map(\.ID) ?? []

            let derivedOut = Set(page.outgoing.map(\.rowID)), endpointOut = Set(outgoing.map(\.ID))
            let derivedIn = Set(page.incoming.map(\.rowID)), endpointIn = Set(incoming.map(\.ID))
            let linkedFromHere = Set(outgoing.compactMap(\.related_contact_id))
            let reciprocal = Set(incoming.filter { linkedFromHere.contains($0.contact_id) }.map(\.ID))

            var problems: [String] = []
            if derivedOut != endpointOut {
                problems.append("outgoing only derived \(sorted(derivedOut.subtracting(endpointOut))), "
                    + "only endpoint \(sorted(endpointOut.subtracting(derivedOut)))")
            }
            if !derivedIn.isSubset(of: endpointIn) {
                problems.append("incoming only derived \(sorted(derivedIn.subtracting(endpointIn)))")
            }
            let missing = endpointIn.subtracting(derivedIn)
            if !missing.isSubset(of: reciprocal) {
                problems.append("incoming missing and not reciprocal \(sorted(missing.subtracting(reciprocal)))")
            }
            if !derivedIn.isDisjoint(with: reciprocal) {
                problems.append("reciprocal incoming not collapsed \(sorted(derivedIn.intersection(reciprocal)))")
            }
            let derivedJobs = page.person.details.employment.jobs.map(\.id)
            if derivedJobs != endpointJobs {
                problems.append("job order derived \(derivedJobs), endpoint \(endpointJobs)")
            }
            if !problems.isEmpty {
                mismatches += 1
                print("MISMATCH contact \(id.rawValue): " + problems.joined(separator: "; "))
            }
            outgoingRows += endpointOut.count
            incomingRows += endpointIn.count
            collapsedRows += missing.intersection(reciprocal).count
            jobs += endpointJobs.count
            if (index + 1) % 20 == 0 { print("checked \(index + 1)/\(ids.count)") }
        }

        print("""
            contacts checked: \(ids.count)
            outgoing rows (endpoint): \(outgoingRows)
            incoming rows (endpoint): \(incomingRows), collapsed as reciprocal: \(collapsedRows)
            jobs (endpoint): \(jobs)
            contacts with a mismatch: \(mismatches)
            """)
        if mismatches > 0 {
            print("A contact edited during the check can mismatch; rerun before trusting a single one.")
        }
        Foundation.exit(mismatches == 0 ? 0 : 1)
    }

    static func exit(_ message: String, _ code: Int32) -> Never {
        FileHandle.standardError.write(Data("live-check: \(message)\n".utf8))
        Foundation.exit(code)
    }

    static func sorted(_ ids: Set<UInt>) -> [UInt] { ids.sorted() }
}

private struct EndpointRow: Decodable {
    let ID: UInt
    let contact_id: UInt
    let related_contact_id: UInt?
}

private struct EndpointJob: Decodable { let ID: UInt }

private struct OutgoingReply: Decodable { let relationships: [EndpointRow]? }
private struct IncomingReply: Decodable { let incoming_relationships: [EndpointRow]? }
private struct EmploymentReply: Decodable { let employment_history: [EndpointJob]? }
