import SwiftUI
import UIKit

struct Avatar: View {
    let person: Person
    let size: CGFloat

    var body: some View {
        Group {
            if let data = person.thumbnailJPEG, let image = UIImage(data: data) {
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
        .accessibilityHidden(true)
    }

    private var initials: String {
        let given = person.nickname.isEmpty ? person.firstName : person.nickname
        return [given, person.lastName].compactMap(\.first).map(String.init).joined()
    }
}
