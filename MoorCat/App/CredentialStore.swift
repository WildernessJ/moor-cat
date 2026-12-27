import Foundation

protocol CredentialStore: Sendable {
    func load() throws -> Credentials?
    func save(_ credentials: Credentials) throws
    func delete() throws
}

struct KeychainCredentialStore: CredentialStore {
    var service = "org.holdy.moorcat.meerkat"

    private var item: KeychainItem { KeychainItem(service: service) }

    func load() throws -> Credentials? {
        try item.load().map { try JSONDecoder().decode(Credentials.self, from: $0) }
    }

    func save(_ credentials: Credentials) throws { try item.save(JSONEncoder().encode(credentials)) }

    func delete() throws { try item.delete() }
}
