import AppKit
import CoreLocation
import EccoCore
import MapKit
import SwiftUI

struct TripCardView: View {
    let trip: TripSnapshot
    @Environment(\.eccoTheme) private var theme
    @State private var mapType: MKMapType = .standard
    @State private var recenterToken: Int = 0

    private var hasCoordinates: Bool {
        trip.originCoordinate != nil && trip.destinationCoordinate != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasCoordinates {
                ZStack(alignment: .topTrailing) {
                    TripMapView(
                        trip: trip,
                        mapType: mapType,
                        recenterToken: recenterToken
                    )
                    .frame(height: 240)

                    HStack(spacing: 6) {
                        Button {
                            cycleMapType()
                        } label: {
                            Label(mapTypeLabel, systemImage: "map")
                                .font(EccoTypography.labelMd)
                                .foregroundColor(theme.onSurface)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(theme.surfaceContainerLowest.opacity(0.92))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(theme.outlineVariant, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Switch map style")

                        Button {
                            recenterToken += 1
                        } label: {
                            Image(systemName: "scope")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(theme.onSurface)
                                .padding(6)
                                .background(theme.surfaceContainerLowest.opacity(0.92))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(theme.outlineVariant, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Recenter map on route")
                    }
                    .padding(10)
                }

                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "map.fill")
                        .font(.callout)
                        .foregroundColor(theme.primary)
                    Text("\(trip.originName) → \(trip.destinationName)")
                        .font(EccoTypography.titleMd)
                        .foregroundColor(theme.onSurface)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text(trip.recommendedMode)
                        .font(EccoTypography.labelMd)
                        .foregroundColor(theme.onTertiaryContainer)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.tertiaryContainer)
                        .cornerRadius(EccoRadius.sm)
                }

                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)

                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("Driving", systemImage: "car.fill")
                            .font(EccoTypography.bodySm.weight(.semibold))
                            .foregroundColor(theme.onSurfaceVariant)
                        if trip.isDrivable,
                           let miles = trip.drivingDistanceMiles,
                           let dur = trip.formattedDriveDuration {
                            Text("\(miles) mi · \(dur)")
                                .font(EccoTypography.titleMd)
                                .foregroundColor(theme.onSurface)
                            if let days = trip.recommendedDrivingDays {
                                Text(days == 1 ? "Single-day drive" : "~\(days) driving days (7–8h/day)")
                                    .font(EccoTypography.bodySm)
                                    .foregroundColor(theme.onSurfaceVariant)
                            }
                        } else {
                            Text("Flight required")
                                .font(EccoTypography.titleMd)
                                .foregroundColor(theme.onSurface)
                            Text("No continuous driving route")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 3) {
                        Label("Flying", systemImage: "airplane")
                            .font(EccoTypography.bodySm.weight(.semibold))
                            .foregroundColor(theme.onSurfaceVariant)
                        if let flightDur = trip.formattedFlightDuration {
                            Text("~\(flightDur) nonstop")
                                .font(EccoTypography.titleMd)
                                .foregroundColor(theme.onSurface)
                            Text("\(trip.airDistanceMiles) mi air distance")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                        } else {
                            Text("Short regional hop")
                                .font(EccoTypography.titleMd)
                                .foregroundColor(theme.onSurface)
                            Text("\(trip.airDistanceMiles) mi straight-line")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(alignment: .center, spacing: 8) {
                    if !footnoteText.isEmpty {
                        Text(footnoteText)
                            .font(EccoTypography.labelMd)
                            .foregroundColor(theme.onSurfaceVariant)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Button {
                        MacAppBridge.openMapsRoute(trip: trip)
                    } label: {
                        Label("Open in Apple Maps", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                    .help("Open this route in the Maps app on your Mac")
                }
            }
            .padding(14)
        }
        .azulejoCard(cornerRadius: EccoRadius.md)
        .clipped()
    }

    private var mapTypeLabel: String {
        switch mapType {
        case .satellite: return "Satellite"
        case .hybrid: return "Hybrid"
        default: return "Standard"
        }
    }

    private func cycleMapType() {
        switch mapType {
        case .standard: mapType = .hybrid
        case .hybrid: mapType = .satellite
        default: mapType = .standard
        }
    }

    private var footnoteText: String {
        var notes: [String] = []
        if let source = trip.routeSource, !source.isEmpty {
            notes.append("Routed via \(source)")
        }
        if trip.originIsRegion || trip.destinationIsRegion {
            notes.append("Region via primary hub")
        }
        if trip.isEstimated {
            notes.append("Estimated from coordinates")
        }
        return notes.joined(separator: " · ")
    }
}

private final class TripPointAnnotation: NSObject, MKAnnotation {
    enum Kind {
        case origin
        case destination
        case milestone
    }

    let coordinate: CLLocationCoordinate2D
    let title: String?
    let subtitle: String?
    let kind: Kind

    init(coordinate: CLLocationCoordinate2D, title: String?, subtitle: String?, kind: Kind) {
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
    }
}

private struct TripMapView: NSViewRepresentable {
    let trip: TripSnapshot
    let mapType: MKMapType
    let recenterToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsCompass = true
        mapView.showsZoomControls = true
        mapView.showsScale = true
        mapView.isPitchEnabled = false
        return mapView
    }

    func updateNSView(_ mapView: MKMapView, context: Context) {
        if mapView.mapType != mapType {
            mapView.mapType = mapType
        }

        let needsDataUpdate = context.coordinator.lastTrip != trip
        let needsRecenter = context.coordinator.lastRecenterToken != recenterToken

        if needsDataUpdate {
            context.coordinator.lastTrip = trip
            mapView.removeAnnotations(mapView.annotations)
            mapView.removeOverlays(mapView.overlays)

            guard let origin = trip.originCoordinate, let dest = trip.destinationCoordinate else {
                return
            }

            let originCoord = CLLocationCoordinate2D(latitude: origin.latitude, longitude: origin.longitude)
            let destCoord = CLLocationCoordinate2D(latitude: dest.latitude, longitude: dest.longitude)

            let originPin = TripPointAnnotation(
                coordinate: originCoord,
                title: trip.originName,
                subtitle: "Start",
                kind: .origin
            )
            let destPin = TripPointAnnotation(
                coordinate: destCoord,
                title: trip.destinationName,
                subtitle: "Destination",
                kind: .destination
            )
            mapView.addAnnotations([originPin, destPin])

            for milestone in trip.milestones {
                let mPin = TripPointAnnotation(
                    coordinate: CLLocationCoordinate2D(
                        latitude: milestone.coordinate.latitude,
                        longitude: milestone.coordinate.longitude
                    ),
                    title: milestone.label,
                    subtitle: "Suggested overnight stop",
                    kind: .milestone
                )
                mapView.addAnnotation(mPin)
            }

            if trip.isDrivable && trip.routeCoordinates.count >= 2 {
                var coords = trip.routeCoordinates.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                }
                let polyline = MKPolyline(coordinates: &coords, count: coords.count)
                polyline.title = "drive"
                mapView.addOverlay(polyline)
            } else {
                var endpoints = [originCoord, destCoord]
                let geodesic = MKGeodesicPolyline(coordinates: &endpoints, count: 2)
                geodesic.title = trip.isDrivable ? "drive-est" : "flight"
                mapView.addOverlay(geodesic)
            }
        }

        if needsDataUpdate || needsRecenter {
            context.coordinator.lastRecenterToken = recenterToken
            fitRoute(on: mapView)
        }
    }

    private func fitRoute(on mapView: MKMapView) {
        if let overlay = mapView.overlays.first {
            let padding = NSEdgeInsets(top: 34, left: 34, bottom: 34, right: 34)
            mapView.setVisibleMapRect(overlay.boundingMapRect, edgePadding: padding, animated: false)
            return
        }
        guard let origin = trip.originCoordinate, let dest = trip.destinationCoordinate else { return }
        let p1 = MKMapPoint(CLLocationCoordinate2D(latitude: origin.latitude, longitude: origin.longitude))
        let p2 = MKMapPoint(CLLocationCoordinate2D(latitude: dest.latitude, longitude: dest.longitude))
        let rect = MKMapRect(
            x: min(p1.x, p2.x),
            y: min(p1.y, p2.y),
            width: max(5000, abs(p1.x - p2.x)),
            height: max(5000, abs(p1.y - p2.y))
        )
        let padding = NSEdgeInsets(top: 36, left: 36, bottom: 36, right: 36)
        mapView.setVisibleMapRect(rect, edgePadding: padding, animated: false)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastTrip: TripSnapshot?
        var lastRecenterToken: Int = 0

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            if polyline.title == "flight" {
                renderer.strokeColor = NSColor.systemIndigo.withAlphaComponent(0.9)
                renderer.lineWidth = 3.0
                renderer.lineDashPattern = [7, 6]
            } else if polyline.title == "drive-est" {
                renderer.strokeColor = NSColor.systemBlue.withAlphaComponent(0.85)
                renderer.lineWidth = 3.5
                renderer.lineDashPattern = [6, 4]
            } else {
                renderer.strokeColor = NSColor.systemBlue
                renderer.lineWidth = 4.2
                renderer.lineCap = .round
                renderer.lineJoin = .round
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let tripAnnotation = annotation as? TripPointAnnotation else { return nil }
            let identifier = "TripPointMarker"
            let marker = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: tripAnnotation, reuseIdentifier: identifier)
            marker.annotation = tripAnnotation
            marker.canShowCallout = true
            switch tripAnnotation.kind {
            case .origin:
                marker.markerTintColor = NSColor.systemTeal
                marker.glyphImage = NSImage(systemSymbolName: "figure.walk.departure", accessibilityDescription: "Start")
            case .destination:
                marker.markerTintColor = NSColor.systemRed
                marker.glyphImage = NSImage(systemSymbolName: "flag.fill", accessibilityDescription: "Destination")
            case .milestone:
                marker.markerTintColor = NSColor.systemOrange
                marker.glyphImage = NSImage(systemSymbolName: "bed.double.fill", accessibilityDescription: "Overnight Stop")
            }
            return marker
        }
    }
}
