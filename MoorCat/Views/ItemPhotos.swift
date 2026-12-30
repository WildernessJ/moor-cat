import PhotosUI
import SwiftUI

private extension AppModel {
    /// The picture for the screen, its longer side at most `longSide` pixels. Nil when it can't load.
    func picture(_ image: EditorImage, longSide: Int) async -> CGImage? {
        let jpeg: PhotoJPEG? = switch image {
        case .picked(let jpeg): jpeg
        case .saved(let key): await photo(for: key)
        }
        guard let jpeg else { return nil }
        return await Self.decode(jpeg, longSide: longSide)
    }

    @concurrent private nonisolated static func decode(_ jpeg: PhotoJPEG, longSide: Int) async -> CGImage? {
        jpeg.decoded(longSide: longSide)
    }
}

/// The image of a note or an activity. It loads when it appears, and again after a refresh when it
/// could not load.
struct ItemPhoto: View {
    enum Size {
        /// A square that crops the picture.
        case thumbnail
        /// The whole picture; with no maximum height, as wide as the space allows.
        case whole(maxHeight: CGFloat?)
    }

    private enum Phase {
        case loading, failed
        case loaded(CGImage, of: EditorImage)
    }

    private struct Request: Equatable {
        let image: EditorImage
        let fetchedAt: Date?
    }

    @Environment(AppModel.self) private var model
    let image: EditorImage
    let label: String
    let size: Size
    @State private var phase = Phase.loading
    @ScaledMetric(relativeTo: .body) private var thumbnailSide: CGFloat = 56

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isImage)
            .task(id: Request(image: image, fetchedAt: model.snapshot?.fetchedAt)) { await load() }
    }

    private func load() async {
        // A row that scrolls back into view keeps its picture.
        if case .loaded(_, of: image) = phase { return }
        phase = .loading
        let picture = await model.picture(image, longSide: pixels)
        if Task.isCancelled { return }
        phase = picture.map { .loaded($0, of: image) } ?? .failed
    }

    /// At three pixels to the point. A thumbnail's longer side allows for the crop of a 2:1 picture.
    private var pixels: Int {
        switch size {
        case .thumbnail: Int(thumbnailSide * 6)
        case .whole: 1200
        }
    }

    @ViewBuilder private var content: some View {
        switch size {
        case .thumbnail:
            Color.clear
                .overlay {
                    if case .loaded(let picture, _) = phase {
                        Image(decorative: picture, scale: 1).resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
                .frame(width: thumbnailSide, height: thumbnailSide)
        case .whole(let maxHeight):
            if case .loaded(let picture, _) = phase {
                Image(decorative: picture, scale: 1).resizable().scaledToFit().frame(maxHeight: maxHeight)
            } else {
                // The usual shape of a photo, so the page moves little when the picture arrives.
                placeholder.aspectRatio(4 / 3, contentMode: .fit).frame(maxHeight: maxHeight)
            }
        }
    }

    private var placeholder: some View {
        Rectangle()
            .fill(Color(.tertiarySystemFill))
            .overlay {
                if case .failed = phase {
                    Image(systemName: "photo.badge.exclamationmark").font(.title2).foregroundStyle(Color.secondary)
                } else {
                    ProgressView()
                }
            }
    }

    private var accessibilityLabel: String {
        switch phase {
        case .loaded: label
        case .loading: "\(label), loading"
        case .failed: "\(label), can't load"
        }
    }
}

/// A saved photo that opens full screen.
private struct ItemPhotoButton: View {
    let key: PhotoKey
    let label: String
    let maxHeight: CGFloat?
    @State private var showsViewer = false

    var body: some View {
        Button { showsViewer = true } label: {
            ItemPhoto(image: .saved(key), label: label, size: .whole(maxHeight: maxHeight))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the photo full screen")
        .frame(maxWidth: .infinity, alignment: .leading)
        // In a list, the photo belongs to the row above it.
        .listRowSeparator(.hidden, edges: .top)
        .fullScreenCover(isPresented: $showsViewer) { PhotoViewer(key: key, label: label) }
    }
}

/// The height of a photo among the rows of a contact page.
let rowPhotoHeight: CGFloat = 220

/// Nothing for a note with no photo.
struct NotePhoto: View {
    let note: Note
    var maxHeight: CGFloat? = rowPhotoHeight

    var body: some View {
        if let key = note.photoKey {
            ItemPhotoButton(key: key, label: "Photo of note, \(note.date.formattedMeerkatDay)", maxHeight: maxHeight)
                .accessibilityIdentifier("note-photo")
        }
    }
}

/// Nothing for an activity with no photo.
struct ActivityPhoto: View {
    let activity: Activity
    var maxHeight: CGFloat? = rowPhotoHeight

    var body: some View {
        if let key = activity.photoKey {
            ItemPhotoButton(key: key, label: "Photo of activity, \(activity.title)", maxHeight: maxHeight)
                .accessibilityIdentifier("activity-photo")
        }
    }
}

/// A list row's text with its record's photo after it, or below it at accessibility text sizes.
struct ThumbnailRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let key: PhotoKey?
    @ViewBuilder let content: Content

    var body: some View {
        if let key {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                content.frame(maxWidth: .infinity, alignment: .leading)
                ItemPhoto(image: .saved(key), label: "Photo", size: .thumbnail)
            }
        } else {
            content
        }
    }
}

