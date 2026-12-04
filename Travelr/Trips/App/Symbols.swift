import SwiftUI
import WeShouldGoDomain

// One symbol per entry kind (spec §8.1) and display labels for persisted enums.

extension TimelineEntryKind {
    var symbol: String {
        switch self {
        case .flight: "airplane"
        case .drive: "car.fill"
        case .train: "tram.fill"
        case .ferry: "ferry.fill"
        case .otherTransport: "arrow.triangle.swap"
        case .checkIn, .checkOut: "bed.double.fill"
        case .stop: "mappin"
        case .activity: "star"
        }
    }
}

extension TransportKind {
    var symbol: String { TimelineEntryKind(self).symbol }

    var label: String {
        switch self {
        case .flight: String(localized: "Flight")
        case .drive: String(localized: "Drive")
        case .train: String(localized: "Train")
        case .ferry: String(localized: "Ferry")
        case .other: String(localized: "Other")
        }
    }
}

extension TripStatus {
    var label: String {
        switch self {
        case .idea: String(localized: "Idea")
        case .planning: String(localized: "Planning")
        case .booked: String(localized: "Booked")
        case .completed: String(localized: "Completed")
        case .cancelled: String(localized: "Cancelled")
        }
    }

    var symbol: String {
        switch self {
        case .idea: "lightbulb"
        case .planning: "pencil.and.list.clipboard"
        case .booked: "checkmark.seal"
        case .completed: "flag.checkered"
        case .cancelled: "xmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .idea: .yellow
        case .planning: .blue
        case .booked: .green
        case .completed: .secondary
        case .cancelled: .red
        }
    }
}

extension LodgingKind {
    var label: String {
        switch self {
        case .hotel: String(localized: "Hotel")
        case .airbnb: String(localized: "Rental")
        case .campsite: String(localized: "Campsite")
        case .hut: String(localized: "Hut")
        case .family: String(localized: "Family / friends")
        case .other: String(localized: "Other")
        }
    }
}

extension PlaceCategory {
    var label: String {
        switch self {
        case .food: String(localized: "Food")
        case .playground: String(localized: "Playground / park")
        case .kidActivity: String(localized: "Kid activity")
        case .hike: String(localized: "Hike")
        case .beach: String(localized: "Beach")
        case .sight: String(localized: "Sight")
        case .restroom: String(localized: "Restroom")
        case .fuel: String(localized: "Gas / charging")
        case .other: String(localized: "Other")
        }
    }

    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .playground: "figure.and.child.holdinghands"
        case .kidActivity: "figure.and.child.holdinghands"
        case .hike: "figure.hiking"
        case .beach: "beach.umbrella"
        case .sight: "binoculars"
        case .restroom: "toilet"
        case .fuel: "fuelpump"
        case .other: "mappin"
        }
    }
}

extension PlaceStatus {
    var label: String {
        switch self {
        case .option: String(localized: "Option")
        case .planned: String(localized: "Planned stop")
        case .visited: String(localized: "Visited")
        case .skipped: String(localized: "Not for us")
        }
    }
}

extension AmenityState {
    var label: String {
        switch self {
        case .unknown: String(localized: "Unknown")
        case .yes: String(localized: "Yes")
        case .no: String(localized: "No")
        case .requested: String(localized: "Requested")
        }
    }
}

extension ChildNeed {
    var label: String {
        switch self {
        case .stroller: String(localized: "Stroller")
        case .carSeat: String(localized: "Car seat")
        case .crib: String(localized: "Crib")
        case .highChair: String(localized: "High chair")
        case .carrier: String(localized: "Carrier")
        }
    }
}

extension TravelerColor {
    var color: Color {
        switch self {
        case .blue: .blue
        case .green: .green
        case .orange: .orange
        case .pink: .pink
        case .purple: .purple
        case .teal: .teal
        case .red: .red
        case .yellow: .yellow
        }
    }
}
