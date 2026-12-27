import SwiftUI
import WidgetKit

/// The first line of a Home Screen widget: what it shows, and how many when that is known. A tap
/// opens its tab. It needs a link of its own: iOS gives a tap close to a row's link to that link, and
/// the first row is close.
struct WidgetHeader: View {
    let title: String
    let systemImage: String
    var count: Int?
    let opens: WidgetLink

    var body: some View {
        Link(destination: opens.url) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                Text(title)
                Spacer(minLength: 0)
                if let count { Text(count, format: .number) }
            }
            .contentShape(Rectangle())
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.tint)
        .widgetAccentable()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        // The rows need the height more than the title does.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count.map { "\(title), \($0) due" } ?? title)
        .accessibilityAddTraits(.isLink)
    }
}

/// A Home Screen widget with something to say instead of rows.
struct WidgetNotice: View {
    let title: String
    let systemImage: String
    let text: String
    let opens: WidgetLink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: title, systemImage: systemImage, opens: opens)
            Spacer(minLength: 0)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.5)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// As many of the items as the widget's height holds at this text size, and at least the first.
/// `ViewThatFits` is safe here: it picks how many rows, and each row keeps a line limit.
struct FittingRows<Item, Row: View>: View {
    let items: [Item]
    let most: Int
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach((1...max(1, min(most, items.count))).reversed(), id: \.self) { count in
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(items.prefix(count).enumerated()), id: \.offset) { row($0.element) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// One contact in a Home Screen widget. A tap opens the contact.
struct ContactRow: View {
    let title: String
    let details: [String]
    var isUrgent = false
    /// The widget has the width for all details on one line at any text size.
    var isWide = false
    /// Title and details side by side at standard text sizes.
    var isSideBySide = false
    let contact: ContactID
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isSideBySide && !isLarge ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        Link(destination: WidgetLink.contact(contact).url) {
            layout {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(isLarge && !isWide ? details : [details.joined(separator: " · ")], id: \.self) { detail in
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(isUrgent ? Color.red : Color.secondary)
                        .layoutPriority(1)
                }
            }
            .lineLimit(1)
            // At the largest sizes the one row shrinks to the widget's height.
            .minimumScaleFactor(isLarge ? 0.6 : 0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        // One row at the largest sizes would be taller than the widget.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([title] + details).joined(separator: ", "))
        .accessibilityAddTraits(.isLink)
    }
}

/// The Lock Screen's rectangle: a headline and up to two lines.
struct RectangularLines: View {
    let headline: String
    let systemImage: String
    var lines: [String] = []
    /// What VoiceOver reads instead of the lines joined.
    var spoken: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                Text(headline)
            }
            .font(.headline)
            .minimumScaleFactor(0.6)
            .widgetAccentable()
            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element) }
                .minimumScaleFactor(0.85)
        }
        .lineLimit(1)
        // Three lines at a larger size are taller than the rectangle.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken ?? ([headline] + lines).joined(separator: ", "))
    }
}
