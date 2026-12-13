import Foundation
import Observation

/// Why a photo change stopped.
enum PhotoAlert: Equatable, Sendable {
    /// The picked file is not a picture Moor Cat can read. Nothing was sent.
    case unreadable
    case upload(SendFailure)
}

/// One photo change on a contact page, from the pick through the crop screen to the landed
/// snapshot. Only `AppModel.photoUploader(for:)` makes one. The page keeps it for its progress, crop
/// screen and alert; the upload runs in its own task, so it lands even if the page goes away.
@MainActor
@Observable
final class PhotoUploader {
    enum Phase: Equatable, Sendable {
        case idle, loading
        /// The crop screen waits for the user.
        case cropping(PickedPhoto)
        case uploading
        /// `retry` is what Try Again sends; nil when sending again can't help.
        case failed(PhotoAlert, retry: PhotoUpload?)
    }

    let contact: ContactID
    private(set) var phase: Phase = .idle
    var isBusy: Bool { phase == .loading || phase == .uploading }

    private let client: MeerkatClient
    private let land: @MainActor (PhotoRef, PhotoUpload) async -> Void

    init(contact: ContactID, client: MeerkatClient, land: @escaping @MainActor (PhotoRef, PhotoUpload) async -> Void) {
        self.contact = contact
        self.client = client
        self.land = land
    }

    /// Reads the picked picture for the crop screen. `load` returning nil or throwing counts as
    /// unreadable, and so does a picture ImageIO can't read: the crop screen never shows.
    func pick(_ load: @Sendable () async throws -> Data?) async {
        guard phase == .idle else { return }
        phase = .loading
        guard let data = try? await load(), let picked = await Self.read(data) else {
            phase = .failed(.unreadable, retry: nil)
            return
        }
        phase = .cropping(picked)
    }

    /// Closes the crop screen; nothing is sent.
    func cancel() {
        if case .cropping = phase { phase = .idle }
    }

    /// Sends the part of the picked picture that `crop` keeps.
    func choose(_ crop: PhotoCrop) async {
        guard case .cropping(let picked) = phase else { return }
        phase = .uploading
        guard let upload = await Self.prepare(picked.data, crop) else {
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
    @concurrent private nonisolated static func read(_ data: Data) async -> PickedPhoto? {
        PickedPhoto(data: data)
    }

    @concurrent private nonisolated static func prepare(_ data: Data, _ crop: PhotoCrop) async -> PhotoUpload? {
        PhotoUpload(imageData: data, crop: crop)
    }
}
