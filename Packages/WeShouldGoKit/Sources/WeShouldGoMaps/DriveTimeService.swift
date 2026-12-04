import CoreLocation
import Foundation
import MapKit

public struct Coordinate: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    public var clCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// MapKit drive estimates (spec §6.3). Callers must debounce; never call in a loop during sync.
public enum DriveTimeService {
    /// ETA through optional waypoints (planned stops on the leg), summed per hop.
    public static func estimate(through points: [Coordinate], cache: DriveETACache) async throws -> DriveEstimate {
        precondition(points.count >= 2, "Need an origin and a destination")
        var duration = 0.0
        var distance = 0.0
        for (from, to) in zip(points, points.dropFirst()) {
            let key = DriveRouteKey(fromLatitude: from.latitude, fromLongitude: from.longitude, toLatitude: to.latitude, toLongitude: to.longitude)
            let hop: DriveEstimate
            if let cached = await cache.estimate(for: key) {
                hop = cached
            } else {
                hop = try await eta(from: from, to: to)
                await cache.store(hop, for: key)
            }
            duration += hop.durationSeconds
            distance += hop.distanceMeters
        }
        return DriveEstimate(durationSeconds: duration, distanceMeters: distance)
    }

    public static func eta(from: Coordinate, to: Coordinate) async throws -> DriveEstimate {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: from.location, address: nil)
        request.destination = MKMapItem(location: to.location, address: nil)
        request.transportType = .automobile
        let response = try await MKDirections(request: request).calculateETA()
        return DriveEstimate(durationSeconds: response.expectedTravelTime, distanceMeters: response.distance)
    }

    /// Full route with polyline, for "food along the way" and break points.
    public static func route(from: Coordinate, to: Coordinate) async throws -> MKRoute {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: from.location, address: nil)
        request.destination = MKMapItem(location: to.location, address: nil)
        request.transportType = .automobile
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { throw MKError(.directionsNotFound) }
        return route
    }

    /// Stable key describing the points an estimate was computed for.
    public static func routeKey(_ points: [Coordinate]) -> String {
        points.map { String(format: "%.3f,%.3f", $0.latitude, $0.longitude) }.joined(separator: ";")
    }
}
