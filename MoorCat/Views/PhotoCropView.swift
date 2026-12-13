import SwiftUI

/// Move and Scale, as in iOS Contacts: the picked picture under a square frame, dimmed outside the
/// circle the avatar shows. Drags and pinches only feed `PhotoCrop`, which keeps the square legal.
/// Choose without a gesture keeps the centred square, so VoiceOver users can still set a photo.
struct PhotoCropView: View {
    let picked: PickedPhoto
    let cancel: () -> Void
    let choose: (PhotoCrop) -> Void
    @State private var crop: PhotoCrop
    @State private var lastDrag = CGSize.zero
    @State private var lastMagnification = 1.0
    @Environment(\.dynamicTypeSize) private var typeSize

    init(picked: PickedPhoto, cancel: @escaping () -> Void, choose: @escaping (PhotoCrop) -> Void) {
        self.picked = picked
        self.cancel = cancel
        self.choose = choose
        _crop = State(initialValue: PhotoCrop(width: picked.width, height: picked.height))
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Move and Scale")
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding()
                .accessibilityAddTraits(.isHeader)
            GeometryReader { proxy in
                picture(in: proxy.size)
            }
            .clipped()
            .accessibilityHidden(true)
            let buttons = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout())
            buttons {
                Button("Cancel", action: cancel)
                    .accessibilityIdentifier("photo-crop-cancel")
                if !typeSize.isAccessibilitySize { Spacer() }
                Button("Choose") { choose(crop) }
                    .bold()
                    .accessibilityIdentifier("photo-crop-choose")
            }
            .padding()
        }
        .foregroundStyle(.white)
        .background(.black)
        .environment(\.colorScheme, .dark)
    }

    /// The square is as wide as the space allows, centred; the picture is scaled so the crop's
    /// square fills it, and the rest of the picture shows dimmed around it.
    private func picture(in size: CGSize) -> some View {
        let side = min(size.width, size.height)
        let frame = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
        let square = crop.square
        let scale = side / square.width
        return ZStack(alignment: .topLeading) {
            Image(decorative: picked.preview, scale: 1)
                .resizable()
                .frame(width: Double(picked.width) * scale, height: Double(picked.height) * scale)
                .offset(x: frame.minX - square.minX * scale, y: frame.minY - square.minY * scale)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addEllipse(in: frame)
            }
            .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(
            DragGesture()
                .onChanged { value in
                    crop.pan(by: CGSize(width: (value.translation.width - lastDrag.width) / side,
                                        height: (value.translation.height - lastDrag.height) / side))
                    lastDrag = value.translation
                }
                .onEnded { _ in lastDrag = .zero }
                .simultaneously(with: MagnifyGesture()
                    .onChanged { value in
                        crop.zoom(by: value.magnification / lastMagnification)
                        lastMagnification = value.magnification
                    }
                    .onEnded { _ in lastMagnification = 1 })
        )
    }
}
