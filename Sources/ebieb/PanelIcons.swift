import SwiftUI

/// Books on a shelf, for the library on the Mac.
struct LibraryIcon: View {
    private let books: [(color: Color, height: CGFloat)] = [(.red, 0.78), (.orange, 0.62), (.teal, 0.86), (.indigo, 0.7)]

    var body: some View {
        Canvas { context, size in
            let shelf = size.height * 0.1, gap = size.width * 0.03
            let width = (size.width - gap * 5) / 4
            for (i, book) in books.enumerated() {
                let height = size.height * book.height
                let rect = CGRect(x: gap + CGFloat(i) * (width + gap), y: size.height - shelf - height, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(book.color.opacity(0.85)))
                let band = CGRect(x: rect.minX, y: rect.minY + height * 0.16, width: width, height: size.height * 0.05)
                context.fill(Path(band), with: .color(.white.opacity(0.75)))
            }
            let plank = CGRect(x: 0, y: size.height - shelf, width: size.width, height: shelf)
            context.fill(Path(roundedRect: plank, cornerRadius: 1.5), with: .color(.brown))
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }
}

/// An e-reader with a page of text, for the Kobo.
struct ReaderIcon: View {
    var body: some View {
        Canvas { context, size in
            let body = CGRect(x: size.width * 0.14, y: 0, width: size.width * 0.72, height: size.height)
            context.fill(Path(roundedRect: body, cornerRadius: 5), with: .color(Color(white: 0.22)))
            context.stroke(Path(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4.5), with: .color(Color(white: 0.5)), lineWidth: 1)
            let screen = CGRect(x: body.minX + 4, y: 4, width: body.width - 8, height: size.height - 12)
            context.fill(Path(roundedRect: screen, cornerRadius: 1.5), with: .color(Color(red: 0.95, green: 0.94, blue: 0.9)))
            for line in 0..<6 {
                let width = (screen.width - 6) * (line == 5 ? 0.55 : 1)
                let rect = CGRect(x: screen.minX + 3, y: screen.minY + 4 + CGFloat(line) * 4.6, width: width, height: 1.6)
                context.fill(Path(rect), with: .color(Color(white: 0.45)))
            }
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }
}
