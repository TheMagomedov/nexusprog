import CoreLocation
import Flutter
import MapKit

/// Narrow, privacy-preserving bridge used by the attachment location module.
/// It never starts background updates and does not persist coordinates.
final class NexusAttachmentLocationBridge {
  private static let channelName = "com.nexus/attachment_location"
  private static var bridges: [
    ObjectIdentifier: NexusAttachmentLocationBridge
  ] = [:]

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(
      forPlugin: "NexusAttachmentLocationBridge"
    ) else {
      return
    }
    let messenger = registrar.messenger()
    let identifier = ObjectIdentifier(messenger as AnyObject)
    guard bridges[identifier] == nil else { return }
    registrar.register(
      NexusAttachmentMapViewFactory(messenger: messenger),
      withId: "nexus/attachment_map"
    )
    bridges[identifier] = NexusAttachmentLocationBridge(messenger: messenger)
  }

  private let channel: FlutterMethodChannel
  private let locationProvider = NexusOneShotLocationProvider()
  private var searches: Set<MKLocalSearch> = []

  private init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "currentLocation":
      currentLocation(result: result)
    case "nearbyPlaces":
      nearbyPlaces(arguments: call.arguments, result: result)
    case "searchPlaces":
      searchPlaces(arguments: call.arguments, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func currentLocation(result: @escaping FlutterResult) {
    locationProvider.requestLocation { [weak self] locationResult in
      guard let self else {
        result(Self.flutterError(.unavailable))
        return
      }
      switch locationResult {
      case .failure(let error):
        result(Self.flutterError(error))
      case .success(let location):
        self.reverseGeocode(location) { place in
          result(place)
        }
      }
    }
  }

  private func nearbyPlaces(arguments: Any?, result: @escaping FlutterResult) {
    let values = arguments as? [String: Any]
    let radius = Self.clampedDouble(
      values?["radius_meters"],
      defaultValue: 2_200,
      range: 250...10_000
    )
    let limit = Self.clampedInt(
      values?["limit"],
      defaultValue: 20,
      range: 1...30
    )

    locationProvider.requestLocation { [weak self] locationResult in
      guard let self else {
        result(Self.flutterError(.unavailable))
        return
      }
      switch locationResult {
      case .failure(let error):
        result(Self.flutterError(error))
      case .success(let location):
        self.searchPointsOfInterest(
          around: location,
          radius: radius,
          limit: limit,
          result: result
        )
      }
    }
  }

  private func searchPlaces(arguments: Any?, result: @escaping FlutterResult) {
    guard
      let values = arguments as? [String: Any],
      let query = (values["query"] as? String)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !query.isEmpty
    else {
      result([])
      return
    }
    let limit = Self.clampedInt(
      values["limit"],
      defaultValue: 20,
      range: 1...30
    )
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = query
    if let location = locationProvider.locationForSearch {
      request.region = MKCoordinateRegion(
        center: location.coordinate,
        latitudinalMeters: 50_000,
        longitudinalMeters: 50_000
      )
    }
    startSearch(
      MKLocalSearch(request: request),
      origin: locationProvider.locationForSearch,
      limit: limit,
      result: result
    )
  }

  private func searchPointsOfInterest(
    around location: CLLocation,
    radius: CLLocationDistance,
    limit: Int,
    result: @escaping FlutterResult
  ) {
    let search: MKLocalSearch
    if #available(iOS 14.0, *) {
      let request = MKLocalPointsOfInterestRequest(
        center: location.coordinate,
        radius: radius
      )
      search = MKLocalSearch(request: request)
    } else {
      let request = MKLocalSearch.Request()
      request.naturalLanguageQuery = "Places"
      request.region = MKCoordinateRegion(
        center: location.coordinate,
        latitudinalMeters: radius * 2,
        longitudinalMeters: radius * 2
      )
      search = MKLocalSearch(request: request)
    }
    startSearch(search, origin: location, limit: limit, result: result)
  }

  private func startSearch(
    _ search: MKLocalSearch,
    origin: CLLocation?,
    limit: Int,
    result: @escaping FlutterResult
  ) {
    searches.insert(search)
    search.start { [weak self, weak search] response, error in
      DispatchQueue.main.async {
        if let search {
          self?.searches.remove(search)
        }
        guard error == nil, let response else {
          result(Self.flutterError(.searchFailed))
          return
        }
        let values = response.mapItems.prefix(limit).map { item in
          Self.placeDictionary(item: item, origin: origin)
        }
        result(Array(values))
      }
    }
  }

  private func reverseGeocode(
    _ location: CLLocation,
    completion: @escaping ([String: Any]) -> Void
  ) {
    CLGeocoder().reverseGeocodeLocation(location) { placemarks, _ in
      DispatchQueue.main.async {
        let placemark = placemarks?.first
        let name = placemark?.name?.trimmingCharacters(
          in: .whitespacesAndNewlines
        )
        var value = Self.basePlaceDictionary(
          coordinate: location.coordinate,
          name: name?.isEmpty == false ? name! : "Current Location"
        )
        let address = Self.address(for: placemark)
        if !address.isEmpty {
          value["address"] = address
        }
        value["horizontal_accuracy"] = location.horizontalAccuracy
        value["reduced_accuracy"] = self.locationProvider.usesReducedAccuracy
        completion(value)
      }
    }
  }

  private static func placeDictionary(
    item: MKMapItem,
    origin: CLLocation?
  ) -> [String: Any] {
    let coordinate = item.placemark.coordinate
    let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
    var value = basePlaceDictionary(
      coordinate: coordinate,
      name: name?.isEmpty == false ? name! : "Place"
    )
    let address = address(for: item.placemark)
    if !address.isEmpty {
      value["address"] = address
    }
    if let origin {
      let destination = CLLocation(
        latitude: coordinate.latitude,
        longitude: coordinate.longitude
      )
      value["distance_meters"] = max(0, origin.distance(from: destination))
    }
    return value
  }

  private static func basePlaceDictionary(
    coordinate: CLLocationCoordinate2D,
    name: String
  ) -> [String: Any] {
    let coordinateKey = String(
      format: "%.6f,%.6f",
      coordinate.latitude,
      coordinate.longitude
    )
    return [
      "id": "\(coordinateKey):\(name.lowercased())",
      "name": name,
      "latitude": coordinate.latitude,
      "longitude": coordinate.longitude,
    ]
  }

  private static func address(for placemark: CLPlacemark?) -> String {
    guard let placemark else { return "" }
    let street = [placemark.subThoroughfare, placemark.thoroughfare]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    return [
      street,
      placemark.locality ?? "",
      placemark.administrativeArea ?? "",
    ]
      .filter { !$0.isEmpty }
      .reduce(into: [String]()) { result, component in
        if !result.contains(component) {
          result.append(component)
        }
      }
      .joined(separator: ", ")
  }

  private static func clampedInt(
    _ value: Any?,
    defaultValue: Int,
    range: ClosedRange<Int>
  ) -> Int {
    let parsed = (value as? NSNumber)?.intValue ?? defaultValue
    return min(max(parsed, range.lowerBound), range.upperBound)
  }

  private static func clampedDouble(
    _ value: Any?,
    defaultValue: Double,
    range: ClosedRange<Double>
  ) -> Double {
    let parsed = (value as? NSNumber)?.doubleValue ?? defaultValue
    guard parsed.isFinite else { return defaultValue }
    return min(max(parsed, range.lowerBound), range.upperBound)
  }

  private static func flutterError(_ error: NexusLocationError) -> FlutterError {
    FlutterError(
      code: error.code,
      message: error.localizedDescription,
      details: nil
    )
  }
}

