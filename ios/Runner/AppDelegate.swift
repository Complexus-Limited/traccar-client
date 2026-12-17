// Complexus Limited modifications: CoreLocation SOS iBeacon region monitoring.
import Flutter
import CoreLocation
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let beaconRegionMonitor = IOSBeaconRegionMonitor()
  private var beaconChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "complexus/beacon_region",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    beaconChannel = channel
    beaconRegionMonitor.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "unavailable", message: "Beacon monitor unavailable.", details: nil))
        return
      }
      switch call.method {
      case "startMonitoring":
        guard
          let arguments = call.arguments as? [String: Any],
          let uuid = arguments["uuid"] as? String
        else {
          result(FlutterError(code: "invalid_uuid", message: "A beacon UUID is required.", details: nil))
          return
        }
        do {
          result(try self.beaconRegionMonitor.startMonitoring(uuid: uuid))
        } catch {
          result(FlutterError(code: "monitoring_unavailable", message: error.localizedDescription, details: nil))
        }
      case "stopMonitoring":
        self.beaconRegionMonitor.stopMonitoring()
        result(nil)
      case "peekPendingSOS":
        result(self.beaconRegionMonitor.peekPendingSOS())
      case "acknowledgePendingSOS":
        self.beaconRegionMonitor.acknowledgePendingSOS()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

private final class IOSBeaconRegionMonitor: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  weak var channel: FlutterMethodChannel?
  private let regionPrefix = "complexus-b10-"
  private let pendingSOSKey = "complexus.pending_sos_event"

  override init() {
    super.init()
    manager.delegate = self
  }

  func startMonitoring(uuid value: String) throws -> Bool {
    guard CLLocationManager.isMonitoringAvailable(for: CLBeaconRegion.self) else {
      throw NSError(
        domain: "ComplexusBeacon",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "iBeacon region monitoring is unavailable on this device."]
      )
    }
    guard let uuid = UUID(uuidString: value) else {
      throw NSError(
        domain: "ComplexusBeacon",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "The registered iBeacon UUID is invalid."]
      )
    }

    for region in manager.monitoredRegions where region.identifier.hasPrefix(regionPrefix) {
      manager.stopMonitoring(for: region)
    }

    let region = CLBeaconRegion(uuid: uuid, identifier: regionPrefix + uuid.uuidString)
    region.notifyOnEntry = true
    region.notifyOnExit = true
    manager.startMonitoring(for: region)
    UserDefaults.standard.set(uuid.uuidString, forKey: "complexus.beacon_uuid")
    return manager.authorizationStatus == .authorizedAlways
  }

  func stopMonitoring() {
    for region in manager.monitoredRegions where region.identifier.hasPrefix(regionPrefix) {
      manager.stopMonitoring(for: region)
    }
    UserDefaults.standard.removeObject(forKey: "complexus.beacon_uuid")
  }

  func peekPendingSOS() -> [String: Any]? {
    UserDefaults.standard.dictionary(forKey: pendingSOSKey)
  }

  func acknowledgePendingSOS() {
    UserDefaults.standard.removeObject(forKey: pendingSOSKey)
  }

  func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    guard
      let beaconRegion = region as? CLBeaconRegion,
      region.identifier.hasPrefix(regionPrefix)
    else {
      return
    }
    let uuid = beaconRegion.uuid.uuidString
    let event: [String: Any] = [
      "uuid": uuid,
      "timestamp": Int(Date().timeIntervalSince1970 * 1000)
    ]
    UserDefaults.standard.set(event, forKey: pendingSOSKey)
    channel?.invokeMethod("sosDetected", arguments: event)
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    channel?.invokeMethod("monitoringError", arguments: error.localizedDescription)
  }
}
