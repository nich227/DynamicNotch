import SwiftUI

@MainActor
final class NotchConnectivityEventsHandler {
    private let notchViewModel: NotchViewModel
    private let bluetoothViewModel: BluetoothViewModel
    private let wifiViewModel: WifiViewModel
    private let settingsViewModel: SettingsViewModel

    private var hotspotTask: Task<Void, Never>?
    private var internetTask: Task<Void, Never>?
    var wifiEventDelay: TimeInterval

    /// After the Mac wakes, the Wi-Fi connection needs some seconds to come back. A "no internet" event takes
    /// effect only when this much time has passed since the wake.
    var wakeGraceDelay: TimeInterval
    private var lastWakeDate: Date?

    /// A wait that takes this much longer than requested means that the Mac slept during it.
    private static let sleepGap: TimeInterval = 2

    init(
        notchViewModel: NotchViewModel,
        bluetoothViewModel: BluetoothViewModel,
        wifiViewModel: WifiViewModel,
        settingsViewModel: SettingsViewModel,
        wifiEventDelay: TimeInterval = 5.0,
        wakeGraceDelay: TimeInterval = 10.0
    ) {
        self.notchViewModel = notchViewModel
        self.bluetoothViewModel = bluetoothViewModel
        self.wifiViewModel = wifiViewModel
        self.settingsViewModel = settingsViewModel
        self.wifiEventDelay = wifiEventDelay
        self.wakeGraceDelay = wakeGraceDelay
    }

    func handleSystemWake(at date: Date = Date()) {
        lastWakeDate = date
    }

    private func remainingWakeGrace(at date: Date = Date()) -> TimeInterval {
        guard let lastWakeDate else { return 0 }
        return max(0, wakeGraceDelay - date.timeIntervalSince(lastWakeDate))
    }

    /// The "no internet" notice has no time limit, so it closes here when the connection is back.
    func handleInternetRestored() {
        internetTask?.cancel()
        internetTask = nil

        guard notchViewModel.notchModel.temporaryNotificationContent?.id == NotchContentRegistry.Wifi.noInternet.id else {
            return
        }
        notchViewModel.hideTemporaryNotification()
    }

    func cancelPendingWifiEvents() {
        hotspotTask?.cancel()
        hotspotTask = nil
        internetTask?.cancel()
        internetTask = nil
    }

    func handleBluetooth(_ event: BluetoothEvent) {
        switch event {
        case .connected:
            guard settingsViewModel.isTemporaryActivityEnabled(.bluetooth) else { return }
            notchViewModel.send(
                .showTemporaryNotification(
                    BluetoothConnectedNotchContent(
                        bluetoothViewModel: bluetoothViewModel,
                        settings: settingsViewModel.connectivity,
                        applicationSettings: settingsViewModel.application
                    ),
                    duration: settingsViewModel.temporaryActivityDuration(for: .bluetooth)
                )
            )
        }
    }

    /// A hotspot event replaces only a waiting hotspot event, and an internet event replaces only a waiting internet
    /// event. A hotspot that ends usually takes the connection with it, and the internet event must not cancel the
    /// hide.
    func handleWifi(_ event: WifiEvent) {
        switch event {
        case .hotspotActive, .hotspotHide:
            hotspotTask?.cancel()
            hotspotTask = delayedWifiTask(for: event)
        case .noInternetConnection:
            internetTask?.cancel()
            internetTask = delayedWifiTask(for: event)
        }
    }

    private func delayedWifiTask(for event: WifiEvent) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            let waitsForWake = event == .noInternetConnection
            var delay = self?.wifiEventDelay ?? 0
            if waitsForWake {
                delay = max(delay, self?.remainingWakeGrace() ?? 0)
            }

            while delay > 0 {
                let start = Date()
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                guard waitsForWake else { break }

                if Date().timeIntervalSince(start) > delay + Self.sleepGap {
                    self.handleSystemWake()
                }
                delay = self.remainingWakeGrace()
            }
            guard let self, !Task.isCancelled else { return }

            if event == .noInternetConnection && self.wifiViewModel.isInternetAvailable {
                return
            }

            self.executeWifiEvent(event)
        }
    }

    private func executeWifiEvent(_ event: WifiEvent) {
        switch event {
        case .noInternetConnection:
            guard settingsViewModel.connectivity.isNoInternetTemporaryActivityEnabled else { return }
            notchViewModel.send(
                .showTemporaryNotification(
                    NoInternetConnectionContent(
                        onDismiss: { [weak self] in
                            self?.notchViewModel.hideTemporaryNotification()
                        }
                    ),
                    duration: .infinity
                )
            )

        case .hotspotActive:
            guard settingsViewModel.isLiveActivityEnabled(.hotspot) else { return }
            notchViewModel.send(
                .showLiveActivity(
                    HotspotActiveContent(
                        settingsViewModel: settingsViewModel,
                        wifiViewModel: wifiViewModel
                    )
                )
            )

        case .hotspotHide:
            notchViewModel.send(.hideLiveActivity(id: NotchContentRegistry.Wifi.hotspot.id))
        }
    }
}
