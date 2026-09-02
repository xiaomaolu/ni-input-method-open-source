@preconcurrency import CoreLocation
import Foundation

enum SmartAddressFormat: String, CaseIterable, Identifiable {
    case compact
    case street
    case full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: "省市区"
        case .street: "街道门牌"
        case .full: "完整地址"
        }
    }
}

@MainActor
final class CurrentLocationAddressService: NSObject,
    @preconcurrency CLLocationManagerDelegate
{
    enum LocationError: LocalizedError {
        case permissionDenied
        case unavailable
        case noAddress

        var errorDescription: String? {
            switch self {
            case .permissionDenied:
                "定位权限未开启，可在“系统设置 → 隐私与安全性 → 定位服务”中允许 Ni输入法。"
            case .unavailable:
                "暂时无法获得当前位置，请稍后重试。"
            case .noAddress:
                "已获得位置，但没有解析到可用地址。"
            }
        }
    }

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var completion: ((Result<String, Error>) -> Void)?
    private var requestedFormat = SmartAddressFormat.full
    private var cachedResult: (date: Date, format: SmartAddressFormat, value: String)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestAddress(
        format: SmartAddressFormat,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        if let cachedResult,
            cachedResult.format == format,
            Date().timeIntervalSince(cachedResult.date) < 300
        {
            completion(.success(cachedResult.value))
            return
        }
        guard self.completion == nil else {
            completion(.failure(LocationError.unavailable))
            return
        }
        self.completion = completion
        requestedFormat = format
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            manager.requestLocation()
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            finish(.failure(LocationError.permissionDenied))
        @unknown default:
            finish(.failure(LocationError.unavailable))
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard completion != nil else { return }
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            finish(.failure(LocationError.permissionDenied))
        case .notDetermined:
            break
        @unknown default:
            finish(.failure(LocationError.unavailable))
        }
    }

    func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        guard let location = locations.last else {
            finish(.failure(LocationError.unavailable))
            return
        }
        geocoder.reverseGeocodeLocation(
            location,
            preferredLocale: Locale(identifier: "zh-Hans-CN")
        ) { [weak self] placemarks, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let error {
                    self.finish(.failure(error))
                    return
                }
                guard
                    let placemark = placemarks?.first,
                    let address = Self.address(
                        from: placemark,
                        format: self.requestedFormat
                    )
                else {
                    self.finish(.failure(LocationError.noAddress))
                    return
                }
                self.cachedResult = (Date(), self.requestedFormat, address)
                self.finish(.success(address))
            }
        }
    }

    func locationManager(
        _ manager: CLLocationManager,
        didFailWithError error: Error
    ) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<String, Error>) {
        let callback = completion
        completion = nil
        callback?(result)
    }

    private static func address(
        from placemark: CLPlacemark,
        format: SmartAddressFormat
    ) -> String? {
        let country = placemark.country
        let province = placemark.administrativeArea
        let city = placemark.locality
        let district = placemark.subLocality
        let street = placemark.thoroughfare
        let number = placemark.subThoroughfare
        let parts: [String?]
        switch format {
        case .compact:
            parts = [province, city, district]
        case .street:
            parts = [city, district, street, number]
        case .full:
            parts = [country, province, city, district, street, number]
        }
        var seen = Set<String>()
        let values = parts.compactMap { value -> String? in
            let normalized = value?.trimmingCharacters(
                in: .whitespacesAndNewlines
            ) ?? ""
            guard !normalized.isEmpty, seen.insert(normalized).inserted else {
                return nil
            }
            return normalized
        }
        guard !values.isEmpty else { return nil }
        return values.joined()
    }
}
