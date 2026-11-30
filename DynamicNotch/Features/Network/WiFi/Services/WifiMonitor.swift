//
//  WifiMonitor.swift
//  DynamicNotch
//
//  Created by Евгений Петрукович on 2/26/26.
//

import Foundation
import Network
import CoreWLAN

final class WifiMonitor: NSObject, WifiMonitoring, CWEventDelegate {
    private let monitor = NWPathMonitor()
    private let queue: DispatchQueue
    private let internetChecker: InternetAvailabilityChecker
    private let hotspotBatteryMonitor = HotspotBatteryMonitor.shared
    
    var onStatusChange: ((_ wifi: Bool, _ hotspot: Bool) -> Void)?
    var onHotspotBatteryChange: ((Int) -> Void)?
    private(set) var currentWiFiName: String?
    private(set) var isInternetAvailable = true
    private(set) var currentWiFiSignalLevel: Double = 1
    var currentHotspotBatteryLevel: Int? {
        hotspotBatteryMonitor.currentBatteryLevel
    }

    override init() {
        let queue = DispatchQueue(label: "WifiMonitorQueue")
        self.queue = queue
        self.internetChecker = InternetAvailabilityChecker(
            probe: AppleInternetProbe(callbackQueue: queue),
            schedule: { delay, work in
                queue.asyncAfter(deadline: .now() + delay, execute: work)
            }
        )
        super.init()
        internetChecker.onChange = { [weak self] _ in
            guard let self else { return }
            self.updateStatus(path: self.monitor.currentPath)
        }
        hotspotBatteryMonitor.onBatteryLevelChange = { [weak self] level in
            print("[WifiMonitor] Received onBatteryLevelChange: \(level)%")
            self?.onHotspotBatteryChange?(level)
        }
    }

    deinit {
        stopMonitoring()
    }

    func startMonitoring() {
        print("[WifiMonitor] startMonitoring called")
        CWWiFiClient.shared().delegate = self
        try? CWWiFiClient.shared().startMonitoringEvent(with: .ssidDidChange)
        try? CWWiFiClient.shared().startMonitoringEvent(with: .linkDidChange)
        try? CWWiFiClient.shared().startMonitoringEvent(with: .bssidDidChange)
        try? CWWiFiClient.shared().startMonitoringEvent(with: .powerDidChange)

        monitor.pathUpdateHandler = { [weak self] path in
            self?.updateStatus(path: path)
        }
        monitor.start(queue: queue)
    }

    private func updateStatus(path: NWPath) {
        let hasInternetConnection = path.status == .satisfied
        internetChecker.update(isConnected: hasInternetConnection)
        let isInternetAvailable = hasInternetConnection && internetChecker.isAvailable
        let isWifi = hasInternetConnection && path.usesInterfaceType(.wifi)
        
        let isTether = isConnectedToTetherDevice()
        let isHotspot = isWifi && (isTether || (path.isExpensive && !path.isConstrained))
        print("[WifiMonitor] updateStatus: isWifi=\(isWifi), isExpensive=\(path.isExpensive), isConstrained=\(path.isConstrained), isTether=\(isTether), isHotspot=\(isHotspot), battery=\(String(describing: hotspotBatteryMonitor.currentBatteryLevel))")
        
        if isHotspot {
            hotspotBatteryMonitor.startBrowsing()
        } else {
            hotspotBatteryMonitor.stopBrowsing()
            hotspotBatteryMonitor.resetBatteryLevel()
        }
        
        let wifiName = resolveWiFiName(isConnected: isWifi && !isHotspot)
        let wifiSignalLevel = resolveWiFiSignalLevel(isConnected: isWifi && !isHotspot)

        DispatchQueue.main.async {
            self.currentWiFiName = wifiName
            self.currentWiFiSignalLevel = wifiSignalLevel
            self.isInternetAvailable = isInternetAvailable
            self.onStatusChange?(isWifi && !isHotspot, isHotspot)
        }
    }

    func stopMonitoring() {
        try? CWWiFiClient.shared().stopMonitoringEvent(with: .ssidDidChange)
        try? CWWiFiClient.shared().stopMonitoringEvent(with: .linkDidChange)
        try? CWWiFiClient.shared().stopMonitoringEvent(with: .bssidDidChange)
        try? CWWiFiClient.shared().stopMonitoringEvent(with: .powerDidChange)
        if CWWiFiClient.shared().delegate === self {
            CWWiFiClient.shared().delegate = nil
        }

        hotspotBatteryMonitor.stopBrowsing()
        hotspotBatteryMonitor.resetBatteryLevel()
        queue.async { [internetChecker] in
            internetChecker.stop()
        }
        monitor.pathUpdateHandler = nil
        monitor.cancel()
    }

    // MARK: - CWEventDelegate

    func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        print("[WifiMonitor] CoreWLAN ssidDidChange for interface: \(interfaceName)")
        handleWiFiInterfaceChange()
    }

    func linkDidChangeForWiFiInterface(withName interfaceName: String) {
        print("[WifiMonitor] CoreWLAN linkDidChange for interface: \(interfaceName)")
        handleWiFiInterfaceChange()
    }

    func bssidDidChangeForWiFiInterface(withName interfaceName: String) {
        print("[WifiMonitor] CoreWLAN bssidDidChange for interface: \(interfaceName)")
        handleWiFiInterfaceChange()
    }

    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        print("[WifiMonitor] CoreWLAN powerStateDidChange for interface: \(interfaceName)")
        handleWiFiInterfaceChange()
    }

    private func handleWiFiInterfaceChange() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.updateStatus(path: self.monitor.currentPath)
        }
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            self.updateStatus(path: self.monitor.currentPath)
        }
        queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.updateStatus(path: self.monitor.currentPath)
        }
    }

    private func isConnectedToTetherDevice() -> Bool {
        guard let interface = CWWiFiClient.shared().interface() else { return false }
        let sel = Selector(("lastTetherDeviceJoined"))
        guard interface.responds(to: sel),
              let tetherDevice = interface.perform(sel)?.takeUnretainedValue() as? NSObject else {
            return false
        }
        if let deviceName = tetherDevice.value(forKey: "deviceName") as? String,
           let currentSSID = interface.ssid() {
            return deviceName == currentSSID
        }
        return true
    }

    private func resolveWiFiSignalLevel(isConnected: Bool) -> Double {
        guard isConnected,
              let interface = CWWiFiClient.shared().interface()
        else {
            return 0
        }

        let rssi = interface.rssiValue()

        guard rssi < 0 else {
            return 1
        }

        return min(max((Double(rssi) + 90) / 60, 0.08), 1)
    }

    private func resolveWiFiName(isConnected: Bool) -> String? {
        guard isConnected else { return nil }

        let name = CWWiFiClient.shared().interface()?.ssid()?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name?.isEmpty == false ? name : nil
    }
}
