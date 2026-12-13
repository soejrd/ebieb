// Draws the app icon: the library's bookshelf on orange. Usage: scripts/icon.sh
import AppKit
import SwiftUI

struct AppIcon: View {
    private let books: [(color: Color, width: CGFloat, height: CGFloat)] = [
        (Color(red: 0.80, green: 0.20, blue: 0.22), 118, 430),
        (Color(red: 1.00, green: 0.96, blue: 0.88), 100, 350),
        (Color(red: 0.10, green: 0.52, blue: 0.56), 126, 480),
        (Color(red: 0.25, green: 0.24, blue: 0.52), 106, 390),
    ]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.74, blue: 0.30), Color(red: 0.95, green: 0.42, blue: 0.10)],
                                     startPoint: .top, endPoint: .bottom))
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(books.indices, id: \.self) { i in
                        let book = books[i], band = i == 1 ? Color(red: 0.95, green: 0.50, blue: 0.16) : .white.opacity(0.85)
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(book.color)
                            .overlay(alignment: .top) { Rectangle().fill(band).frame(height: 26).padding(.top, 64) }
                            .overlay(alignment: .bottom) { Rectangle().fill(band).frame(height: 14).padding(.bottom, 50) }
                            .frame(width: book.width, height: book.height)
                    }
                }
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 0.42, green: 0.22, blue: 0.12)).frame(width: 580, height: 52)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.22), radius: 14, y: 10)
        }
        .frame(width: 824, height: 824)
        .frame(width: 1024, height: 1024)
    }
}

let folder = CommandLine.arguments[1]
MainActor.assumeIsolated {
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = CGFloat(size * scale)
            let renderer = ImageRenderer(content: AppIcon())
            renderer.scale = pixels / 1024
            let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
            try! png.write(to: URL(filePath: "\(folder)/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
        }
    }
}
