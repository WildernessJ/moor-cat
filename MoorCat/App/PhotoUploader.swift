import Foundation
import Observation

/// Why a photo change stopped.
enum PhotoAlert: Equatable, Sendable {
    /// The picked file is not a picture Moor Cat can read. Nothing was sent.
    case unreadable
    case send(SendFailure)
}

/// What a photo change sends.
enum PhotoChange: Equatable, Sendable {
    case replace(PhotoUpload)
    /// Only Meerkat 2.0 can remove a photo.
    case remove
}

/// A photo change that Meerkat accepted.
enum PhotoLanding: Sendable {
    case replaced(PhotoRef, PhotoUpload)
    case removed
}

/// One photo change on a contact page, from the pick through the crop screen to the landed
/// snapshot. Only `AppModel.photoUploader(for:)` makes one. The page keeps it for its progress, crop
/// screen and alert; the request runs in its own task, so it lands even if the page goes away.
@MainActor
@Observable
final class PhotoUploader {
    enum Phase: Equatable, Sendable {
        case idle, loading
        /// The crop screen waits for the user.
        case cropping(PickedPhoto)
        case uploading, removing
        /// `retry` is what Try Again sends; nil when sending again can't help.
        case failed(PhotoAlert, retry: PhotoChange?)
    }

    let contact: ContactID
    private(set) var phase: Phase = .idle
    var isBusy: Bool { [.loading, .uploading, .removing].contains(phase) }

    private let client: MeerkatClient
    private let land: @MainActor (PhotoLanding) async -> Void

    init(contact: ContactID, client: MeerkatClient, land: @escaping @MainActor (PhotoLanding) async -> Void) {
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
        await send(.replace(upload))
    }

    /// Removes the contact's photo at once, with no crop screen.
    func remove() async {
        guard phase == .idle else { return }
        await send(.remove)
    }

    /// Sends the same change again, whether or not the last attempt landed: either way the
    /// contact ends with this picture, or with none.
    func retry(_ change: PhotoChange) async {
        guard !isBusy else { return }
        await send(change)
    }

    /// Closes the alert.
    func dismiss() {
        if case .failed = phase { phase = .idle }
    }

    private func send(_ change: PhotoChange) async {
        do throws(SendFailure) {
            switch change {
            case .replace(let upload):
                phase = .uploading
                await land(.replaced(try await client.uploadPhoto(upload, of: contact), upload))
            case .remove:
                phase = .removing
                try await client.removePhoto(of: contact)
                await land(.removed)
            }
            phase = .idle
        } catch {
            phase = .failed(.send(error), retry: error.canResend ? change : nil)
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
