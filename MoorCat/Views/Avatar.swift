import SwiftUI
import UIKit

struct Avatar: View {
    enum Resolution { case thumbnail, full }

    @Environment(AppModel.self) private var model
    let person: Person
    let size: CGFloat
    /// `.full` shows the thumbnail or initials at once, then the full photo when it arrives.
    var resolution: Resolution = .thumbnail
    @State private var full: UIImage?

    var body: some View {
        Group {
            if let full {
                Image(uiImage: full)
                    .resizable()
                    .scaledToFill()
                    .accessibilityLabel("Photo of \(person.displayName)")
                    .accessibilityIdentifier("contact-photo-full")
            } else if let data = person.thumbnail.jpeg, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(initials)
                    .font(.system(size: size * 0.4, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.gray.gradient)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // The full photo stays visible to accessibility so the live UI test can find it.
        .accessibilityHidden(full == nil)
        .task(id: resolution == .full ? person.photo : nil) {
            full = nil
            guard resolution == .full, let key = person.photoKey, let photo = await model.photo(for: key) else { return }
            full = UIImage(data: photo.data)
        }
    }

    private var initials: String {
        // The first name leads the display name, so it gives the first initial (#88).
        let given = person.firstName.isEmpty ? person.nickname : person.firstName
        return [given, person.lastName].compactMap(\.first).map(String.init).joined()
    }
}
