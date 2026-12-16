import AppKit
import CoreLocation
import EccoCore
import MapKit
import SwiftUI

struct PlacesCardView: View {
    let snapshot: PlacesSnapshot
    var showMap: Bool = true
    @Environment(\.eccoTheme) private var theme
    @State private var mapType: MKMapType = .standard
    @State private var recenterToken: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showMap && !snapshot.places.isEmpty {
                ZStack(alignment: .topTrailing) {
                    PlacesMapView(
                        snapshot: snapshot,
                        mapType: mapType,
                        recenterToken: recenterToken
                    )
                    .frame(height: 200)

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
                        .help("Recenter map on places")
                    }
                    .padding(10)
                }

                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "fork.knife")
                        .font(.callout)
                        .foregroundColor(theme.primary)
                    Text("Verified Places · \(snapshot.locationName)")
                        .font(EccoTypography.titleMd)
                        .foregroundColor(theme.onSurface)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Text(snapshot.source)
                        .font(EccoTypography.labelMd)
                        .foregroundColor(theme.onSecondaryContainer)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.secondaryContainer)
                        .cornerRadius(EccoRadius.sm)

                    Button {
                        MacAppBridge.openPlaces(snapshot)
                    } label: {
                        Label("Open in Maps", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                    .help("Open these verified places in Apple Maps")
                }

                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(snapshot.places.enumerated()), id: \.element.id) { idx, place in
                        HStack(alignment: .center, spacing: 10) {
                            Text("\(idx + 1)")
                                .font(EccoTypography.labelMd.weight(.bold))
                                .foregroundColor(theme.onPrimary)
                                .frame(width: 22, height: 22)
                                .background(theme.primary)
                                .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(place.name)
                                        .font(EccoTypography.bodyMd.weight(.semibold))
                                        .foregroundColor(theme.onSurface)
                                        .lineLimit(1)

                                    Text(place.category)
                                        .font(EccoTypography.labelMd)
                                        .foregroundColor(theme.onTertiaryContainer)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(theme.tertiaryContainer)
                                        .cornerRadius(EccoRadius.sm)
                                }

                                Text(place.address)
                                    .font(EccoTypography.bodySm)
                                    .foregroundColor(theme.onSurfaceVariant)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            if let site = place.websiteURL, !site.isEmpty {
                                Button {
                                    MacAppBridge.openURL(site)
                                } label: {
                                    Image(systemName: "safari")
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                                .help("Open website")
                            }

                            Button("Maps") {
                                MacAppBridge.openPlace(place)
                            }
                            .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                            .help("Open \(place.name) in Apple Maps")
                        }
                        .padding(.vertical, 3)

                        if idx < snapshot.places.count - 1 {
                            Rectangle()
                                .fill(theme.outlineVariant.opacity(0.5))
                                .frame(height: 1)
                        }
                    }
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
}

private final class PlacePointAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let subtitle: String?
    let indexLabel: String

    init(coordinate: CLLocationCoordinate2D, title: String?, subtitle: String?, indexLabel: String) {
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
        self.indexLabel = indexLabel
    }
}

private struct PlacesMapView: NSViewRepresentable {
    let snapshot: PlacesSnapshot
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

        let needsDataUpdate = context.coordinator.lastSnapshot != snapshot
        let needsRecenter = context.coordinator.lastRecenterToken != recenterToken

        if needsDataUpdate {
            context.coordinator.lastSnapshot = snapshot
            mapView.removeAnnotations(mapView.annotations)

            let pins: [PlacePointAnnotation] = snapshot.places.enumerated().map { idx, place in
                PlacePointAnnotation(
                    coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                    title: place.name,
                    subtitle: "\(place.category) · \(place.address)",
                    indexLabel: "\(idx + 1)"
                )
            }
            mapView.addAnnotations(pins)
        }

        if needsDataUpdate || needsRecenter {
            context.coordinator.lastRecenterToken = recenterToken
            fitPlaces(on: mapView)
        }
    }

    private func fitPlaces(on mapView: MKMapView) {
        guard !snapshot.places.isEmpty else { return }
        var rect = MKMapRect.null
        for place in snapshot.places {
            let pt = MKMapPoint(CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
            let ptRect = MKMapRect(x: pt.x, y: pt.y, width: 0, height: 0)
            rect = rect.isNull ? ptRect : rect.union(ptRect)
        }
        let minSpan = 8000.0
        if rect.size.width < minSpan {
            let delta = (minSpan - rect.size.width) / 2.0
            rect.origin.x -= delta
            rect.size.width = minSpan
        }
        if rect.size.height < minSpan {
            let delta = (minSpan - rect.size.height) / 2.0
            rect.origin.y -= delta
            rect.size.height = minSpan
        }
        let padding = NSEdgeInsets(top: 34, left: 34, bottom: 34, right: 34)
        mapView.setVisibleMapRect(rect, edgePadding: padding, animated: false)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastSnapshot: PlacesSnapshot?
        var lastRecenterToken: Int = 0

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let placeAnnotation = annotation as? PlacePointAnnotation else { return nil }
            let identifier = "VerifiedPlaceMarker"
            let marker = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: placeAnnotation, reuseIdentifier: identifier)
            marker.annotation = placeAnnotation
            marker.canShowCallout = true
            marker.markerTintColor = NSColor.systemOrange
            marker.glyphText = placeAnnotation.indexLabel
            return marker
        }
    }
}
