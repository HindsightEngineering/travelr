import SwiftData
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import WeShouldGoDomain
import WeShouldGoMaps

/// Flights, drives, stays and documents (spec §5.2 Bookings).
struct BookingsView: View {
    let trip: Trip
    let travelers: [Traveler]
    let model: TripDetailModel

    @Environment(AppModel.self) private var app
    @Environment(\.isTripReadOnly) private var isReadOnly
    @State private var isImporting = false
    @State private var previewURL: URL?
    @State private var copiedCode: String?
    @State private var finder: FinderRequest?

    /// Where a drive leg starts (its origin, the previous leg's end, or home).
    private func routeStart(for leg: Transport) -> WeShouldGoMaps.Coordinate? {
        let legs = trip.orderedTransports
        guard let index = legs.firstIndex(where: { $0.id == leg.id }) else { return nil }
        return DriveTimeCoordinator.routePoints(for: leg, index: index, legs: legs, trip: trip, home: app.repository.householdSettings())?.first
    }

    var body: some View {
        List {
            TripHeaderSection(trip: trip, travelers: travelers)

            CollapsibleSection(id: "\(trip.id)-legs", title: "Getting there & around", symbol: "airplane") {
                if trip.transports.isEmpty {
                    Text("No flights or drives yet").foregroundStyle(.secondary)
                }
                ForEach(trip.orderedTransports) { leg in
                    TransportCard(leg: leg, travelers: travelers, onCopy: copy, onFind: { finder = $0 }, routeStart: routeStart(for: leg))
                        .contentShape(Rectangle())
                        .onTapGesture { model.editTarget = .transport(leg) }
                        .swipeActions {
                            if !isReadOnly {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    app.context.delete(leg)
                                    app.repository.trySave()
                                }
                            }
                        }
                }
            }

            CollapsibleSection(id: "\(trip.id)-stays", title: "Stays", symbol: "bed.double.fill") {
                if trip.lodgings.isEmpty {
                    Text("No stays yet").foregroundStyle(.secondary)
                }
                ForEach(trip.lodgings.sorted { ($0.checkIn ?? .distantFuture) < ($1.checkIn ?? .distantFuture) }) { stay in
                    LodgingCard(stay: stay, onCopy: copy, onFind: { finder = $0 })
                        .contentShape(Rectangle())
                        .onTapGesture { model.editTarget = .lodging(stay) }
                        .swipeActions {
                            if !isReadOnly {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    app.context.delete(stay)
                                    app.repository.trySave()
                                }
                            }
                        }
                }
            }

            CollapsibleSection(id: "\(trip.id)-docs", title: "Documents", symbol: "doc.text") {
                ForEach(trip.attachments.sorted { $0.createdAt < $1.createdAt }) { attachment in
                    Button {
                        previewURL = try? AttachmentFiles.temporaryURL(for: attachment)
                    } label: {
                        Label(attachment.title, systemImage: symbol(for: attachment.kind))
                    }
                    .swipeActions {
                        if !isReadOnly {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                app.context.delete(attachment)
                                app.repository.trySave()
                            }
                        }
                    }
                }
                if trip.attachments.isEmpty, isReadOnly {
                    Text("No documents").foregroundStyle(.secondary)
                }
                if !isReadOnly {
                    Button("Add Document", systemImage: "doc.badge.plus") { isImporting = true }
                }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf, .image, .data], allowsMultipleSelection: true) { result in
            importFiles(result)
        }
        .quickLookPreview($previewURL)
        .sheet(item: $finder) { request in
            FinderSheet(request: request, trip: trip)
        }
        .sensoryFeedback(.success, trigger: copiedCode)
        .overlay(alignment: .bottom) {
            if let copiedCode {
                Text("Copied \(copiedCode)")
                    .padding()
                    .glassEffect(.regular, in: .capsule)
                    .padding()
                    .task {
                        try? await Task.sleep(for: .seconds(1.5))
                        self.copiedCode = nil
                    }
            }
        }
    }

    private func copy(_ code: String) {
        Clipboard.copy(code)
        copiedCode = code
    }

    private func symbol(for kind: AttachmentKind) -> String {
        switch kind {
        case .pdf: "doc.richtext"
        case .image: "photo"
        case .pkpass: "wallet.pass"
        case .other: "doc"
        }
    }

    private func importFiles(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result else { return }
        for url in urls {
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            let attachment = Attachment(
                title: url.deletingPathExtension().lastPathComponent, fileName: url.lastPathComponent,
                kind: .from(fileExtension: url.pathExtension), data: data
            )
            app.context.insert(attachment)
            attachment.trip = trip
        }
        app.repository.trySave()
    }
}