private final class NexusAttachmentMapViewFactory: NSObject,
  FlutterPlatformViewFactory
{
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    NexusAttachmentMapPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger
    )
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

/// One reusable MKMapView owned by the active location module. Selection
/// changes update its annotation and camera without recreating MapKit.
private final class NexusAttachmentMapPlatformView: NSObject,
  FlutterPlatformView
{
  private let mapView: MKMapView
  private let channel: FlutterMethodChannel
  private var selectedAnnotation: MKPointAnnotation?

  init(
    frame: CGRect,
    viewId: Int64,
    arguments: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    mapView = MKMapView(frame: frame)
    channel = FlutterMethodChannel(
      name: "com.nexus/attachment_map/\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    mapView.overrideUserInterfaceStyle = .dark
    mapView.mapType = .mutedStandard
    mapView.isRotateEnabled = false
    mapView.isPitchEnabled = false
    mapView.showsCompass = false
    mapView.showsScale = false
    mapView.pointOfInterestFilter = .includingAll

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "setPlace":
        self.updatePlace(call.arguments, animated: true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    updatePlace(arguments, animated: false)
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView {
    mapView
  }

  private func updatePlace(_ arguments: Any?, animated: Bool) {
    guard
      let values = arguments as? [String: Any],
      let latitude = (values["latitude"] as? NSNumber)?.doubleValue,
      let longitude = (values["longitude"] as? NSNumber)?.doubleValue,
      latitude.isFinite,
      longitude.isFinite,
      (-90...90).contains(latitude),
      (-180...180).contains(longitude)
    else {
      return
    }

    let coordinate = CLLocationCoordinate2D(
      latitude: latitude,
      longitude: longitude
    )
    if let old = selectedAnnotation {
      mapView.removeAnnotation(old)
    }
    let annotation = MKPointAnnotation()
    annotation.coordinate = coordinate
    let title = (values["name"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    annotation.title = title?.isEmpty == false ? title : nil
    selectedAnnotation = annotation
    mapView.addAnnotation(annotation)
    mapView.setRegion(
      MKCoordinateRegion(
        center: coordinate,
        latitudinalMeters: 2_200,
        longitudinalMeters: 2_200
      ),
      animated: animated
    )
  }
}

private enum NexusLocationError: Error, LocalizedError {
  case denied
  case unavailable
  case searchFailed

  var code: String {
    switch self {
    case .denied: return "location_permission_denied"
    case .unavailable: return "location_unavailable"
    case .searchFailed: return "location_search_failed"
    }
  }

  var errorDescription: String? {
    switch self {
    case .denied:
      return "Location access is disabled. Open Settings to allow it."
    case .unavailable:
      return "Current location is not available."
    case .searchFailed:
      return "Could not search nearby places."
    }
  }
}

private final class NexusOneShotLocationProvider: NSObject,
  CLLocationManagerDelegate
{
  private let manager = CLLocationManager()
  private var completions: [(Result<CLLocation, NexusLocationError>) -> Void] = []

  private(set) var lastLocation: CLLocation?

  var locationForSearch: CLLocation? {
    switch authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse:
      return lastLocation
    case .notDetermined, .denied, .restricted:
      return nil
    @unknown default:
      return nil
    }
  }

  var usesReducedAccuracy: Bool {
    if #available(iOS 14.0, *) {
      return manager.accuracyAuthorization == .reducedAccuracy
    }
    return false
  }

  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    manager.distanceFilter = kCLDistanceFilterNone
  }

  func requestLocation(
    completion: @escaping (Result<CLLocation, NexusLocationError>) -> Void
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        completion(.failure(.unavailable))
        return
      }
      switch self.authorizationStatus {
      case .authorizedAlways, .authorizedWhenInUse:
        guard CLLocationManager.locationServicesEnabled() else {
          completion(.failure(.unavailable))
          return
        }
        if let cached = self.manager.location,
           cached.timestamp.timeIntervalSinceNow > -30,
           cached.horizontalAccuracy >= 0 {
          self.lastLocation = cached
          completion(.success(cached))
          return
        }
        self.completions.append(completion)
        self.manager.requestLocation()
      case .notDetermined:
        self.completions.append(completion)
        self.manager.requestWhenInUseAuthorization()
      case .denied, .restricted:
        completion(.failure(.denied))
      @unknown default:
        completion(.failure(.unavailable))
      }
    }
  }

  var authorizationStatus: CLAuthorizationStatus {
    if #available(iOS 14.0, *) {
      return manager.authorizationStatus
    }
    return CLLocationManager.authorizationStatus()
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    respondToAuthorizationChange()
  }

  func locationManager(
    _ manager: CLLocationManager,
    didChangeAuthorization status: CLAuthorizationStatus
  ) {
    respondToAuthorizationChange()
  }

  private func respondToAuthorizationChange() {
    guard !completions.isEmpty else { return }
    switch authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse:
      manager.requestLocation()
    case .denied, .restricted:
      lastLocation = nil
      finish(.failure(.denied))
    case .notDetermined:
      break
    @unknown default:
      lastLocation = nil
      finish(.failure(.unavailable))
    }
  }

  func locationManager(
    _ manager: CLLocationManager,
    didUpdateLocations locations: [CLLocation]
  ) {
    guard let location = locations.last,
          location.horizontalAccuracy >= 0 else {
      finish(.failure(.unavailable))
      return
    }
    lastLocation = location
    finish(.success(location))
  }

  func locationManager(
    _ manager: CLLocationManager,
    didFailWithError error: Error
  ) {
    finish(.failure(.unavailable))
  }

  private func finish(_ result: Result<CLLocation, NexusLocationError>) {
    let callbacks = completions
    completions.removeAll(keepingCapacity: true)
    for callback in callbacks {
      callback(result)
    }
  }
}
