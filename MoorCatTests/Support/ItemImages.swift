import Foundation
@testable import MoorCat

/// The image endpoints of one table of notes or activities, as item_image_controller.go (v2.0.1) has
/// them: every upload gets a new name and removes the old file, and a GET or DELETE with no image is
/// a 404. The caller moves `UpdatedAt` when `changed` is true.
struct ItemImages {
    /// The bytes of each image that a record names, by its name.
    private(set) var files: [String: Data] = [:]
    private var uploads = 0

    mutating func respond(to request: URLRequest, for record: inout JSONObject)
        -> (reply: StubServer.Reply, changed: Bool) {
        let current: String? = if case .string(let name)? = record["image"], !name.isEmpty { name } else { nil }
        let missing = (StubServer.Reply(status: 404, body: Fixture.error("NOT_FOUND", "Image not found")), false)
        switch request.httpMethod {
        case "GET":
            guard let current else { return missing }
            return (.jpeg(files[current] ?? Fixture.jpeg()), false)
        case "POST":
            guard let jpeg = StubServer.jpegPart("image", of: request) else {
                return (.init(status: 400, body: Fixture.error("MISSING_FIELD", "image")), false)
            }
            uploads += 1
            let name = "\(uploads)_image.jpg"
            files[name] = jpeg
            if let current { files[current] = nil }
            record["image"] = .string(name)
            return (.init(status: 200, body: Fixture.json(["image": name])), true)
        default:
            guard let current else { return missing }
            files[current] = nil
            record["image"] = .string("")
            return (.init(status: 200, body: Fixture.json(["image": ""])), true)
        }
    }
}

extension StubServer {
    /// The bytes of the multipart part named `name`, when they start like a JPEG.
    static func jpegPart(_ name: String, of request: URLRequest) -> Data? {
        guard let type = request.value(forHTTPHeaderField: "Content-Type"),
              let boundary = type.firstMatch(of: /^multipart\/form-data; boundary=(.+)$/)?.1,
              let body = request.httpBody
        else { return nil }
        let delimiter = Data("\r\n--\(boundary)".utf8)
        for part in (Data("\r\n".utf8) + body).split(separator: delimiter) {
            guard let end = part.firstRange(of: Data("\r\n\r\n".utf8)) else { continue }
            let headers = String(decoding: part[part.startIndex..<end.lowerBound], as: UTF8.self)
            let content = Data(part[end.upperBound...])
            if headers.contains("name=\"\(name)\""), content.starts(with: [0xFF, 0xD8, 0xFF]) { return content }
        }
        return nil
    }
}
