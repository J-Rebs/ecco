import AppKit
import CoreLocation
import EccoCore
import Foundation
import MapKit

enum MacAppBridge {
    static func openWeatherApp(latitude: Double? = nil, longitude: Double? = nil) {
        if let url = URL(string: "weather://"), NSWorkspace.shared.open(url) {
            return
        }
        let appURL = URL(fileURLWithPath: "/System/Applications/Weather.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    static func openMapsRoute(trip: TripSnapshot) {
        if let origin = trip.originCoordinate, let dest = trip.destinationCoordinate {
            let originPlacemark = MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: origin.latitude, longitude: origin.longitude))
            let destPlacemark = MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: dest.latitude, longitude: dest.longitude))
            let originItem = MKMapItem(placemark: originPlacemark)
            originItem.name = trip.originName
            let destItem = MKMapItem(placemark: destPlacemark)
            destItem.name = trip.destinationName

            if trip.isDrivable {
                let launched = MKMapItem.openMaps(
                    with: [originItem, destItem],
                    launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]
                )
                if launched { return }
            } else {
                let launched = MKMapItem.openMaps(with: [destItem], launchOptions: nil)
                if launched { return }
            }
        }

        if let encodedDest = trip.destinationName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "maps://?q=\(encodedDest)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openStocksApp(symbol: String) {
        let encoded = symbol.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? symbol
        if let url = URL(string: "stocks://?symbol=\(encoded)"), NSWorkspace.shared.open(url) {
            return
        }
        let appURL = URL(fileURLWithPath: "/System/Applications/Stocks.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    static func openPlace(_ place: VerifiedPlace) {
        let placemark = MKPlacemark(
            coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        )
        let item = MKMapItem(placemark: placemark)
        item.name = place.name
        if MKMapItem.openMaps(with: [item], launchOptions: nil) {
            return
        }
        let query = "\(place.name) \(place.address)"
        if let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "maps://?q=\(encoded)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openPlaces(_ snapshot: PlacesSnapshot) {
        let items: [MKMapItem] = snapshot.places.map { place in
            let placemark = MKPlacemark(
                coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
            )
            let item = MKMapItem(placemark: placemark)
            item.name = place.name
            return item
        }
        if !items.isEmpty, MKMapItem.openMaps(with: items, launchOptions: nil) {
            return
        }
        let query = "\(snapshot.query) \(snapshot.locationName)"
        if let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "maps://?q=\(encoded)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openURL(_ urlString: String) {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
