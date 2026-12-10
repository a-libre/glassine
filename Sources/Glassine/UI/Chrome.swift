import SwiftUI

/// The type and the measures of everything in the window that is not the
/// page: the sidebar, the headers, the cards that come up over the glass.
/// It is all set from here, so the chrome reads as one hand and changes
/// together.
///
/// Two faces, both the Mac's own. The words of the interface are Avenir
/// Next at its regular weight, in sentence case: a geometric sans with
/// round, open letters — the wordmark's own kind — light enough to sit
/// beside a page of writing without talking over it. Titles are New York,
/// the system's serif, the way a notebook's cover is not set in the type
/// of its ruled lines. The page keeps the writer's own font; none of this
/// touches it, and neither do symbols, which stay the system's.
enum Chrome {
    // MARK: - Type

    /// The interface's words.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        guard let face = textFace else { return .system(size: size, weight: weight) }
        return .custom(face, fixedSize: size).weight(weight)
    }

    /// A title: a view's name, a card's question, a section of Settings.
    static func title(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        guard let face = titleFace else { return .system(size: size, weight: weight, design: .serif) }
        return .custom(face, fixedSize: size).weight(weight)
    }

    /// Marks and code, where the characters are the point.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// A row of the sidebar, a command, a setting's name.
    static let row = text(13.5)
    /// The second line under a row's name, a count beside it, a key's hint.
    static let detail = text(11.5)
    /// The name over a group of rows: "Recents", "Documents".
    static let label = text(12)

    /// The face of the interface's words; nil is the system's own sans.
    /// One line to change, and a check shot can try another beside it
    /// without a build: `-glassine.chromeFace "Helvetica Neue"`, or
    /// `-glassine.chromeFace system`. Titles the same way, with
    /// `-glassine.chromeTitleFace "Iowan Old Style"`. Nothing in the app
    /// sets these, and they are never read from saved settings.
    private static let textFace: String? = face(argument("glassine.chromeFace") ?? "Avenir Next")
    private static let titleFace: String? = face(argument("glassine.chromeTitleFace") ?? "system")

    private static func face(_ name: String) -> String? {
        name.isEmpty || name == "system" ? nil : name
    }

    private static func argument(_ key: String) -> String? {
        guard let i = CommandLine.arguments.firstIndex(of: "-" + key), i + 1 < CommandLine.arguments.count else { return nil }
        let value = CommandLine.arguments[i + 1]
        return value.isEmpty ? nil : value
    }

    // MARK: - Measures

    /// A row of the sidebar's tree, and the rows over it.
    static let rowHeight: CGFloat = 30
    /// A row that says where its document lives on a second line.
    static let tallRowHeight: CGFloat = 40
    /// How far a folder's contents step in under it.
    static let indent: CGFloat = 16
    /// The plate behind a row that is selected or under the pointer.
    static let rowRadius: CGFloat = 8
    /// A field to type in: search, a name.
    static let fieldRadius: CGFloat = 9
    /// A button, a menu, the ground of a row of choices.
    static let controlRadius: CGFloat = 8

    /// The shape of a control: a soft rectangle, where there were capsules.
    static func control(_ radius: CGFloat = controlRadius) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

// MARK: - Words that are spoken quietly

extension View {
    /// The name over a group of rows, or beside a control: small, in
    /// sentence case, and stepped back.
    func chromeLabel() -> some View {
        font(Chrome.label).opacity(0.5)
    }
}