struct TransportCard: View {
    let leg: Transport
    let travelers: [Traveler]
    let onCopy: (String) -> Void
    var onFind: (FinderRequest) -> Void = { _ in }
    var routeStart: WeShouldGoMaps.Coordinate?

    /// Saved options anchored to this drive that are still ahead (travel-day "Next food options").
    private var aheadOnRoute: [Place] {
        (leg.trip?.places ?? [])
            .filter { $0.anchorTransportID == leg.id && $0.status == .option && ($0.etaAtPlace ?? .distantFuture) > .now }
            .sorted { ($0.routeMile ?? 0) < ($1.routeMile ?? 0) }
    }

    private var isTravelDay: Bool {
        guard let depart = leg.departAt else { return false }
        return Calendar.current.isDateInToday(depart)
    }

    @ViewBuilder
    private var finderButtons: some View {
        HStack(spacing: 12) {
            if leg.kind == .drive, let start = routeStart, let lat = leg.arrivePlace.latitude, let lon = leg.arrivePlace.longitude {
                Button("Food along the way", systemImage: "fork.knife") {
                    onFind(FinderRequest(
                        mode: .foodAlongRoute, title: leg.displayTitle, coordinate: start,
                        destination: WeShouldGoMaps.Coordinate(latitude: lat, longitude: lon), departAt: leg.departAt,
                        timeZoneID: leg.departTimeZoneID, anchorTransportID: leg.id
                    ))
                }
            }
            if leg.kind == .flight {
                ForEach([leg.departAirport, leg.arriveAirport].filter { !$0.isEmpty }, id: \.self) { code in
                    if let airport = ReferenceData.airport(code) {
                        Button("Kid stuff near \(code)", systemImage: "figure.and.child.holdinghands") {
                            onFind(FinderRequest(
                                mode: .kid, title: code, coordinate: WeShouldGoMaps.Coordinate(latitude: airport.latitude, longitude: airport.longitude),
                                timeZoneID: airport.timeZoneID, anchorAirport: code
                            ))
                        }
                    }
                }
            }
        }
        .font(.caption)
        .buttonStyle(.borderless)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(leg.displayTitle.isEmpty ? leg.kind.label : leg.displayTitle, systemImage: leg.kind.symbol)
                    .font(.headline)
                Spacer()
                AssigneeInitials(ids: leg.assigneeIDs, travelers: travelers)
            }
            if leg.kind == .flight {
                let ids = leg.assigneeIDs.isEmpty ? (leg.trip?.travelerIDs ?? []) : leg.assigneeIDs
                let open = BookingChecklist.openCount(leg, travelerIDs: ids)
                if open > 0 {
                    StatusBadge(text: String(localized: "Checklist: \(open) open"), symbol: "checklist.unchecked", tint: .orange)
                }
            }
            if let depart = leg.departAt {
                Text("Departs \(Fmt.dateTime(depart, in: leg.departTimeZone))")
                    .font(.subheadline)
            }
            if let arrive = leg.effectiveArriveAt {
                Text("Arrives \(Fmt.dateTime(arrive, in: leg.arriveTimeZone))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if leg.kind == .drive {
                HStack {
                    if let duration = leg.effectiveDriveDuration {
                        Text(Fmt.duration(duration))
                    }
                    if let distance = leg.computedDistanceMeters {
                        Text(Fmt.distance(distance))
                    }
                    if leg.manualDurationSeconds != nil {
                        Text("(manual)").italic()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let driver = travelers.first(where: { $0.id == leg.responsibleID }) {
                    Text("Driver: \(driver.name)").font(.caption)
                }
                if let url = MapsLink.url(name: leg.arrivePlace.name, latitude: leg.arrivePlace.latitude, longitude: leg.arrivePlace.longitude, address: leg.arrivePlace.address ?? "") {
                    Link("Open in Maps", destination: url).font(.caption)
                }
            }
            if !leg.confirmationCode.isEmpty {
                Button {
                    onCopy(leg.confirmationCode)
                } label: {
                    Label("Confirmation \(leg.confirmationCode)", systemImage: "doc.on.doc")
                        .font(.subheadline.monospaced())
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Copies the confirmation code")
            }
            finderButtons
            #if os(iOS)
            if isTravelDay {
                if leg.kind == .flight, let pass = (leg.trip?.attachments ?? []).first(where: { $0.kind == .pkpass && ($0.linkedTransportID == leg.id || $0.linkedTransportID == nil) })?.data {
                    WalletPassButton(passData: pass)
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                }
                if leg.kind == .drive {
                    Button("Start drive Live Activity", systemImage: "car.badge.gearshape") {
                        DriveLiveActivity.start(for: leg)
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
            }
            #endif
            if leg.kind == .drive, !aheadOnRoute.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isTravelDay ? "Ahead on the route" : "Saved along this drive")
                        .font(.caption.weight(.semibold))
                    ForEach(aheadOnRoute.prefix(isTravelDay ? 3 : 5)) { place in
                        HStack {
                            Image(systemName: place.category.symbol)
                            Text(place.name)
                            if let eta = place.etaAtPlace {
                                Text("~\(Fmt.time(eta, in: leg.departTimeZone))").foregroundStyle(.secondary)
                            }
                            if let detour = place.detourMinutes {
                                Text("+\(Int(detour)) min").foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct LodgingCard: View {
    let stay: Lodging
    let onCopy: (String) -> Void
    var onFind: (FinderRequest) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(stay.name.isEmpty ? String(localized: "Unnamed stay") : stay.name, systemImage: "bed.double.fill")
                .font(.headline)
            if let checkIn = stay.checkIn {
                Text("Check in \(Fmt.dateTime(checkIn, in: stay.timeZone))").font(.subheadline)
            }
            if let checkOut = stay.checkOut {
                Text("Check out \(Fmt.dateTime(checkOut, in: stay.timeZone))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !stay.address.isEmpty, let url = MapsLink.url(name: stay.name, latitude: stay.latitude, longitude: stay.longitude, address: stay.address) {
                Link(stay.address, destination: url).font(.caption)
            }
            if let deadline = stay.freeCancellationUntil {
                let isSoon = deadline.timeIntervalSinceNow < 7 * 24 * 3600
                StatusBadge(
                    text: deadline > .now ? String(localized: "Free cancellation until \(deadline.formatted(date: .abbreviated, time: .omitted))") : String(localized: "Free cancellation ended"),
                    symbol: "calendar.badge.clock", tint: isSoon ? .orange : .secondary
                )
            }
            let known = FamilyAmenities.allKeyPaths.filter { stay.amenities[keyPath: $0.keyPath] == .yes }
            if !known.isEmpty {
                Text(known.map(\.label).formatted(.list(type: .and)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !stay.confirmationCode.isEmpty {
                Button {
                    onCopy(stay.confirmationCode)
                } label: {
                    Label("Confirmation \(stay.confirmationCode)", systemImage: "doc.on.doc")
                        .font(.subheadline.monospaced())
                }
                .buttonStyle(.borderless)
            }
            if let lat = stay.latitude, let lon = stay.longitude {
                HStack(spacing: 12) {
                    Button("Kid stuff nearby", systemImage: "figure.and.child.holdinghands") {
                        onFind(FinderRequest(mode: .kid, title: stay.name, coordinate: WeShouldGoMaps.Coordinate(latitude: lat, longitude: lon),
                                             timeZoneID: stay.timeZoneID, anchorLodgingID: stay.id))
                    }
                    Button("Food nearby", systemImage: "fork.knife") {
                        onFind(FinderRequest(mode: .food, title: stay.name, coordinate: WeShouldGoMaps.Coordinate(latitude: lat, longitude: lon),
                                             timeZoneID: stay.timeZoneID, anchorLodgingID: stay.id))
                    }
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }
}

enum Clipboard {
    /// Sensitive values (Travel IDs, Phase 3) use `expiresIn` + local-only.
    static func copy(_ text: String, expiresIn: TimeInterval? = nil) {
        #if os(iOS)
        if let expiresIn {
            UIPasteboard.general.setItems(
                [[UTType.plainText.identifier: text]],
                options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(expiresIn)]
            )
        } else {
            UIPasteboard.general.string = text
        }
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

enum AttachmentFiles {
    /// Writes the attachment to a temp file for Quick Look / sharing.
    static func temporaryURL(for attachment: Attachment) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: attachment.id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: attachment.fileName.isEmpty ? attachment.title : attachment.fileName)
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try (attachment.data ?? Data()).write(to: url, options: .completeFileProtection)
        }
        return url
    }
}
