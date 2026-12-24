import SwiftUI
import UIKit
import WeShouldGoDomain

/// Trip ⋯ → Export: a printable PDF, a calendar file, or a text summary.
struct TripExportMenu: View {
    let trip: Trip
    let travelers: [Traveler]

    var body: some View {
        Menu("Export", systemImage: "square.and.arrow.up") {
            Button("Printable Itinerary (PDF)", systemImage: "doc.richtext") {
                let document = TripExport.document(for: trip, travelers: travelers.map(\.info), includesCodes: true)
                share(TripPDF.render(document), extension: "pdf")
            }
            if trip.start != nil {
                Button("Calendar File (.ics)", systemImage: "calendar") {
                    guard let calendar = TripExport.calendarFile(for: trip) else { return }
                    share(Data(calendar.utf8), extension: "ics")
                }
            }
            Button("Text Summary", systemImage: "text.alignleft") {
                SharePresenter.share([TripExport.document(for: trip, travelers: travelers.map(\.info), includesCodes: false).text])
            }
        }
    }

    private func share(_ data: Data, extension fileExtension: String) {
        let name = trip.title.split { !($0.isLetter || $0.isNumber) }.joined(separator: " ")
        let folder = FileManager.default.temporaryDirectory.appending(path: "Export", directoryHint: .isDirectory)
        let url = folder.appending(path: "\(name.isEmpty ? "Trip" : name).\(fileExtension)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            SharePresenter.share([url])
        } catch {
            print("Export failed: \(error)")
        }
    }
}

/// Draws a trip on US Letter pages, black on white, with real text (so it stays searchable).
enum TripPDF {
    private static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    private static let margin: CGFloat = 48
    private static let timeColumn: CGFloat = 70

    static func render(_ document: TripDocument) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            var y = margin
            let width = page.width - margin * 2

            func text(_ string: String, size: CGFloat, weight: UIFont.Weight = .regular, color: UIColor = .black) -> NSAttributedString {
                NSAttributedString(string: string, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
            }
            func height(_ string: NSAttributedString, _ width: CGFloat) -> CGFloat {
                string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height.rounded(.up)
            }
            func draw(_ string: NSAttributedString, x: CGFloat, width: CGFloat) -> CGFloat {
                let size = height(string, width)
                string.draw(with: CGRect(x: x, y: y, width: width, height: size), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                return size
            }
            func makeRoom(for needed: CGFloat) {
                if y + needed > page.height - margin, y > margin {
                    context.beginPage()
                    y = margin
                }
            }

            y += draw(text(document.title, size: 22, weight: .bold), x: margin, width: width) + 4
            if !document.subtitle.isEmpty {
                y += draw(text(document.subtitle, size: 11, color: .darkGray), x: margin, width: width) + 6
            }
            for section in document.sections {
                let heading = text(section.heading, size: 13, weight: .semibold)
                let headingHeight = height(heading, width)
                // A heading never sits alone at the bottom of a page.
                makeRoom(for: headingHeight + 44)
                y += 12
                y += draw(heading, x: margin, width: width) + 4
                let hasTimes = section.lines.contains { !$0.time.isEmpty }
                let x = hasTimes ? margin + timeColumn : margin
                let lineWidth = page.width - margin - x
                for line in section.lines {
                    let title = text(line.title, size: 11)
                    let detail = text(line.detail, size: 9.5, color: .darkGray)
                    makeRoom(for: height(title, lineWidth) + (line.detail.isEmpty ? 0 : height(detail, lineWidth)) + 5)
                    if !line.time.isEmpty { _ = draw(text(line.time, size: 11, color: .darkGray), x: margin, width: timeColumn - 6) }
                    y += draw(title, x: x, width: lineWidth)
                    if !line.detail.isEmpty { y += draw(detail, x: x, width: lineWidth) }
                    y += 5
                }
            }
        }
    }
}
