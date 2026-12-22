#if os(macOS)
import CoreLocation
import Darwin
import ObjectiveC
import WebKit

/// WebKit on the Mac has no location provider of its own; the app has to hand it one. This
/// bridges CoreLocation to WebKit's private WKGeolocationManager C API, the same way Safari does.
/// iOS gets WebKit's built-in provider and only needs the permission delegate in WebEngine.
final class WebGeolocation: NSObject, CLLocationManagerDelegate {
    private struct Symbols {
        let contextGetGeolocationManager: @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?
        let managerSetProvider: @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Void
        let didChangePosition: @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Void
        let didFail: @convention(c) (UnsafeMutableRawPointer) -> Void
        let positionCreate: @convention(c) (Double, Double, Double, Double) -> UnsafeMutableRawPointer?
        let release: @convention(c) (UnsafeMutableRawPointer) -> Void

        static func load() -> Symbols? {
            let path = "/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit"
            guard let handle = dlopen(path, RTLD_LAZY | RTLD_NOLOAD) ?? dlopen(path, RTLD_LAZY) else { return nil }
            func symbol<T>(_ name: String, _ type: T.Type) -> T? {
                guard let pointer = dlsym(handle, name) else { return nil }
                return unsafeBitCast(pointer, to: T.self)
            }
            guard let context = symbol("WKContextGetGeolocationManager", (@convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?).self),
                  let setProvider = symbol("WKGeolocationManagerSetProvider", (@convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Void).self),
                  let changePosition = symbol("WKGeolocationManagerProviderDidChangePosition", (@convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Void).self),
                  let fail = symbol("WKGeolocationManagerProviderDidFailToDeterminePosition", (@convention(c) (UnsafeMutableRawPointer) -> Void).self),
                  let createPosition = symbol("WKGeolocationPositionCreate", (@convention(c) (Double, Double, Double, Double) -> UnsafeMutableRawPointer?).self),
                  let release = symbol("WKRelease", (@convention(c) (UnsafeMutableRawPointer) -> Void).self)
            else { return nil }
            return Symbols(
                contextGetGeolocationManager: context, managerSetProvider: setProvider,
                didChangePosition: changePosition, didFail: fail,
                positionCreate: createPosition, release: release
            )
        }
    }

    private struct WKGeolocationProviderBase {
        var version: Int32
        var clientInfo: UnsafeRawPointer?
    }

    private struct WKGeolocationProviderV1 {
        var base: WKGeolocationProviderBase
        var startUpdating: @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void
        var stopUpdating: @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void
        var setEnableHighAccuracy: @convention(c) (UnsafeMutableRawPointer?, Bool, UnsafeRawPointer?) -> Void
    }

    private static var providers: [WebGeolocation] = []
    private static var installedContexts: Set<UInt> = []

    private let symbols: Symbols
    private let locationManager = CLLocationManager()
    private var manager: UnsafeMutableRawPointer?
    private var wantsUpdates = false

    /// Gives WebKit a CoreLocation provider for this configuration's process pool. Call once for
    /// each new WKWebViewConfiguration before pages load.
    static func install(for configuration: WKWebViewConfiguration) {
        guard let symbols = Symbols.load(),
              let context = apiObject(of: configuration.processPool),
              let manager = symbols.contextGetGeolocationManager(context) else { return }
        let key = UInt(bitPattern: context)
        guard !installedContexts.contains(key) else { return }
        let provider = WebGeolocation(symbols: symbols)
        provider.locationManager.delegate = provider
        providers.append(provider)
        var info = WKGeolocationProviderV1(
            base: WKGeolocationProviderBase(
                version: 1, clientInfo: Unmanaged.passUnretained(provider).toOpaque()
            ),
            startUpdating: geolocationStartUpdating,
            stopUpdating: geolocationStopUpdating,
            setEnableHighAccuracy: geolocationSetEnableHighAccuracy
        )
        withUnsafePointer(to: &info) { pointer in
            symbols.managerSetProvider(manager, UnsafeRawPointer(pointer))
        }
        installedContexts.insert(key)
    }

    private init(symbols: Symbols) {
        self.symbols = symbols
        super.init()
    }

    /// A WKProcessPool wrapper is the WKContextRef the C API expects; WebKit unwraps its
    /// WebProcessPool through the WKObject protocol.
    private static func apiObject(of pool: AnyObject) -> UnsafeMutableRawPointer? {
        Unmanaged.passUnretained(pool).toOpaque()
    }

    fileprivate func startUpdating(_ manager: UnsafeMutableRawPointer?) {
        if let manager { self.manager = manager }
        wantsUpdates = true
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedAlways:
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            fail()
        @unknown default:
            break
        }
    }

    fileprivate func stopUpdating() {
        wantsUpdates = false
        locationManager.stopUpdatingLocation()
        manager = nil
    }

    fileprivate func setEnableHighAccuracy(_ enabled: Bool) {
        locationManager.desiredAccuracy = enabled ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
    }

    private func fail() {
        guard let manager else { return }
        symbols.didFail(manager)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard wantsUpdates else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways:
            manager.startUpdatingLocation()
        case .denied, .restricted:
            fail()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard wantsUpdates, let target = self.manager, let location = locations.last else { return }
        guard let position = symbols.positionCreate(
            location.timestamp.timeIntervalSince1970,
            location.coordinate.latitude,
            location.coordinate.longitude,
            location.horizontalAccuracy
        ) else { return }
        symbols.didChangePosition(target, position)
        symbols.release(position)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied { fail() }
    }
}

private func geolocationStartUpdating(_ manager: UnsafeMutableRawPointer?, _ clientInfo: UnsafeRawPointer?) {
    guard let clientInfo else { return }
    Unmanaged<WebGeolocation>.fromOpaque(clientInfo).takeUnretainedValue().startUpdating(manager)
}

private func geolocationStopUpdating(_ manager: UnsafeMutableRawPointer?, _ clientInfo: UnsafeRawPointer?) {
    guard let clientInfo else { return }
    Unmanaged<WebGeolocation>.fromOpaque(clientInfo).takeUnretainedValue().stopUpdating()
}

private func geolocationSetEnableHighAccuracy(_ manager: UnsafeMutableRawPointer?, _ enabled: Bool, _ clientInfo: UnsafeRawPointer?) {
    guard let clientInfo else { return }
    Unmanaged<WebGeolocation>.fromOpaque(clientInfo).takeUnretainedValue().setEnableHighAccuracy(enabled)
}
#endif