/// The photo rows of the note and activity editors. Only Meerkat 2.0 has them.
struct EditorPhotoSection<R: EditableResource>: View {
    @Environment(AppModel.self) private var model
    let editor: RecordEditor<R>
    @State private var picked: PhotosPickerItem?

    var body: some View {
        if model.fieldSettings.release == .v2 {
            let shown = editor.shownImage
            Section("Photo") {
                if let shown {
                    ItemPhoto(image: shown, label: "Photo", size: .whole(maxHeight: rowPhotoHeight))
                        .accessibilityIdentifier("editor-photo")
                }
                PhotosPicker(selection: $picked, matching: .images) {
                    HStack {
                        Label(shown == nil ? "Add Photo" : "Replace Photo", systemImage: "photo")
                        if editor.isPreparingImage {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(editor.isPreparingImage)
                .accessibilityIdentifier("editor-photo-pick")
                .onChange(of: picked) { _, item in
                    guard let item else { return }
                    picked = nil
                    Task { await editor.pickImage { try await item.loadTransferable(type: Data.self) } }
                }
                if shown != nil {
                    Button("Remove Photo", role: .destructive) { editor.removeImage() }
                        .disabled(editor.isPreparingImage)
                        .accessibilityIdentifier("editor-photo-remove")
                }
            }
        }
    }
}

/// One photo on a black screen, with pinch and double-tap zoom.
private struct PhotoViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let key: PhotoKey
    let label: String
    @State private var picture: CGImage?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let picture {
                    ZoomingPicture(picture: picture, label: label).ignoresSafeArea()
                } else if failed {
                    ContentUnavailableView("Can't Load This Photo", systemImage: "photo.badge.exclamationmark",
                                           description: Text("It is not on this iPhone yet, and the server didn't send it."))
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("photo-viewer-close")
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .task {
            picture = await model.picture(.saved(key), longSide: PhotoJPEG.maxItemImageSide)
            failed = picture == nil
        }
    }
}

private struct ZoomingPicture: UIViewRepresentable {
    let picture: CGImage
    let label: String

    func makeUIView(context: Context) -> ZoomingPictureView { ZoomingPictureView(UIImage(cgImage: picture), label: label) }
    func updateUIView(_ view: ZoomingPictureView, context: Context) {}
}

private final class ZoomingPictureView: UIScrollView, UIScrollViewDelegate {
    private let imageView: UIImageView
    private var fittedSize = CGSize.zero

    init(_ image: UIImage, label: String) {
        imageView = UIImageView(image: image)
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 5
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = label
        imageView.accessibilityIdentifier = "photo-viewer-image"
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { nil }

    func viewForZooming(in _: UIScrollView) -> UIView? { imageView }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedSize, let image = imageView.image {
            fittedSize = bounds.size
            zoomScale = 1
            let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
            imageView.bounds.size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            contentSize = imageView.bounds.size
        }
        // A scroll view puts content smaller than itself in its top left corner.
        imageView.center = CGPoint(x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
    }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1 { return setZoomScale(1, animated: true) }
        let point = tap.location(in: imageView)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
             animated: true)
    }
}
