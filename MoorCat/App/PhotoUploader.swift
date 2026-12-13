import Foundation
import Observation

/// Why a photo change stopped.
enum PhotoAlert: Equatable, Sendable {
    /// The picked file is not a picture Moor Cat can read. Nothing was sent.
    case unreadable
    case upload(SendFailure)
}

/// One photo change on a contact page, from the pick to the landed snapshot. Only
/// `AppModel.photoUploader(for:)` makes one. The page keeps it for its progress and alert; the
/// upload runs in its own task, so it lands even if the page goes away.
@MainActor
@Observable
final class PhotoUploader {
    enum Phase: Equatable, Sendable {
        case idle, preparing, uploading
        /// `retry` is what Try Again sends; nil when sending again can't help.
        case failed(PhotoAlert, retry: PhotoUpload?)
    }

    let contact: ContactID
    private(set) var phase: Phase = .idle
    var isBusy: Bool { phase == .preparing || phase == .uploading }

    private let client: MeerkatClient
    private let land: @MainActor (PhotoRef, PhotoUpload) async -> Void

    init(contact: ContactID, client: MeerkatClient, land: @escaping @MainActor (PhotoRef, PhotoUpload) async -> Void) {
        self.contact = contact
        self.client = client
        self.land = land
    }

    /// `load` reads the picked picture; nil or a throw counts as unreadable.
    func upload(_ load: @Sendable () async throws -> Data?) async {
        guard !isBusy else { return }
        phase = .preparing
        guard let data = try? await load(), let upload = await Self.prepare(data) else {
            phase = .failed(.unreadable, retry: nil)
            return
        }
        await send(upload)
    }

    /// Sends the same picture again, whether or not the last attempt landed: either way the
    /// contact ends with this picture.
    func retry(_ upload: PhotoUpload) async {
        guard !isBusy else { return }
        await send(upload)
    }

    /// Closes the alert.
    func dismiss() {
        if case .failed = phase { phase = .idle }
    }

    private func send(_ upload: PhotoUpload) async {
        phase = .uploading
        do throws(SendFailure) {
            let ref = try await client.uploadPhoto(upload, of: contact)
            await land(ref, upload)
            phase = .idle
        } catch {
            let retry: PhotoUpload? = switch error {
            case .gone, .rejected: nil
            case .notSaved, .outcomeUnknown: upload
            }
            phase = .failed(.upload(error), retry: retry)
        }
    }

    /// Off the main actor: decoding a camera photo takes a moment.
    @concurrent private nonisolated static func prepare(_ data: Data) async -> PhotoUpload? {
        PickedPhoto(data: data).flatMap { PhotoUpload(imageData: data, crop: PhotoCrop(width: $0.width, height: $0.height)) }
    }
}
